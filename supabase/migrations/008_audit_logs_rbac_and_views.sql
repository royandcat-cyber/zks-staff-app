-- Migration 008: ZKS-AIO OS v4.2 Approval Audit Logs (Append-Only), Soft Deactivation RBAC & 10-Formula Views
-- Mirrors live migration zks_008_audit_logs_rbac_and_10_formula_views on zks-aio-os (srewaplmqapyakbxqcvd).
BEGIN;

CREATE TABLE IF NOT EXISTS public.approval_audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id) ON DELETE CASCADE,
  source_table text NOT NULL,
  source_record_id uuid NOT NULL,
  alert_category text NOT NULL CHECK (alert_category IN (
    'PRICE_VARIANCE', 'THREE_WAY_MATCH', 'PO_OVER_LIMIT', 'WASTE_AVT',
    'CASH_POS_FRAUD', 'TEMP_TASK_OVERDUE', 'EQUIPMENT_REPAIR', 'RBAC_CHANGE'
  )),
  action text NOT NULL CHECK (action IN (
    'APPROVED', 'MODIFIED_APPROVED', 'REJECTED', 'RESOLVED',
    'RECOUNT_REQUESTED', 'ROLE_UPDATED', 'DEACTIVATED'
  )),
  actor_user_id text NOT NULL,
  actor_role text NOT NULL CHECK (actor_role IN ('CEO', 'MANAGER', 'ACCOUNTANT')),
  before_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb,
  after_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb,
  comment text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_audit_logs_store_created ON public.approval_audit_logs (store_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_audit_logs_source ON public.approval_audit_logs (source_table, source_record_id);

CREATE OR REPLACE FUNCTION public.prevent_audit_log_mutation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $$
BEGIN
  RAISE EXCEPTION 'approval_audit_logs is append-only: % is strictly forbidden for all roles', TG_OP;
END;
$$;

DROP TRIGGER IF EXISTS trg_prevent_audit_log_mutation ON public.approval_audit_logs;
CREATE TRIGGER trg_prevent_audit_log_mutation
  BEFORE UPDATE OR DELETE ON public.approval_audit_logs
  FOR EACH ROW EXECUTE FUNCTION public.prevent_audit_log_mutation();

ALTER TABLE public.staff_auth_whitelist
  ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'PENDING',
  ADD COLUMN IF NOT EXISTS approval_limit numeric NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS requested_at timestamptz NOT NULL DEFAULT NOW(),
  ADD COLUMN IF NOT EXISTS updated_by text,
  ADD COLUMN IF NOT EXISTS deactivated_at timestamptz;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'chk_staff_whitelist_status' AND conrelid = 'public.staff_auth_whitelist'::regclass
  ) THEN
    ALTER TABLE public.staff_auth_whitelist
      ADD CONSTRAINT chk_staff_whitelist_status CHECK (status IN ('PENDING', 'ACTIVE', 'DEACTIVATED'));
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.prevent_whitelist_hard_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $$
BEGIN
  RAISE EXCEPTION 'staff_auth_whitelist forbids hard DELETE; use soft deactivation (status = DEACTIVATED, is_active = false)';
END;
$$;

DROP TRIGGER IF EXISTS trg_prevent_whitelist_hard_delete ON public.staff_auth_whitelist;
CREATE TRIGGER trg_prevent_whitelist_hard_delete
  BEFORE DELETE ON public.staff_auth_whitelist
  FOR EACH ROW EXECUTE FUNCTION public.prevent_whitelist_hard_delete();

CREATE OR REPLACE VIEW public.v_active_staff_whitelist
WITH (security_invoker = true) AS
SELECT
  w.store_id,
  w.store_id AS store_code,
  w.line_user_id,
  w.staff_name,
  w.role AS staff_role,
  w.is_active,
  s.features_config,
  w.approval_status,
  w.status,
  w.approval_limit
FROM public.staff_auth_whitelist w
JOIN public.stores s ON s.store_id = w.store_id
WHERE w.is_active = true
  AND w.status = 'ACTIVE'
  AND w.approval_status = 'APPROVED';

DROP VIEW IF EXISTS public.v_bep_progress CASCADE;
CREATE VIEW public.v_bep_progress
WITH (security_invoker = true) AS
WITH mtd AS (
  SELECT
    s.store_id,
    s.monthly_fixed_cost,
    COALESCE((
      SELECT SUM(GREATEST(0, COALESCE(p.gross_revenue, 0) - COALESCE(p.void_discount_amount, 0)))
      FROM public.pos_sales_log p
      WHERE p.store_id = s.store_id
        AND date_trunc('month', p.business_date) = date_trunc('month', (NOW() AT TIME ZONE 'Asia/Taipei')::date)
    ), 0) AS mtd_actual_net_sales,
    COALESCE((
      SELECT SUM(COALESCE(p.platform_commission, 0) + COALESCE(p.packaging_cost, 0))
      FROM public.pos_sales_log p
      WHERE p.store_id = s.store_id
        AND date_trunc('month', p.business_date) = date_trunc('month', (NOW() AT TIME ZONE 'Asia/Taipei')::date)
    ), 0) AS mtd_channel_var_cost,
    COALESCE((
      SELECT SUM(COALESCE(v.total_amount, 0))
      FROM public.vouchers_and_stock v
      WHERE v.store_id = s.store_id
        AND v.doc_type IN ('PURCHASE_INVOICE', 'EXPENSE')
        AND date_trunc('month', v.voucher_date) = date_trunc('month', (NOW() AT TIME ZONE 'Asia/Taipei')::date)
    ), 0) AS mtd_food_cost,
    GREATEST(1, EXTRACT(DAY FROM (NOW() AT TIME ZONE 'Asia/Taipei')::date)::int) AS mtd_days_elapsed
  FROM public.stores s
),
calc AS (
  SELECT
    store_id,
    monthly_fixed_cost,
    mtd_actual_net_sales,
    mtd_food_cost,
    mtd_channel_var_cost,
    mtd_actual_net_sales / NULLIF(mtd_days_elapsed, 0) AS mtd_avg_daily_sales,
    (mtd_food_cost + mtd_channel_var_cost) / NULLIF(mtd_actual_net_sales, 0) AS vcr,
    1.0 - COALESCE((mtd_food_cost + mtd_channel_var_cost) / NULLIF(mtd_actual_net_sales, 0), 0.35) AS cmr
  FROM mtd
)
SELECT
  store_id,
  store_id AS store_code,
  monthly_fixed_cost,
  mtd_actual_net_sales AS mtd_revenue,
  ROUND(COALESCE(vcr, 0) * 100, 2) AS vcr_pct,
  ROUND(COALESCE(cmr, 0) * 100, 2) AS cmr_pct,
  CASE WHEN cmr <= 0 THEN 'STRUCTURAL_LOSS' ELSE 'NORMAL' END AS bep_status,
  CASE WHEN cmr <= 0 THEN NULL ELSE ROUND(monthly_fixed_cost / NULLIF(cmr, 0), 2) END AS bep_target_revenue,
  CASE WHEN cmr <= 0 THEN 0 ELSE ROUND((mtd_actual_net_sales / NULLIF(monthly_fixed_cost / NULLIF(cmr, 0), 0)) * 100, 2) END AS bep_progress_pct,
  CASE WHEN cmr <= 0 THEN NULL ELSE GREATEST(0, ROUND((monthly_fixed_cost / NULLIF(cmr, 0)) - mtd_actual_net_sales, 2)) END AS remaining_to_bep,
  CASE WHEN cmr <= 0 THEN NULL ELSE CEIL((monthly_fixed_cost / NULLIF(cmr, 0)) / NULLIF(mtd_avg_daily_sales, 0))::int END AS est_bep_day
FROM calc;

DROP VIEW IF EXISTS public.v_menu_engineering CASCADE;
CREATE VIEW public.v_menu_engineering
WITH (security_invoker = true) AS
WITH base AS (
  SELECT
    i.store_id,
    i.item_id AS sku_code,
    i.item_name,
    COALESCE(i.selling_price, 0) AS selling_price,
    COALESCE(NULLIF(i.latest_unit_cost, 0), i.avg_unit_cost, 0) AS latest_bom_cost,
    COALESCE(i.selling_price, 0) - COALESCE(NULLIF(i.latest_unit_cost, 0), i.avg_unit_cost, 0) AS cm_i,
    COALESCE(i.sales_qty_30d, 0) AS sales_qty_30d
  FROM public.items_and_bom i
  WHERE i.is_active = true AND COALESCE(i.selling_price, 0) > 0
),
stats AS (
  SELECT
    store_id,
    COUNT(*) AS active_menu_count,
    SUM(sales_qty_30d) AS total_sales_qty,
    SUM(sales_qty_30d * cm_i) / NULLIF(SUM(sales_qty_30d), 0) AS avg_cm,
    (100.0 / NULLIF(COUNT(*), 0)) * 0.70 AS pop_threshold_pct
  FROM base
  GROUP BY store_id
)
SELECT
  b.store_id,
  b.store_id AS store_code,
  b.sku_code,
  b.item_name,
  b.selling_price,
  b.latest_bom_cost AS dynamic_unit_cost,
  b.cm_i AS unit_margin,
  ROUND((b.cm_i / NULLIF(b.selling_price, 0)) * 100, 2) AS margin_rate_pct,
  b.sales_qty_30d,
  ROUND((b.sales_qty_30d::numeric / NULLIF(st.total_sales_qty, 0)) * 100, 2) AS sales_mix_pct,
  ROUND(COALESCE(st.pop_threshold_pct, 0), 2) AS pop_threshold_pct,
  ROUND(COALESCE(st.avg_cm, 0), 2) AS store_avg_cm,
  CASE
    WHEN ((b.sales_qty_30d::numeric / NULLIF(st.total_sales_qty, 0)) * 100) >= COALESCE(st.pop_threshold_pct, 0)
         AND b.cm_i >= COALESCE(st.avg_cm, 0) THEN 'STAR'
    WHEN ((b.sales_qty_30d::numeric / NULLIF(st.total_sales_qty, 0)) * 100) >= COALESCE(st.pop_threshold_pct, 0)
         AND b.cm_i < COALESCE(st.avg_cm, 0) THEN 'PLOWHORSE'
    WHEN ((b.sales_qty_30d::numeric / NULLIF(st.total_sales_qty, 0)) * 100) < COALESCE(st.pop_threshold_pct, 0)
         AND b.cm_i >= COALESCE(st.avg_cm, 0) THEN 'PUZZLE'
    ELSE 'DOG'
  END AS menu_quadrant
FROM base b
JOIN stats st ON st.store_id = b.store_id;

DROP VIEW IF EXISTS public.v_avt_variance CASCADE;
CREATE VIEW public.v_avt_variance
WITH (security_invoker = true) AS
SELECT
  ia.store_id,
  ia.store_id AS store_code,
  ia.business_date AS audit_date,
  ia.item_id,
  ia.item_name,
  ia.unit,
  COALESCE(ia.theoretical_used_qty, 0) AS theoretical_used_qty,
  COALESCE(ia.actual_used_qty, 0) AS actual_used_qty,
  COALESCE(ia.avt_variance_qty, COALESCE(ia.actual_used_qty, 0) - COALESCE(ia.theoretical_used_qty, 0)) AS avt_variance_qty,
  COALESCE(ia.waste_qty, 0) AS logged_waste_qty,
  GREATEST(0, COALESCE(ia.avt_variance_qty, COALESCE(ia.actual_used_qty, 0) - COALESCE(ia.theoretical_used_qty, 0)) - COALESCE(ia.waste_qty, 0)) AS unexplained_shrinkage_qty,
  COALESCE(ia.avt_variance_cost, 0) AS avt_variance_cost
FROM public.inventory_audits ia
WHERE ia.item_id IS NOT NULL;

CREATE OR REPLACE VIEW public.v_pending_approvals
WITH (security_invoker = true) AS
SELECT
  v.store_id, 'vouchers_and_stock'::text AS source_table, v.voucher_id AS source_record_id,
  'PRICE_VARIANCE'::text AS alert_category, 'HIGH'::text AS severity, '進貨單價漲幅 > 5%'::text AS title,
  COALESCE(v.supplier_name, '供應商') || '｜金額 NT$' || v.total_amount || '｜' || COALESCE(v.price_hike_details, '漲幅 ' || v.price_variance_pct || '%') AS summary,
  v.price_variance_pct AS anomaly_metric, v.image_url AS evidence_image_url,
  COALESCE(v.verified_user_name, v.submitted_by, '') AS submitted_by, 'CEO'::text AS min_required_role, v.created_at AS occurred_at
FROM public.vouchers_and_stock v
WHERE v.has_price_hike_alert = true AND v.reconciliation_status IN ('PENDING', 'DISCREPANCY')
UNION ALL
SELECT
  v.store_id, 'vouchers_and_stock'::text, v.voucher_id, 'THREE_WAY_MATCH'::text, 'MEDIUM'::text,
  '三方對帳與轉帳水單待放行'::text,
  '轉帳金額 NT$' || v.total_amount || '｜帳號後五碼 ' || COALESCE(v.account_last5, '--') || '｜狀態 ' || v.reconciliation_status,
  v.total_amount, v.image_url, COALESCE(v.verified_user_name, v.submitted_by, ''), 'CEO'::text, v.created_at
FROM public.vouchers_and_stock v
WHERE v.doc_type = 'TRANSFER_SLIP' AND v.reconciliation_status IN ('PENDING', 'MATCHED', 'DISCREPANCY')
UNION ALL
SELECT
  po.store_id, 'purchase_orders'::text, po.id, 'PO_OVER_LIMIT'::text, 'HIGH'::text,
  '叫貨單 PO 超額待放行'::text,
  'PO ' || po.po_number || '｜' || COALESCE(po.supplier_name, '供應商') || '｜金額 NT$' || po.ordered_total,
  po.ordered_total, NULL::text, COALESCE(po.created_by, ''), 'CEO'::text, po.created_at
FROM public.purchase_orders po
WHERE po.ordered_total > 20000 AND po.status IN ('DRAFT', 'SENT')
UNION ALL
SELECT
  ia.store_id, 'inventory_audits'::text, ia.audit_id, 'WASTE_AVT'::text, 'HIGH'::text,
  '盤損超標或 AvT 隱形盤差'::text,
  COALESCE(ia.item_name, '打烊隨機盲盤') || '｜估算盤損 NT$' || COALESCE(ia.waste_cost_estimated, ia.variance_cost, 0),
  COALESCE(ia.waste_cost_estimated, ia.variance_cost, 0), NULL::text, COALESCE(ia.verified_user_name, ia.submitted_by, ''), 'MANAGER'::text, ia.created_at
FROM public.inventory_audits ia
WHERE COALESCE(ia.waste_cost_estimated, 0) > 0 OR COALESCE(ia.avt_variance_cost, 0) > 0
UNION ALL
SELECT
  cd.store_id, 'cash_drawer_reconciliations'::text, cd.id, 'CASH_POS_FRAUD'::text, 'HIGH'::text,
  '交班錢箱現金溢短 > NT$100'::text,
  cd.shift_date || ' ' || cd.shift_label || '｜應收 NT$' || cd.expected_cash || ' / 實點 NT$' || cd.actual_cash || '（差額 NT$' || cd.variance_amount || '）',
  cd.variance_amount, NULL::text, COALESCE(cd.verified_user_name, ''), 'MANAGER'::text, cd.created_at
FROM public.cash_drawer_reconciliations cd
WHERE cd.is_cash_alert = true
UNION ALL
SELECT
  ps.store_id, 'pos_sales_log'::text, ps.sales_id, 'CASH_POS_FRAUD'::text, 'HIGH'::text,
  'POS 作廢／折讓／招待 > 2%'::text,
  ps.business_date || ' ' || COALESCE(ps.channel, 'DINE_IN') || '｜作廢折讓 NT$' || COALESCE(ps.void_discount_amount, 0) || '（' || COALESCE(ps.void_discount_rate_pct, 0) || '%）',
  COALESCE(ps.void_discount_rate_pct, 0), NULL::text, COALESCE(ps.verified_user_name, ''), 'MANAGER'::text, ps.created_at
FROM public.pos_sales_log ps
WHERE ps.is_pos_fraud_alert = true
UNION ALL
SELECT
  ca.store_id, 'compliance_assets'::text, ca.asset_id, 'TEMP_TASK_OVERDUE'::text, 'HIGH'::text,
  '冰箱溫控超溫異常'::text,
  ca.asset_name || '｜實測 ' || COALESCE(ca.measured_value::text, '--') || '°C',
  COALESCE(ca.measured_value, 0), ca.image_url, '', 'MANAGER'::text, ca.created_at
FROM public.compliance_assets ca
WHERE ca.is_alert = true
UNION ALL
SELECT
  eq.store_id, 'equipment_maintenance_logs'::text, eq.id, 'EQUIPMENT_REPAIR'::text, 'MEDIUM'::text,
  '設備保養／炸油到期或大額維修'::text,
  eq.equipment_name || '｜' || eq.action_type || '（炸油 ' || COALESCE(eq.oil_used_days, 0) || '/' || COALESCE(eq.oil_max_days, 3) || ' 天｜維修費 NT$' || COALESCE(eq.maintenance_cost, 0) || '）',
  COALESCE(eq.maintenance_cost, eq.oil_used_days, 0), eq.photo_url, COALESCE(eq.verified_user_name, ''), 'CEO'::text, eq.recorded_at
FROM public.equipment_maintenance_logs eq
WHERE eq.is_due_alert = true OR COALESCE(eq.maintenance_cost, 0) > 3000;

ALTER TABLE public.approval_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.approval_audit_logs FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS deny_client_direct_access ON public.approval_audit_logs;
CREATE POLICY deny_client_direct_access ON public.approval_audit_logs
  AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false);

REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon, authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon, authenticated;

COMMIT;
