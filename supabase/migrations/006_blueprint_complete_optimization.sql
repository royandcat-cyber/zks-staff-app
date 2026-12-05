-- Migration 006: ZKS-AIO OS v4.1 Blueprint Complete (17 tables + 7 canonical views + FK indexes + strict RLS)
-- Mirrors live migrations zks_006 / zks_007 on project zks-aio-os (srewaplmqapyakbxqcvd). Non-destructive.
BEGIN;

ALTER TABLE public.stores
  ADD COLUMN IF NOT EXISTS target_prime_cost_pct numeric NOT NULL DEFAULT 65,
  ADD COLUMN IF NOT EXISTS target_waste_pct numeric NOT NULL DEFAULT 3;

ALTER TABLE public.vouchers_and_stock
  ALTER COLUMN voucher_date SET DEFAULT ((now() AT TIME ZONE 'Asia/Taipei')::date),
  ALTER COLUMN total_amount SET DEFAULT 0,
  ALTER COLUMN linked_voucher_ids SET DEFAULT '[]'::jsonb,
  ALTER COLUMN reconciliation_status SET DEFAULT 'PENDING',
  ALTER COLUMN price_variance_pct SET DEFAULT 0,
  ADD COLUMN IF NOT EXISTS qty_discrepancy_note text;

ALTER TABLE public.inventory_audits
  ALTER COLUMN stock_type SET DEFAULT 'SEMI',
  ALTER COLUMN unit SET DEFAULT '份',
  ALTER COLUMN avt_variance_cost SET DEFAULT 0,
  ALTER COLUMN waste_qty SET DEFAULT 0,
  ALTER COLUMN variance_cost SET DEFAULT 0,
  ALTER COLUMN audit_items SET DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS input_method text NOT NULL DEFAULT 'MANUAL';

ALTER TABLE public.equipment_maintenance_logs
  ADD COLUMN IF NOT EXISTS tpm_value numeric,
  ADD COLUMN IF NOT EXISTS fried_orders_since_change integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS photo_url text;

UPDATE public.items_and_bom
SET latest_unit_cost = avg_unit_cost, cost_updated_at = COALESCE(cost_updated_at, NOW())
WHERE latest_unit_cost = 0 AND COALESCE(avg_unit_cost, 0) > 0;

CREATE TABLE IF NOT EXISTS public.purchase_orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id) ON DELETE CASCADE,
  po_number text NOT NULL,
  supplier_name text,
  items_json jsonb NOT NULL DEFAULT '[]'::jsonb,
  ordered_total numeric NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'SENT' CHECK (status IN ('DRAFT','SENT','PARTIAL','RECEIVED','CLOSED')),
  created_by text,
  verified_user_id text,
  created_at timestamptz NOT NULL DEFAULT NOW(),
  UNIQUE (store_id, po_number)
);

CREATE TABLE IF NOT EXISTS public.prep_conversion_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id) ON DELETE CASCADE,
  semi_item_id text NOT NULL,
  semi_item_name text NOT NULL DEFAULT '',
  unit text NOT NULL DEFAULT '份',
  produced_qty numeric(12,2) NOT NULL DEFAULT 0,
  raw_consumed_json jsonb NOT NULL DEFAULT '[]'::jsonb,
  prep_waste_qty numeric(12,2) NOT NULL DEFAULT 0,
  produced_at timestamptz NOT NULL DEFAULT NOW(),
  expires_at date NOT NULL DEFAULT (((now() AT TIME ZONE 'Asia/Taipei')::date) + 2),
  fifo_status text NOT NULL DEFAULT 'ACTIVE' CHECK (fifo_status IN ('ACTIVE','EXPIRING_SOON','CONSUMED','EXPIRED')),
  input_method text NOT NULL DEFAULT 'MANUAL' CHECK (input_method IN ('MANUAL','VOICE')),
  logged_by text,
  verified_user_id text
);

CREATE TABLE IF NOT EXISTS public.shift_schedules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id) ON DELETE CASCADE,
  shift_date date NOT NULL,
  staff_id uuid REFERENCES public.staff_auth_whitelist(id) ON DELETE SET NULL,
  staff_name text,
  start_hour smallint NOT NULL DEFAULT 16 CHECK (start_hour BETWEEN 0 AND 23),
  end_hour smallint NOT NULL DEFAULT 24 CHECK (end_hour BETWEEN 1 AND 30),
  planned_hours numeric NOT NULL DEFAULT 0,
  position_role text NOT NULL DEFAULT 'STAFF',
  created_by text,
  created_at timestamptz NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_cash_drawer_store_date ON public.cash_drawer_reconciliations (store_id, shift_date DESC);
CREATE INDEX IF NOT EXISTS idx_equip_logs_store_recorded ON public.equipment_maintenance_logs (store_id, recorded_at DESC);
CREATE INDEX IF NOT EXISTS idx_hr_payroll_store_date ON public.hr_attendance_payroll (store_id, work_date DESC);
CREATE INDEX IF NOT EXISTS idx_social_reviews_store ON public.social_and_reviews (store_id);
CREATE INDEX IF NOT EXISTS idx_transfer_slips_from_store ON public.transfer_slips (from_store_id);
CREATE INDEX IF NOT EXISTS idx_transfer_slips_to_store ON public.transfer_slips (to_store_id);
CREATE INDEX IF NOT EXISTS idx_po_store_created ON public.purchase_orders (store_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_prep_logs_store_expires ON public.prep_conversion_logs (store_id, expires_at);
CREATE INDEX IF NOT EXISTS idx_shift_schedules_store_date ON public.shift_schedules (store_id, shift_date DESC);
CREATE INDEX IF NOT EXISTS idx_shift_schedules_staff ON public.shift_schedules (staff_id);

-- FIFO view merges real prep batches with legacy audit batches
CREATE OR REPLACE VIEW public.v_semi_fifo_expiring_soon WITH (security_invoker = true) AS
SELECT p.store_id, p.store_id AS store_code, p.id AS batch_id, p.semi_item_id AS sku_code,
       p.semi_item_name AS item_name, p.unit, p.produced_qty::numeric(12,2) AS produced_qty,
       p.produced_at, p.expires_at,
       (p.expires_at - (NOW() AT TIME ZONE 'Asia/Taipei')::date)::integer AS days_remaining
FROM public.prep_conversion_logs p
WHERE p.fifo_status IN ('ACTIVE','EXPIRING_SOON') AND p.produced_qty > 0
  AND (p.expires_at - (NOW() AT TIME ZONE 'Asia/Taipei')::date) <= 1
UNION ALL
SELECT ia.store_id, ia.store_id, COALESCE(ia.batch_id, ia.audit_id), COALESCE(ia.item_id,'SEMI_BATCH'),
       COALESCE(ia.item_name,'半成品批次'), ia.unit, COALESCE(ia.actual_qty,0)::numeric(12,2),
       COALESCE(ia.produced_at, ia.created_at), ia.expires_at,
       (ia.expires_at - (NOW() AT TIME ZONE 'Asia/Taipei')::date)::integer
FROM public.inventory_audits ia
WHERE ia.expires_at IS NOT NULL AND (ia.expires_at - (NOW() AT TIME ZONE 'Asia/Taipei')::date) <= 1;

-- 7 canonical dashboard views (all security_invoker = true)
CREATE OR REPLACE VIEW public.v_prime_cost_realtime WITH (security_invoker = true) AS
SELECT store_id, store_code, mtd_revenue, mtd_food_cost, mtd_labor_cost, food_cost_rate_pct,
       labor_cost_rate_pct, prime_cost_pct, prime_cost_light
FROM public.v_dashboard_prime_cost_and_bep;

CREATE OR REPLACE VIEW public.v_bep_progress WITH (security_invoker = true) AS
SELECT store_id, store_code, monthly_fixed_cost, bep_target_revenue, mtd_revenue, bep_progress_pct,
       GREATEST(0, bep_target_revenue - mtd_revenue) AS remaining_to_bep
FROM public.v_dashboard_prime_cost_and_bep;

CREATE OR REPLACE VIEW public.v_avt_variance WITH (security_invoker = true) AS
SELECT ia.store_id, ia.store_id AS store_code, ia.business_date AS audit_date, ia.item_id, ia.item_name, ia.unit,
       COALESCE(ia.theoretical_used_qty,0) AS theoretical_used_qty, COALESCE(ia.actual_used_qty,0) AS actual_used_qty,
       COALESCE(ia.avt_variance_qty,0) AS avt_variance_qty, COALESCE(ia.avt_variance_cost,0) AS avt_variance_cost
FROM public.inventory_audits ia WHERE ia.item_id IS NOT NULL;

CREATE OR REPLACE VIEW public.v_splh_hourly WITH (security_invoker = true) AS SELECT * FROM public.v_dashboard_splh_hourly;
CREATE OR REPLACE VIEW public.v_channel_net_profit WITH (security_invoker = true) AS SELECT * FROM public.v_channel_true_net_profit;
CREATE OR REPLACE VIEW public.v_menu_engineering WITH (security_invoker = true) AS SELECT * FROM public.v_dashboard_menu_engineering;
CREATE OR REPLACE VIEW public.v_three_way_matching WITH (security_invoker = true) AS SELECT * FROM public.v_three_way_match_status;

ALTER VIEW public.v_active_staff_whitelist SET (security_invoker = true);
ALTER VIEW public.v_channel_true_net_profit SET (security_invoker = true);
ALTER VIEW public.v_daily_spoilage_kpi SET (security_invoker = true);
ALTER VIEW public.v_dashboard_30pct_pending_alerts SET (security_invoker = true);
ALTER VIEW public.v_dashboard_menu_engineering SET (security_invoker = true);
ALTER VIEW public.v_dashboard_prime_cost_and_bep SET (security_invoker = true);
ALTER VIEW public.v_dashboard_splh_hourly SET (security_invoker = true);
ALTER VIEW public.v_equipment_oil_due_alerts SET (security_invoker = true);
ALTER VIEW public.v_inventory_restock_suggestions SET (security_invoker = true);
ALTER VIEW public.v_store_saas_features SET (security_invoker = true);
ALTER VIEW public.v_three_way_match_status SET (security_invoker = true);

-- Strict RLS + explicit RESTRICTIVE deny policy on all 17 base tables (blocks anon & authenticated; backend Postgres role retains full access)
DO $$
DECLARE t text;
BEGIN
  FOR t IN SELECT table_name FROM information_schema.tables WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
  LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY;', t);
    EXECUTE format('DROP POLICY IF EXISTS deny_client_direct_access ON public.%I;', t);
    EXECUTE format('CREATE POLICY deny_client_direct_access ON public.%I AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false);', t);
  END LOOP;
END $$;

REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon, authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon, authenticated;

COMMIT;
