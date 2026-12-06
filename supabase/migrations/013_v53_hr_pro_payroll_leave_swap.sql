-- ============================================================================
-- ZKS-AIO OS v5.3 Migration 013
-- 1. Private Permanent Photo Archive Bucket (zks-evidence-archive)
-- 2. Deep OCR & Photo Evidence Columns (vouchers_and_stock, compliance_assets)
-- 3. HR Pro Tables (shift_swap_requests, taiwan_public_holidays) + Columns
-- 4. 5 Isolated Mock Test Staff (TEST_MOCK_STAFF_01..05) for Schedule Testing
-- 5. HR Compliance Views (v_hr_employee_leave_entitlement, v_hr_labor_law_audit)
-- ============================================================================

-- 1. Private Supabase Storage Bucket for Permanent Photo Evidence (public = false)
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'zks-evidence-archive',
  'zks-evidence-archive',
  false,
  5242880,
  ARRAY['image/jpeg','image/png','image/webp']
)
ON CONFLICT (id) DO UPDATE SET
  public = false,
  file_size_limit = 5242880,
  allowed_mime_types = ARRAY['image/jpeg','image/png','image/webp'];

-- 2. Additive Columns for Photo Archive & Deep OCR
ALTER TABLE public.vouchers_and_stock
  ADD COLUMN IF NOT EXISTS storage_path text,
  ADD COLUMN IF NOT EXISTS ai_math_mismatch boolean DEFAULT false,
  ADD COLUMN IF NOT EXISTS transfer_ref_no text,
  ADD COLUMN IF NOT EXISTS transfer_fee numeric(10,2) DEFAULT 0;

ALTER TABLE public.compliance_assets
  ADD COLUMN IF NOT EXISTS storage_path text,
  ADD COLUMN IF NOT EXISTS ai_detected_temp_c numeric(5,2),
  ADD COLUMN IF NOT EXISTS temp_discrepancy_flag boolean DEFAULT false,
  ADD COLUMN IF NOT EXISTS ai_inspection_summary text;

-- 3. Additive HR Pro Columns on Existing Tables
ALTER TABLE public.staff_auth_whitelist
  ADD COLUMN IF NOT EXISTS hire_date date DEFAULT '2025-01-01',
  ADD COLUMN IF NOT EXISTS employment_type text DEFAULT 'FULL_TIME',
  ADD COLUMN IF NOT EXISTS insurance_bracket numeric(10,2) DEFAULT 28590,
  ADD COLUMN IF NOT EXISTS dependents_count smallint DEFAULT 0,
  ADD COLUMN IF NOT EXISTS voluntary_pension_pct numeric(4,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS bank_code text,
  ADD COLUMN IF NOT EXISTS bank_account_last5 text;

ALTER TABLE public.hr_leave_balances
  ADD COLUMN IF NOT EXISTS comp_leave_total_hours numeric(6,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS comp_leave_used_hours numeric(6,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS annual_leave_expiry_date date;

ALTER TABLE public.payroll_slips
  ADD COLUMN IF NOT EXISTS ot_134_hours numeric(6,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS ot_167_hours numeric(6,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS ot_holiday_hours numeric(6,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS labor_ins_emp numeric(10,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS health_ins_emp numeric(10,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS voluntary_pension_emp numeric(10,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS leave_deduction numeric(10,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS employer_total_burden numeric(10,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS employee_acked_at timestamptz;

-- 4. New Table: Shift Swap & Cover Requests (夥伴換班／代班簽核)
CREATE TABLE IF NOT EXISTS public.shift_swap_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id),
  requester_user_id text NOT NULL,
  requester_name text NOT NULL,
  requester_shift_date date NOT NULL,
  target_user_id text NOT NULL,
  target_name text NOT NULL,
  target_shift_date date,
  swap_type text NOT NULL DEFAULT 'SWAP' CHECK (swap_type IN ('SWAP','COVER')),
  reason text,
  status text NOT NULL DEFAULT 'PENDING_PEER' CHECK (status IN ('PENDING_PEER','PENDING_MANAGER','APPROVED','REJECTED')),
  peer_agreed_at timestamptz,
  manager_approved_by text,
  manager_approved_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_shift_swap_store_status ON public.shift_swap_requests(store_id, status, created_at DESC);

-- 5. New Table: Taiwan Public Holidays (2026-2027 台灣國定假日表)
CREATE TABLE IF NOT EXISTS public.taiwan_public_holidays (
  holiday_date date PRIMARY KEY,
  holiday_name text NOT NULL,
  is_double_pay boolean NOT NULL DEFAULT true,
  year integer NOT NULL
);

-- 6. Strict RLS on New Tables (Zero Anon Access)
DO $$
DECLARE
  tbl text;
BEGIN
  FOREACH tbl IN ARRAY ARRAY['shift_swap_requests','taiwan_public_holidays']
  LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', tbl);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY;', tbl);
    EXECUTE format('REVOKE ALL ON TABLE public.%I FROM anon, authenticated;', tbl);
    EXECUTE format('DROP POLICY IF EXISTS deny_anon_auth_%I ON public.%I;', tbl, tbl);
    EXECUTE format('CREATE POLICY deny_anon_auth_%I ON public.%I AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false);', tbl, tbl);
  END LOOP;
END $$;

-- 7. Seed Taiwan Public Holidays (2026-2027)
INSERT INTO public.taiwan_public_holidays (holiday_date, holiday_name, is_double_pay, year) VALUES
  ('2026-01-01','元旦',true,2026),
  ('2026-02-16','農曆除夕',true,2026),
  ('2026-02-17','春節初一',true,2026),
  ('2026-02-18','春節初二',true,2026),
  ('2026-02-19','春節初三',true,2026),
  ('2026-02-28','和平紀念日',true,2026),
  ('2026-04-04','兒童節',true,2026),
  ('2026-04-05','清明節',true,2026),
  ('2026-05-01','勞動節',true,2026),
  ('2026-06-19','端午節',true,2026),
  ('2026-09-25','中秋節',true,2026),
  ('2026-10-10','國慶日',true,2026),
  ('2027-01-01','元旦',true,2027),
  ('2027-02-05','農曆除夕',true,2027),
  ('2027-02-06','春節初一',true,2027),
  ('2027-02-07','春節初二',true,2027),
  ('2027-02-08','春節初三',true,2027),
  ('2027-02-28','和平紀念日',true,2027),
  ('2027-04-04','兒童節',true,2027),
  ('2027-04-05','清明節',true,2027),
  ('2027-05-01','勞動節',true,2027),
  ('2027-06-09','端午節',true,2027),
  ('2027-09-15','中秋節',true,2027),
  ('2027-10-10','國慶日',true,2027)
ON CONFLICT (holiday_date) DO NOTHING;

-- 8. Seed 5 Isolated Mock Test Staff (TEST_MOCK_STAFF_01..05) for Schedule Matrix Testing
-- Can be cleanly wiped anytime via HR_MOCK_STAFF_CLEANUP without touching real staff!
INSERT INTO public.staff_auth_whitelist (
  store_id, line_user_id, staff_name, role, is_active, status,
  pay_type, base_rate, hire_date, employment_type, insurance_bracket
)
VALUES
  ('ZKS_001','TEST_MOCK_STAFF_01','(測試) 阿明','MANAGER',true,'ACTIVE','MONTHLY',42000,'2023-03-01','FULL_TIME',42000),
  ('ZKS_001','TEST_MOCK_STAFF_02','(測試) 小凱','TRAINEE_MANAGER',true,'ACTIVE','MONTHLY',36000,'2024-06-01','FULL_TIME',36300),
  ('ZKS_001','TEST_MOCK_STAFF_03','(測試) 阿豪','STAFF',true,'ACTIVE','MONTHLY',33000,'2025-02-01','FULL_TIME',33300),
  ('ZKS_001','TEST_MOCK_STAFF_04','(測試) 小美','STAFF',true,'ACTIVE','MONTHLY',32000,'2025-08-01','FULL_TIME',33300),
  ('ZKS_001','TEST_MOCK_STAFF_05','(測試) 小宇','PART_TIME',true,'ACTIVE','HOURLY',200,'2026-01-15','PART_TIME',28590)
ON CONFLICT (store_id, line_user_id) DO NOTHING;

-- 9. HR Compliance Views (security_invoker = true)
CREATE OR REPLACE VIEW public.v_hr_employee_leave_entitlement
WITH (security_invoker = true) AS
WITH tenure AS (
  SELECT
    sw.store_id,
    sw.line_user_id,
    sw.staff_name,
    sw.role,
    sw.employment_type,
    COALESCE(sw.hire_date, '2025-01-01'::date) AS hire_date,
    EXTRACT(YEAR FROM age((now() AT TIME ZONE 'Asia/Taipei')::date, COALESCE(sw.hire_date, '2025-01-01'::date)))::int AS years_served,
    (EXTRACT(YEAR FROM age((now() AT TIME ZONE 'Asia/Taipei')::date, COALESCE(sw.hire_date, '2025-01-01'::date)))::int * 12
      + EXTRACT(MONTH FROM age((now() AT TIME ZONE 'Asia/Taipei')::date, COALESCE(sw.hire_date, '2025-01-01'::date)))::int) AS months_served
  FROM public.staff_auth_whitelist sw
  WHERE sw.is_active = true
)
SELECT
  t.store_id,
  t.line_user_id,
  t.staff_name,
  t.role,
  t.employment_type,
  t.hire_date,
  t.years_served,
  CASE
    WHEN t.months_served < 6 THEN 0
    WHEN t.years_served < 1 THEN 3
    WHEN t.years_served = 1 THEN 7
    WHEN t.years_served = 2 THEN 10
    WHEN t.years_served IN (3, 4) THEN 14
    WHEN t.years_served BETWEEN 5 AND 9 THEN 15
    ELSE LEAST(30, 15 + (t.years_served - 9))
  END AS statutory_annual_days,
  COALESCE(lb.annual_leave_used_days, 0) AS annual_leave_used_days,
  COALESCE(lb.comp_leave_total_hours, 0) - COALESCE(lb.comp_leave_used_hours, 0) AS comp_leave_remaining_hours
FROM tenure t
LEFT JOIN public.hr_leave_balances lb
  ON lb.store_id = t.store_id
  AND lb.verified_user_id = t.line_user_id
  AND lb.year = EXTRACT(YEAR FROM (now() AT TIME ZONE 'Asia/Taipei')::date)::int;

CREATE OR REPLACE VIEW public.v_hr_labor_law_audit
WITH (security_invoker = true) AS
WITH work_days AS (
  SELECT
    store_id,
    staff_line_user_id,
    staff_name,
    shift_date,
    start_hour,
    end_hour,
    GREATEST(0, COALESCE(end_hour, 25) - COALESCE(start_hour, 16)) AS shift_hours,
    LAG(shift_date) OVER (PARTITION BY store_id, staff_line_user_id ORDER BY shift_date) AS prev_date,
    LAG(end_hour) OVER (PARTITION BY store_id, staff_line_user_id ORDER BY shift_date) AS prev_end_hour
  FROM public.shift_schedules
  WHERE COALESCE(is_day_off, false) = false
)
SELECT
  store_id,
  staff_line_user_id,
  staff_name,
  shift_date,
  shift_hours,
  CASE
    WHEN prev_date IS NOT NULL AND (shift_date - prev_date) = 1
      AND ((24 - COALESCE(prev_end_hour, 25)) + COALESCE(start_hour, 16)) < 11
    THEN true ELSE false
  END AS rest_interval_lt_11h_alert
FROM work_days;
