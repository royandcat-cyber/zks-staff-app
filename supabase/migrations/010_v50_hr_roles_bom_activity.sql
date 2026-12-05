-- ZKS-AIO OS v5.0 Migration (Public Repo Safe Mirror)
-- Six Roles (TRAINEE_MANAGER, PART_TIME), AI OCR Double Check, Menu BOM Recipes,
-- Monthly Scheduling (20->23->26->28), Station/Task Visual Board, 4 HR Forms, Payroll & Activity Timeline

ALTER TABLE public.staff_auth_whitelist DROP CONSTRAINT IF EXISTS staff_auth_whitelist_role_check;
ALTER TABLE public.staff_auth_whitelist
  ADD CONSTRAINT staff_auth_whitelist_role_check
  CHECK (role IN ('CEO', 'MANAGER', 'TRAINEE_MANAGER', 'ACCOUNTANT', 'STAFF', 'PART_TIME'));

ALTER TABLE public.approval_audit_logs DROP CONSTRAINT IF EXISTS approval_audit_logs_actor_role_check;
ALTER TABLE public.approval_audit_logs
  ADD CONSTRAINT approval_audit_logs_actor_role_check
  CHECK (actor_role IN ('CEO', 'MANAGER', 'TRAINEE_MANAGER', 'ACCOUNTANT', 'STAFF', 'PART_TIME'));

ALTER TABLE public.approval_audit_logs DROP CONSTRAINT IF EXISTS approval_audit_logs_alert_category_check;
ALTER TABLE public.approval_audit_logs
  ADD CONSTRAINT approval_audit_logs_alert_category_check
  CHECK (alert_category IN (
    'PRICE_VARIANCE','THREE_WAY_MATCH','PO_OVER_LIMIT','WASTE_AVT','CASH_POS_FRAUD',
    'TEMP_TASK_OVERDUE','EQUIPMENT_REPAIR','RBAC_CHANGE','MASTER_DATA_APPROVAL','SELF_CORRECTION',
    'OCR_DOUBLE_CHECK','HR_FORM_APPROVAL','SHIFT_SCHEDULE_APPROVAL','PAYROLL_APPROVAL'
  ));

ALTER TABLE public.approval_audit_logs DROP CONSTRAINT IF EXISTS approval_audit_logs_action_check;
ALTER TABLE public.approval_audit_logs
  ADD CONSTRAINT approval_audit_logs_action_check
  CHECK (action IN (
    'APPROVED','MODIFIED_APPROVED','REJECTED','RESOLVED','RECOUNT_REQUESTED',
    'ROLE_UPDATED','DEACTIVATED','SELF_EDITED','SELF_SOFT_DELETED',
    'CONFIRMED','RETURNED','ACCOUNTANT_APPROVED','CEO_RELEASED'
  ));

ALTER TABLE public.vouchers_and_stock
  ADD COLUMN IF NOT EXISTS ai_items_json jsonb NOT NULL DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS ocr_review_status text NOT NULL DEFAULT 'PENDING_REVIEW'
    CHECK (ocr_review_status IN ('PENDING_REVIEW','CONFIRMED','REJECTED')),
  ADD COLUMN IF NOT EXISTS reviewed_by text,
  ADD COLUMN IF NOT EXISTS reviewed_at timestamptz;

ALTER TABLE public.shift_schedules
  ADD COLUMN IF NOT EXISTS staff_line_user_id text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS station_name text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS assigned_tasks jsonb NOT NULL DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS is_day_off boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS approval_status text NOT NULL DEFAULT 'APPROVED'
    CHECK (approval_status IN ('DRAFT','PENDING_CEO','APPROVED','REJECTED')),
  ADD COLUMN IF NOT EXISTS approved_by text,
  ADD COLUMN IF NOT EXISTS approved_at timestamptz;

CREATE TABLE IF NOT EXISTS public.menu_bom_recipes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id),
  menu_item_name text NOT NULL,
  ingredient_item_id text NOT NULL DEFAULT '',
  ingredient_name text NOT NULL,
  qty_per_serving numeric(10,3) NOT NULL DEFAULT 1,
  unit text NOT NULL DEFAULT '份',
  unit_cost numeric(12,2) NOT NULL DEFAULT 0,
  selling_price numeric(12,2) NOT NULL DEFAULT 0,
  is_deleted boolean NOT NULL DEFAULT false,
  created_by text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.shift_availability_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id),
  target_month text NOT NULL,
  request_date date NOT NULL,
  verified_user_id text NOT NULL,
  staff_name text NOT NULL,
  staff_role text NOT NULL DEFAULT 'STAFF',
  availability_type text NOT NULL CHECK (availability_type IN ('DAY_OFF','PT_AVAILABLE','PT_UNAVAILABLE')),
  time_slot text NOT NULL DEFAULT '',
  notes text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (store_id, verified_user_id, request_date)
);

CREATE TABLE IF NOT EXISTS public.daily_task_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id),
  task_date date NOT NULL DEFAULT CURRENT_DATE,
  station_name text NOT NULL DEFAULT '綜合支援',
  task_title text NOT NULL,
  assignee_name text NOT NULL,
  assignee_user_id text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','IN_PROGRESS','DONE')),
  assigned_by text NOT NULL DEFAULT '',
  completed_by text,
  completed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.hr_form_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id),
  form_type text NOT NULL CHECK (form_type IN ('LEAVE','OVERTIME','BUSINESS_TRIP','FORGOT_CLOCK')),
  leave_subtype text NOT NULL DEFAULT 'NONE'
    CHECK (leave_subtype IN ('NONE','ANNUAL','COMP_OFF','SICK','MENSTRUAL','PERSONAL','OFFICIAL')),
  form_date date NOT NULL DEFAULT CURRENT_DATE,
  start_time text NOT NULL DEFAULT '',
  end_time text NOT NULL DEFAULT '',
  hours numeric(6,2) NOT NULL DEFAULT 0,
  late_minutes integer NOT NULL DEFAULT 0,
  trip_location text NOT NULL DEFAULT '',
  est_expense numeric(12,2) NOT NULL DEFAULT 0,
  clock_type text NOT NULL DEFAULT '' CHECK (clock_type IN ('','CLOCK_IN','CLOCK_OUT')),
  overtime_mode text NOT NULL DEFAULT 'PAY' CHECK (overtime_mode IN ('PAY','COMP_OFF')),
  reason text NOT NULL DEFAULT '',
  applicant_user_id text NOT NULL,
  applicant_name text NOT NULL,
  applicant_role text NOT NULL DEFAULT 'STAFF',
  approval_stage text NOT NULL DEFAULT 'PENDING_MANAGER'
    CHECK (approval_stage IN ('PENDING_MANAGER','PENDING_CEO','APPROVED','REJECTED')),
  manager_approved_by text,
  manager_approved_at timestamptz,
  ceo_approved_by text,
  ceo_approved_at timestamptz,
  review_comment text NOT NULL DEFAULT '',
  is_deleted boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.hr_leave_balances (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id),
  year integer NOT NULL DEFAULT EXTRACT(YEAR FROM CURRENT_DATE)::integer,
  verified_user_id text NOT NULL,
  staff_name text NOT NULL,
  required_off_days numeric(5,1) NOT NULL DEFAULT 8,
  taken_off_days numeric(5,1) NOT NULL DEFAULT 0,
  annual_leave_total_days numeric(5,1) NOT NULL DEFAULT 7,
  annual_leave_used_days numeric(5,1) NOT NULL DEFAULT 0,
  late_minutes_ytd integer NOT NULL DEFAULT 0,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (store_id, year, verified_user_id)
);

CREATE TABLE IF NOT EXISTS public.payroll_slips (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id),
  pay_month text NOT NULL,
  verified_user_id text NOT NULL,
  staff_name text NOT NULL,
  staff_role text NOT NULL DEFAULT 'STAFF',
  base_salary numeric(12,2) NOT NULL DEFAULT 0,
  overtime_pay numeric(12,2) NOT NULL DEFAULT 0,
  bonus_allowance numeric(12,2) NOT NULL DEFAULT 0,
  deductions numeric(12,2) NOT NULL DEFAULT 0,
  net_pay numeric(12,2) NOT NULL DEFAULT 0,
  work_hours numeric(6,2) NOT NULL DEFAULT 0,
  overtime_hours numeric(6,2) NOT NULL DEFAULT 0,
  leave_hours numeric(6,2) NOT NULL DEFAULT 0,
  late_minutes integer NOT NULL DEFAULT 0,
  approval_status text NOT NULL DEFAULT 'DRAFT'
    CHECK (approval_status IN ('DRAFT','ACCOUNTANT_APPROVED','CEO_RELEASED','REJECTED')),
  accountant_approved_by text,
  accountant_approved_at timestamptz,
  ceo_approved_by text,
  ceo_approved_at timestamptz,
  notes text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (store_id, pay_month, verified_user_id)
);

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'menu_bom_recipes','shift_availability_requests','daily_task_assignments',
    'hr_form_requests','hr_leave_balances','payroll_slips'
  ] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY;', t);
    EXECUTE format('DROP POLICY IF EXISTS deny_client_all ON public.%I;', t);
    EXECUTE format('CREATE POLICY deny_client_all ON public.%I AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false);', t);
  END LOOP;
END $$;

REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon, authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon, authenticated;
