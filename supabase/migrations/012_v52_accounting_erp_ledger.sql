-- ============================================================================
-- ZKS-AIO OS v5.2 Migration 012
-- Accounting General Ledger, ERP Stock Ledger, Process Yield, Dynamic LINE
-- Notification Schedules, SaaS Dynamic Roles (store_roles), Onboarding Guard
-- & Upgraded Financial/COGS/Labor/P&L Calculation Views
-- ============================================================================

-- 1. Additive Columns on Existing Tables (Zero Breaking Changes)
ALTER TABLE public.vouchers_and_stock
  ADD COLUMN IF NOT EXISTS invoice_no text,
  ADD COLUMN IF NOT EXISTS seller_tax_id text,
  ADD COLUMN IF NOT EXISTS tax_type text DEFAULT 'TAXABLE_5',
  ADD COLUMN IF NOT EXISTS tax_amount numeric(12,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS payment_batch_id uuid,
  ADD COLUMN IF NOT EXISTS paid_at timestamptz;

ALTER TABLE public.purchase_orders
  ADD COLUMN IF NOT EXISTS expected_delivery_date date,
  ADD COLUMN IF NOT EXISTS received_total numeric(12,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS closed_at timestamptz;

ALTER TABLE public.items_and_bom
  ADD COLUMN IF NOT EXISTS process_stage text DEFAULT 'RAW',
  ADD COLUMN IF NOT EXISTS standard_yield_pct numeric(5,2) DEFAULT 100.00,
  ADD COLUMN IF NOT EXISTS actual_yield_pct numeric(5,2),
  ADD COLUMN IF NOT EXISTS sauce_packaging_cost numeric(10,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS cogs_category text DEFAULT 'MEAT_SEAFOOD';

ALTER TABLE public.staff_auth_whitelist
  ADD COLUMN IF NOT EXISTS pay_type text DEFAULT 'HOURLY',
  ADD COLUMN IF NOT EXISTS base_rate numeric(10,2) DEFAULT 200.00,
  ADD COLUMN IF NOT EXISTS employer_burden_pct numeric(5,2) DEFAULT 18.50;

-- 2. New Table: ERP Inventory Stock Ledger (庫存異動流水帳)
CREATE TABLE IF NOT EXISTS public.inventory_stock_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id),
  item_id text NOT NULL,
  item_name text NOT NULL,
  tx_type text NOT NULL CHECK (tx_type IN ('PURCHASE_IN','PREP_CONSUME','PREP_PRODUCE','POS_DEDUCT','BLIND_ADJUST','WASTE_OUT','MANUAL_ADJUST')),
  qty_delta numeric(12,3) NOT NULL,
  qty_before numeric(12,3) NOT NULL DEFAULT 0,
  qty_after numeric(12,3) NOT NULL DEFAULT 0,
  unit_cost numeric(12,2) NOT NULL DEFAULT 0,
  total_cost_impact numeric(14,2) NOT NULL DEFAULT 0,
  ref_doc_no text,
  notes text,
  verified_user_id text,
  verified_user_name text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_inv_ledger_store_created ON public.inventory_stock_ledger(store_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_inv_ledger_store_item ON public.inventory_stock_ledger(store_id, item_id);

-- 3. New Table: Accounting Expense & Tax Input Ledger (會計費用與進項發票分類帳)
CREATE TABLE IF NOT EXISTS public.accounting_expense_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id),
  expense_date date NOT NULL DEFAULT ((now() AT TIME ZONE 'Asia/Taipei')::date),
  period_month text NOT NULL,
  expense_category text NOT NULL CHECK (expense_category IN ('UTILITIES','RENT','SUPPLIES','REPAIR','MARKETING','PLATFORM_FEE','MISC')),
  vendor_name text NOT NULL,
  seller_tax_id text,
  invoice_no text,
  tax_type text NOT NULL DEFAULT 'TAXABLE_5' CHECK (tax_type IN ('TAXABLE_5','EXEMPT','RECEIPT')),
  net_amount numeric(14,2) NOT NULL DEFAULT 0,
  tax_amount numeric(12,2) NOT NULL DEFAULT 0,
  gross_amount numeric(14,2) NOT NULL DEFAULT 0,
  payment_method text NOT NULL DEFAULT 'BANK_TRANSFER' CHECK (payment_method IN ('BANK_TRANSFER','PETTY_CASH','CREDIT_CARD')),
  approval_status text NOT NULL DEFAULT 'APPROVED' CHECK (approval_status IN ('PENDING','APPROVED','VOID')),
  notes text,
  verified_user_id text,
  verified_user_name text,
  is_deleted boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_acct_exp_store_month ON public.accounting_expense_ledger(store_id, period_month, expense_date DESC);

-- 4. New Table: AP Payment Batches (應付廠商貨款批次核銷表)
CREATE TABLE IF NOT EXISTS public.ap_payment_batches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id),
  batch_no text NOT NULL,
  supplier_name text NOT NULL,
  payment_date date NOT NULL DEFAULT ((now() AT TIME ZONE 'Asia/Taipei')::date),
  bank_account_last5 text,
  transfer_ref_no text,
  total_paid_amount numeric(14,2) NOT NULL DEFAULT 0,
  voucher_ids jsonb NOT NULL DEFAULT '[]'::jsonb,
  notes text,
  paid_by_id text,
  paid_by_name text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_ap_batches_store_date ON public.ap_payment_batches(store_id, payment_date DESC);

-- 5. New Table: Accounting Period Locks (會計月結關帳鎖定表)
CREATE TABLE IF NOT EXISTS public.accounting_period_locks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id),
  period_month text NOT NULL,
  lock_status text NOT NULL DEFAULT 'OPEN' CHECK (lock_status IN ('OPEN','LOCKED')),
  locked_by text,
  locked_at timestamptz,
  unlocked_by text,
  unlocked_at timestamptz,
  unlock_reason text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (store_id, period_month)
);

-- 6. New Table: Dynamic LINE Notification Schedules (免 AI 自助增刪改 LINE 通知排程)
CREATE TABLE IF NOT EXISTS public.notification_schedules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id),
  notif_key text NOT NULL,
  notif_label text NOT NULL,
  is_enabled boolean NOT NULL DEFAULT true,
  send_time_hhmm text NOT NULL DEFAULT '16:15',
  schedule_days text[] NOT NULL DEFAULT ARRAY['MON','TUE','WED','THU','FRI','SAT','SUN'],
  recipient_mode text NOT NULL DEFAULT 'ALL_ACTIVE_STAFF' CHECK (recipient_mode IN ('ALL_ACTIVE_STAFF','TODAY_SHIFT_STATION','TODAY_TASK_ASSIGNEE','SPECIFIC_ROLES','CUSTOM_USERS')),
  target_roles text[] NOT NULL DEFAULT ARRAY['CEO','MANAGER'],
  target_stations text[] NOT NULL DEFAULT ARRAY[]::text[],
  target_task_keyword text,
  target_user_ids text[] NOT NULL DEFAULT ARRAY[]::text[],
  custom_message_prefix text,
  last_sent_at timestamptz,
  updated_by text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (store_id, notif_key)
);
CREATE INDEX IF NOT EXISTS idx_notif_sched_store_enabled ON public.notification_schedules(store_id, is_enabled);

-- 7. New Table: SaaS Dynamic Store Roles & Permission Matrix (雙模式並行)
CREATE TABLE IF NOT EXISTS public.store_roles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id),
  role_code text NOT NULL,
  display_name text NOT NULL,
  is_system_locked boolean NOT NULL DEFAULT false,
  is_active boolean NOT NULL DEFAULT true,
  permissions jsonb NOT NULL DEFAULT '{}'::jsonb,
  updated_by text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (store_id, role_code)
);

-- 8. Strict RLS & Zero-Anon Enforcement on All 6 New Tables
DO $$
DECLARE
  tbl text;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'inventory_stock_ledger',
    'accounting_expense_ledger',
    'ap_payment_batches',
    'accounting_period_locks',
    'notification_schedules',
    'store_roles'
  ]
  LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', tbl);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY;', tbl);
    EXECUTE format('REVOKE ALL ON TABLE public.%I FROM anon, authenticated;', tbl);
    EXECUTE format('DROP POLICY IF EXISTS deny_anon_auth_%I ON public.%I;', tbl, tbl);
    EXECUTE format('CREATE POLICY deny_anon_auth_%I ON public.%I AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false);', tbl, tbl);
  END LOOP;
END $$;

-- 9. Seed ZKS_001 Defaults (Roles, 8 LINE Notification Schedules, Operational Templates & Onboarding Guard = false)
INSERT INTO public.store_roles (store_id, role_code, display_name, is_system_locked, is_active, permissions)
VALUES
  ('ZKS_001','CEO','執行長',true,true,'{"view_financial_amounts":true,"view_dashboard":true,"view_erp":true,"view_accounting":true,"approve_ocr_and_forms":true,"manage_settings_and_notif":true,"manage_rbac":true,"field_launcher_mode":"FULL"}'::jsonb),
  ('ZKS_001','MANAGER','店長',false,true,'{"view_financial_amounts":false,"view_dashboard":true,"view_erp":true,"view_accounting":false,"approve_ocr_and_forms":true,"manage_settings_and_notif":true,"manage_rbac":false,"field_launcher_mode":"FULL"}'::jsonb),
  ('ZKS_001','TRAINEE_MANAGER','儲備幹部',false,true,'{"view_financial_amounts":false,"view_dashboard":true,"view_erp":true,"view_accounting":false,"approve_ocr_and_forms":false,"manage_settings_and_notif":false,"manage_rbac":false,"field_launcher_mode":"FULL"}'::jsonb),
  ('ZKS_001','ACCOUNTANT','會計',false,true,'{"view_financial_amounts":true,"view_dashboard":true,"view_erp":true,"view_accounting":true,"approve_ocr_and_forms":true,"manage_settings_and_notif":false,"manage_rbac":false,"field_launcher_mode":"FULL"}'::jsonb),
  ('ZKS_001','STAFF','門市夥伴',false,true,'{"view_financial_amounts":false,"view_dashboard":false,"view_erp":false,"view_accounting":false,"approve_ocr_and_forms":false,"manage_settings_and_notif":false,"manage_rbac":false,"field_launcher_mode":"FULL"}'::jsonb),
  ('ZKS_001','PART_TIME','工讀生',false,true,'{"view_financial_amounts":false,"view_dashboard":false,"view_erp":false,"view_accounting":false,"approve_ocr_and_forms":false,"manage_settings_and_notif":false,"manage_rbac":false,"field_launcher_mode":"MINIMAL_SCHEDULE_ONLY"}'::jsonb)
ON CONFLICT (store_id, role_code) DO NOTHING;

INSERT INTO public.notification_schedules (store_id, notif_key, notif_label, is_enabled, send_time_hhmm, schedule_days, recipient_mode, target_roles, target_stations, custom_message_prefix)
VALUES
  ('ZKS_001','RAIN_PREP_ALERT','三重雨天備料預警',true,'14:30',ARRAY['MON','TUE','WED','THU','FRI','SAT','SUN'],'TODAY_SHIFT_STATION',ARRAY['CEO','MANAGER'],ARRAY['備料區','值班幹部'],'🌧️ 三重雨天備料檢核提醒'),
  ('ZKS_001','PRE_OPEN_REMINDER','開店前溫控與固定任務提醒',true,'16:15',ARRAY['MON','TUE','WED','THU','FRI','SAT','SUN'],'TODAY_SHIFT_STATION',ARRAY['MANAGER','STAFF'],ARRAY['串烤台','油炸區','備料區','外場收銀'],'🔥 開店前準備（16:30）請完成三門冰箱溫控與檢核'),
  ('ZKS_001','TOMORROW_SHIFT_PUSH','明日班表與崗位推播',true,'20:00',ARRAY['MON','TUE','WED','THU','FRI','SAT','SUN'],'ALL_ACTIVE_STAFF',ARRAY['CEO','MANAGER','TRAINEE_MANAGER','STAFF','PART_TIME'],ARRAY[]::text[],'📅 明日班表與工作崗位提醒'),
  ('ZKS_001','CLOSING_CHECK_REMINDER','打烊盲盤／錢箱／總覽照提醒',true,'01:00',ARRAY['MON','TUE','WED','THU','FRI','SAT','SUN'],'TODAY_SHIFT_STATION',ARRAY['MANAGER','STAFF'],ARRAY['值班幹部','外場收銀','串烤台'],'🌙 打烊前（01:30）請完成隨機 5 樣盲盤、錢箱核對與打烊總覽照'),
  ('ZKS_001','DAILY_HEARTBEAT_REPORT','執行長每日營運總結快報',true,'01:45',ARRAY['MON','TUE','WED','THU','FRI','SAT','SUN'],'SPECIFIC_ROLES',ARRAY['CEO'],ARRAY[]::text[],'📊 準烤生三重創始店今日營運結算快報'),
  ('ZKS_001','WEEKLY_HEALTH_DIGEST','週一門市健康與成本週報',true,'09:00',ARRAY['MON'],'SPECIFIC_ROLES',ARRAY['CEO','MANAGER'],ARRAY[]::text[],'📈 本週門市健康總分與主要成本週報'),
  ('ZKS_001','MONTHLY_SCHEDULE_MILESTONE','每月 20/23/26/28 排班節點提醒',true,'10:00',ARRAY['DAY_20','DAY_23','DAY_26','DAY_28'],'ALL_ACTIVE_STAFF',ARRAY['CEO','MANAGER','TRAINEE_MANAGER','STAFF','PART_TIME'],ARRAY[]::text[],'🗓️ 每月排班與休假填報節點提醒'),
  ('ZKS_001','REALTIME_CIRCUIT_BREAKER','7 大異常即時熔斷通報',true,'00:00',ARRAY['MON','TUE','WED','THU','FRI','SAT','SUN'],'SPECIFIC_ROLES',ARRAY['CEO','MANAGER'],ARRAY[]::text[],'🚨 系統觸發 30% 異常熔斷線，請立即覆核')
ON CONFLICT (store_id, notif_key) DO NOTHING;

UPDATE public.stores
SET features_config = COALESCE(features_config, '{}'::jsonb) || jsonb_build_object(
  'enable_onboarding_wizard', false,
  'brand_title', '準烤生台式串烤',
  'store_display_name', '三重創始店',
  'staff_term', '夥伴',
  'employer_burden_pct', 18.5,
  'shift_templates', jsonb_build_array(
    jsonb_build_object('code','STD_NIGHT','label','標準班別','start','16:30','end','01:30')
  ),
  'station_list', jsonb_build_array('串烤台','油炸區','備料區','外場收銀','值班幹部'),
  'waste_reasons', jsonb_build_array(
    jsonb_build_object('code','CLOSING_LEFTOVER','label','打烊剩餘報廢'),
    jsonb_build_object('code','BURNT_MISTAKE','label','烤焦／操作失誤'),
    jsonb_build_object('code','EXPIRED','label','過期報廢'),
    jsonb_build_object('code','DEFECTIVE_RAW','label','原料瑕疵／損壞')
  )
)
WHERE store_id = 'ZKS_001';

-- 10. Upgraded Analytical Views (security_invoker = true, strict APPROVED + non-deleted filter)

CREATE OR REPLACE VIEW public.v_erp_inventory_valuation
WITH (security_invoker = true) AS
SELECT
  i.store_id,
  i.item_id AS sku_code,
  i.item_name,
  i.stock_type,
  i.cogs_category,
  i.unit,
  COALESCE(i.current_stock_qty, 0) AS current_stock_qty,
  COALESCE(i.safety_stock_qty, 0) AS safety_stock_qty,
  COALESCE(i.on_order_qty, 0) AS on_order_qty,
  COALESCE(NULLIF(i.avg_unit_cost, 0), NULLIF(i.latest_unit_cost, 0), 0) AS weighted_avg_cost,
  ROUND(COALESCE(i.current_stock_qty, 0) * COALESCE(NULLIF(i.avg_unit_cost, 0), NULLIF(i.latest_unit_cost, 0), 0), 2) AS stock_valuation_amt,
  GREATEST(0, COALESCE(i.safety_stock_qty, 0) - COALESCE(i.current_stock_qty, 0) - COALESCE(i.on_order_qty, 0)) AS suggested_order_qty,
  COALESCE(i.actual_yield_pct, i.standard_yield_pct, 100.00) AS effective_yield_pct,
  COALESCE(i.sauce_packaging_cost, 0) AS sauce_packaging_cost,
  i.supplier_name
FROM public.items_and_bom i
WHERE COALESCE(i.is_active, true) = true;

CREATE OR REPLACE VIEW public.v_erp_item_process_metrics
WITH (security_invoker = true) AS
WITH prep_30d AS (
  SELECT
    store_id,
    semi_item_id,
    COUNT(*) AS prep_runs_30d,
    SUM(COALESCE(produced_qty, 0)) AS total_produced_30d,
    SUM(COALESCE(prep_waste_qty, 0)) AS total_waste_30d
  FROM public.prep_conversion_logs
  WHERE produced_at >= (now() - interval '30 days')
  GROUP BY store_id, semi_item_id
)
SELECT
  i.store_id,
  i.item_id AS sku_code,
  i.item_name,
  i.process_stage,
  i.unit,
  COALESCE(i.standard_yield_pct, 100.00) AS standard_yield_pct,
  CASE
    WHEN (COALESCE(p.total_produced_30d, 0) + COALESCE(p.total_waste_30d, 0)) > 0
      THEN ROUND(LEAST(100.00, GREATEST(10.00, (p.total_produced_30d / NULLIF(p.total_produced_30d + p.total_waste_30d, 0)) * 100.00)), 2)
    ELSE COALESCE(i.actual_yield_pct, i.standard_yield_pct, 100.00)
  END AS actual_yield_pct,
  COALESCE(p.prep_runs_30d, 0) AS prep_runs_30d,
  COALESCE(p.total_waste_30d, 0) AS total_waste_30d,
  COALESCE(NULLIF(i.avg_unit_cost, 0), NULLIF(i.latest_unit_cost, 0), 0) AS base_unit_cost,
  COALESCE(i.sauce_packaging_cost, 0) AS sauce_packaging_cost,
  ROUND(
    (COALESCE(NULLIF(i.avg_unit_cost, 0), NULLIF(i.latest_unit_cost, 0), 0) /
      NULLIF(GREATEST(10.00, COALESCE(i.actual_yield_pct, i.standard_yield_pct, 100.00)) / 100.00, 0)
    ) + COALESCE(i.sauce_packaging_cost, 0),
    2
  ) AS true_process_unit_cost,
  COALESCE(i.selling_price, 0) AS selling_price
FROM public.items_and_bom i
LEFT JOIN prep_30d p ON p.store_id = i.store_id AND p.semi_item_id = i.item_id
WHERE COALESCE(i.is_active, true) = true;

CREATE OR REPLACE VIEW public.v_ap_aging_summary
WITH (security_invoker = true) AS
WITH unpaid AS (
  SELECT
    store_id,
    COALESCE(NULLIF(btrim(supplier_name), ''), '未分類廠商') AS supplier_name,
    COALESCE(total_amount, 0) AS amount,
    GREATEST(0, ((now() AT TIME ZONE 'Asia/Taipei')::date - voucher_date)) AS age_days
  FROM public.vouchers_and_stock
  WHERE COALESCE(is_deleted, false) = false
    AND COALESCE(ocr_review_status, 'CONFIRMED') IN ('APPROVED', 'CONFIRMED')
    AND doc_type IN ('PURCHASE_INVOICE', 'EXPENSE')
    AND COALESCE(reconciliation_status, 'PENDING') NOT IN ('PAID', 'VOID')
)
SELECT
  store_id,
  supplier_name,
  COUNT(*) AS unpaid_voucher_count,
  COALESCE(SUM(amount) FILTER (WHERE age_days <= 30), 0) AS bucket_0_30,
  COALESCE(SUM(amount) FILTER (WHERE age_days BETWEEN 31 AND 60), 0) AS bucket_31_60,
  COALESCE(SUM(amount) FILTER (WHERE age_days > 60), 0) AS bucket_61_plus,
  COALESCE(SUM(amount), 0) AS total_ap_balance
FROM unpaid
GROUP BY store_id, supplier_name;

CREATE OR REPLACE VIEW public.v_tax_input_invoice_report
WITH (security_invoker = true) AS
SELECT
  store_id,
  to_char(voucher_date, 'YYYY-MM') AS period_month,
  voucher_date AS doc_date,
  'VOUCHER'::text AS source_type,
  COALESCE(supplier_name, '未分類') AS vendor_name,
  COALESCE(seller_tax_id, '') AS seller_tax_id,
  COALESCE(invoice_no, '') AS invoice_no,
  COALESCE(tax_type, 'TAXABLE_5') AS tax_type,
  CASE WHEN COALESCE(tax_type, 'TAXABLE_5') = 'TAXABLE_5'
    THEN ROUND(COALESCE(total_amount, 0) / 1.05, 0)
    ELSE COALESCE(total_amount, 0)
  END AS net_amount,
  CASE WHEN COALESCE(tax_type, 'TAXABLE_5') = 'TAXABLE_5'
    THEN COALESCE(NULLIF(tax_amount, 0), COALESCE(total_amount, 0) - ROUND(COALESCE(total_amount, 0) / 1.05, 0))
    ELSE 0
  END AS tax_amount,
  COALESCE(total_amount, 0) AS gross_amount
FROM public.vouchers_and_stock
WHERE COALESCE(is_deleted, false) = false
  AND COALESCE(ocr_review_status, 'APPROVED') = 'APPROVED'
  AND doc_type IN ('PURCHASE_INVOICE', 'EXPENSE')
UNION ALL
SELECT
  store_id,
  period_month,
  expense_date AS doc_date,
  'EXPENSE'::text AS source_type,
  vendor_name,
  COALESCE(seller_tax_id, '') AS seller_tax_id,
  COALESCE(invoice_no, '') AS invoice_no,
  tax_type,
  net_amount,
  tax_amount,
  gross_amount
FROM public.accounting_expense_ledger
WHERE COALESCE(is_deleted, false) = false
  AND approval_status = 'APPROVED';

CREATE OR REPLACE VIEW public.v_pnl_monthly_accrual
WITH (security_invoker = true) AS
WITH months AS (
  SELECT store_id, to_char((now() AT TIME ZONE 'Asia/Taipei')::date, 'YYYY-MM') AS period_month FROM public.stores
  UNION
  SELECT DISTINCT store_id, to_char(business_date, 'YYYY-MM') FROM public.pos_sales_log WHERE COALESCE(is_deleted, false) = false
  UNION
  SELECT DISTINCT store_id, to_char(voucher_date, 'YYYY-MM') FROM public.vouchers_and_stock WHERE COALESCE(is_deleted, false) = false
  UNION
  SELECT DISTINCT store_id, period_month FROM public.accounting_expense_ledger WHERE COALESCE(is_deleted, false) = false
),
sales AS (
  SELECT
    store_id,
    to_char(business_date, 'YYYY-MM') AS period_month,
    COALESCE(SUM(gross_revenue) FILTER (WHERE channel = 'DINE_IN'), 0) AS rev_dine_in,
    COALESCE(SUM(gross_revenue) FILTER (WHERE channel = 'TAKEOUT'), 0) AS rev_takeout,
    COALESCE(SUM(gross_revenue) FILTER (WHERE channel = 'DELIVERY'), 0) AS rev_delivery,
    COALESCE(SUM(gross_revenue), 0) AS gross_revenue,
    COALESCE(SUM(void_discount_amount), 0) AS void_discount_amount,
    COALESCE(SUM(GREATEST(0, COALESCE(gross_revenue,0) - COALESCE(void_discount_amount,0))), 0) AS net_sales,
    COALESCE(SUM(platform_commission), 0) AS platform_commission,
    COALESCE(SUM(packaging_cost), 0) AS packaging_cost
  FROM public.pos_sales_log
  WHERE COALESCE(is_deleted, false) = false
  GROUP BY store_id, to_char(business_date, 'YYYY-MM')
),
cogs AS (
  SELECT
    store_id,
    to_char(voucher_date, 'YYYY-MM') AS period_month,
    COALESCE(SUM(total_amount), 0) AS approved_purchases
  FROM public.vouchers_and_stock
  WHERE COALESCE(is_deleted, false) = false
    AND COALESCE(ocr_review_status, 'CONFIRMED') IN ('APPROVED', 'CONFIRMED')
    AND doc_type = 'PURCHASE_INVOICE'
  GROUP BY store_id, to_char(voucher_date, 'YYYY-MM')
),
payroll AS (
  SELECT
    store_id,
    pay_month AS period_month,
    COALESCE(SUM(COALESCE(base_salary,0) + COALESCE(overtime_pay,0) + COALESCE(bonus_allowance,0) - COALESCE(deductions,0)), 0) AS payroll_base_total
  FROM public.payroll_slips
  WHERE approval_status IN ('ACCOUNTANT_APPROVED','CEO_RELEASED')
  GROUP BY store_id, pay_month
),
sched_labor AS (
  SELECT
    ss.store_id,
    to_char(ss.shift_date, 'YYYY-MM') AS period_month,
    COALESCE(SUM(GREATEST(0, COALESCE(ss.end_hour, 25) - COALESCE(ss.start_hour, 16)) * COALESCE(sw.base_rate, 200)), 0) AS est_sched_labor
  FROM public.shift_schedules ss
  LEFT JOIN public.staff_auth_whitelist sw ON sw.store_id = ss.store_id AND sw.line_user_id = ss.staff_line_user_id
  WHERE COALESCE(ss.is_day_off, false) = false
  GROUP BY ss.store_id, to_char(ss.shift_date, 'YYYY-MM')
),
opex AS (
  SELECT
    store_id,
    period_month,
    COALESCE(SUM(gross_amount) FILTER (WHERE expense_category = 'UTILITIES'), 0) AS opex_utilities,
    COALESCE(SUM(gross_amount) FILTER (WHERE expense_category = 'RENT'), 0) AS opex_rent,
    COALESCE(SUM(gross_amount) FILTER (WHERE expense_category = 'REPAIR'), 0) AS opex_repair,
    COALESCE(SUM(gross_amount) FILTER (WHERE expense_category = 'MARKETING'), 0) AS opex_marketing,
    COALESCE(SUM(gross_amount) FILTER (WHERE expense_category IN ('SUPPLIES','MISC')), 0) AS opex_supplies_misc,
    COALESCE(SUM(gross_amount) FILTER (WHERE expense_category = 'PLATFORM_FEE'), 0) AS opex_platform_extra,
    COALESCE(SUM(gross_amount), 0) AS opex_total
  FROM public.accounting_expense_ledger
  WHERE COALESCE(is_deleted, false) = false AND approval_status = 'APPROVED'
  GROUP BY store_id, period_month
)
SELECT
  m.store_id,
  m.period_month,
  COALESCE(s.rev_dine_in, 0) AS rev_dine_in,
  COALESCE(s.rev_takeout, 0) AS rev_takeout,
  COALESCE(s.rev_delivery, 0) AS rev_delivery,
  COALESCE(s.void_discount_amount, 0) AS void_discount_amount,
  COALESCE(s.net_sales, 0) AS net_sales,
  COALESCE(c.approved_purchases, 0) AS cogs_food_purchases,
  COALESCE(s.packaging_cost, 0) AS cogs_packaging,
  (COALESCE(c.approved_purchases, 0) + COALESCE(s.packaging_cost, 0)) AS total_cogs,
  (COALESCE(s.net_sales, 0) - COALESCE(c.approved_purchases, 0) - COALESCE(s.packaging_cost, 0)) AS gross_profit,
  CASE WHEN COALESCE(p.payroll_base_total, 0) > 0 THEN p.payroll_base_total ELSE COALESCE(sl.est_sched_labor, 0) END AS labor_direct,
  ROUND((CASE WHEN COALESCE(p.payroll_base_total, 0) > 0 THEN p.payroll_base_total ELSE COALESCE(sl.est_sched_labor, 0) END) * (COALESCE((st.features_config->>'employer_burden_pct')::numeric, 18.5) / 100.0), 0) AS labor_employer_burden,
  ROUND((CASE WHEN COALESCE(p.payroll_base_total, 0) > 0 THEN p.payroll_base_total ELSE COALESCE(sl.est_sched_labor, 0) END) * (1.0 + COALESCE((st.features_config->>'employer_burden_pct')::numeric, 18.5) / 100.0), 0) AS total_labor_cost,
  (COALESCE(s.platform_commission, 0) + COALESCE(o.opex_platform_extra, 0)) AS opex_platform_commission,
  COALESCE(o.opex_utilities, 0) AS opex_utilities,
  COALESCE(o.opex_rent, 0) AS opex_rent,
  COALESCE(o.opex_repair, 0) AS opex_repair,
  COALESCE(o.opex_marketing, 0) AS opex_marketing,
  COALESCE(o.opex_supplies_misc, 0) AS opex_supplies_misc,
  (COALESCE(s.platform_commission, 0) + COALESCE(o.opex_total, 0)) AS total_opex,
  (
    COALESCE(s.net_sales, 0)
    - (COALESCE(c.approved_purchases, 0) + COALESCE(s.packaging_cost, 0))
    - ROUND((CASE WHEN COALESCE(p.payroll_base_total, 0) > 0 THEN p.payroll_base_total ELSE COALESCE(sl.est_sched_labor, 0) END) * (1.0 + COALESCE((st.features_config->>'employer_burden_pct')::numeric, 18.5) / 100.0), 0)
    - (COALESCE(s.platform_commission, 0) + COALESCE(o.opex_total, 0))
  ) AS operating_profit
FROM months m
JOIN public.stores st ON st.store_id = m.store_id
LEFT JOIN sales s ON s.store_id = m.store_id AND s.period_month = m.period_month
LEFT JOIN cogs c ON c.store_id = m.store_id AND c.period_month = m.period_month
LEFT JOIN payroll p ON p.store_id = m.store_id AND p.period_month = m.period_month
LEFT JOIN sched_labor sl ON sl.store_id = m.store_id AND sl.period_month = m.period_month
LEFT JOIN opex o ON o.store_id = m.store_id AND o.period_month = m.period_month;

-- Upgrade v_dashboard_prime_cost_and_bep to use APPROVED-only vouchers, net sales, and dual-track labor!
CREATE OR REPLACE VIEW public.v_dashboard_prime_cost_and_bep
WITH (security_invoker = true) AS
WITH cur AS (
  SELECT
    p.store_id,
    p.net_sales AS mtd_revenue,
    GREATEST(0, p.net_sales - p.opex_platform_commission - p.cogs_packaging) AS mtd_channel_net,
    p.total_cogs AS mtd_food_cost,
    p.total_labor_cost AS mtd_labor_cost
  FROM public.v_pnl_monthly_accrual p
  WHERE p.period_month = to_char((now() AT TIME ZONE 'Asia/Taipei')::date, 'YYYY-MM')
)
SELECT
  s.store_id,
  s.store_id AS store_code,
  COALESCE(c.mtd_revenue, 0) AS mtd_revenue,
  COALESCE(c.mtd_channel_net, 0) AS mtd_channel_net,
  COALESCE(c.mtd_food_cost, 0) AS mtd_food_cost,
  COALESCE(c.mtd_labor_cost, 0) AS mtd_labor_cost,
  CASE WHEN COALESCE(c.mtd_revenue, 0) > 0 THEN ROUND((COALESCE(c.mtd_food_cost, 0) / c.mtd_revenue) * 100, 2) ELSE 0 END AS food_cost_rate_pct,
  CASE WHEN COALESCE(c.mtd_revenue, 0) > 0 THEN ROUND((COALESCE(c.mtd_labor_cost, 0) / c.mtd_revenue) * 100, 2) ELSE 0 END AS labor_cost_rate_pct,
  CASE WHEN COALESCE(c.mtd_revenue, 0) > 0 THEN ROUND(((COALESCE(c.mtd_food_cost, 0) + COALESCE(c.mtd_labor_cost, 0)) / c.mtd_revenue) * 100, 2) ELSE 0 END AS prime_cost_pct,
  CASE
    WHEN COALESCE(c.mtd_revenue, 0) = 0 THEN 'GREEN'
    WHEN ((COALESCE(c.mtd_food_cost, 0) + COALESCE(c.mtd_labor_cost, 0)) / c.mtd_revenue) > 0.70 THEN 'RED'
    WHEN ((COALESCE(c.mtd_food_cost, 0) + COALESCE(c.mtd_labor_cost, 0)) / c.mtd_revenue) > 0.65 THEN 'YELLOW'
    ELSE 'GREEN'
  END AS prime_cost_light,
  s.monthly_fixed_cost,
  CASE
    WHEN COALESCE(c.mtd_revenue, 0) > 0 AND (1 - (COALESCE(c.mtd_food_cost, 0) / c.mtd_revenue)) > 0.05
      THEN ROUND(s.monthly_fixed_cost / (1 - (COALESCE(c.mtd_food_cost, 0) / c.mtd_revenue)), 0)
    ELSE ROUND(s.monthly_fixed_cost / 0.60, 0)
  END AS bep_target_revenue,
  CASE
    WHEN s.monthly_fixed_cost > 0 THEN LEAST(200, ROUND((COALESCE(c.mtd_revenue, 0) / GREATEST(1,
      CASE
        WHEN COALESCE(c.mtd_revenue, 0) > 0 AND (1 - (COALESCE(c.mtd_food_cost, 0) / c.mtd_revenue)) > 0.05
          THEN s.monthly_fixed_cost / (1 - (COALESCE(c.mtd_food_cost, 0) / c.mtd_revenue))
        ELSE s.monthly_fixed_cost / 0.60
      END
    )) * 100, 1))
    ELSE 0
  END AS bep_progress_pct
FROM public.stores s
LEFT JOIN cur c ON c.store_id = s.store_id;
