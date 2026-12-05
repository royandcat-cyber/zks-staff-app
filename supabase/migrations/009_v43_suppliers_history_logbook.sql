-- Migration 009: ZKS-AIO OS v4.3 Suppliers Master, Shift Logbooks, Soft-Delete Personal History & Master Data Approval
-- Mirrors live migration zks_009_v43_suppliers_history_logbook on zks-aio-os (srewaplmqapyakbxqcvd).
BEGIN;

CREATE TABLE IF NOT EXISTS public.suppliers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id) ON DELETE CASCADE,
  supplier_name text NOT NULL,
  contact_name text DEFAULT '',
  line_group_hint text DEFAULT '',
  payment_terms text NOT NULL DEFAULT 'MONTHLY' CHECK (payment_terms IN ('CASH', 'MONTHLY', 'TRANSFER')),
  delivery_days text DEFAULT '',
  approval_status text NOT NULL DEFAULT 'PENDING' CHECK (approval_status IN ('PENDING', 'APPROVED', 'REJECTED')),
  is_active boolean NOT NULL DEFAULT false,
  created_by_id text,
  created_by_name text,
  approved_by text,
  created_at timestamptz NOT NULL DEFAULT NOW(),
  UNIQUE (store_id, supplier_name)
);

CREATE INDEX IF NOT EXISTS idx_suppliers_store ON public.suppliers (store_id, approval_status);

CREATE TABLE IF NOT EXISTS public.shift_logbooks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id) ON DELETE CASCADE,
  log_date date NOT NULL DEFAULT ((now() AT TIME ZONE 'Asia/Taipei')::date),
  shift_slot text NOT NULL DEFAULT 'CLOSE' CHECK (shift_slot IN ('OPEN', 'CLOSE')),
  priority text NOT NULL DEFAULT 'NORMAL' CHECK (priority IN ('NORMAL', 'URGENT')),
  content text NOT NULL,
  is_deleted boolean NOT NULL DEFAULT false,
  verified_user_id text NOT NULL,
  verified_user_name text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_shift_logbooks_store_date ON public.shift_logbooks (store_id, log_date DESC, created_at DESC);

ALTER TABLE public.items_and_bom
  ADD COLUMN IF NOT EXISTS record_uuid uuid NOT NULL DEFAULT gen_random_uuid(),
  ADD COLUMN IF NOT EXISTS supplier_id uuid REFERENCES public.suppliers(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS supplier_name text DEFAULT '',
  ADD COLUMN IF NOT EXISTS pending_unit_cost numeric,
  ADD COLUMN IF NOT EXISTS pending_unit text,
  ADD COLUMN IF NOT EXISTS master_approval_status text NOT NULL DEFAULT 'APPROVED';

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'chk_items_master_approval_status' AND conrelid = 'public.items_and_bom'::regclass
  ) THEN
    ALTER TABLE public.items_and_bom
      ADD CONSTRAINT chk_items_master_approval_status CHECK (master_approval_status IN ('PENDING', 'APPROVED', 'REJECTED'));
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_items_supplier_id ON public.items_and_bom (supplier_id);

ALTER TABLE public.compliance_assets
  ADD COLUMN IF NOT EXISTS is_deleted boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS deleted_at timestamptz,
  ADD COLUMN IF NOT EXISTS updated_at timestamptz,
  ADD COLUMN IF NOT EXISTS verified_user_id text DEFAULT '',
  ADD COLUMN IF NOT EXISTS verified_user_name text DEFAULT '';

ALTER TABLE public.inventory_audits
  ADD COLUMN IF NOT EXISTS is_deleted boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS deleted_at timestamptz,
  ADD COLUMN IF NOT EXISTS updated_at timestamptz;

ALTER TABLE public.cash_drawer_reconciliations
  ADD COLUMN IF NOT EXISTS is_deleted boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS deleted_at timestamptz,
  ADD COLUMN IF NOT EXISTS updated_at timestamptz;

ALTER TABLE public.pos_sales_log
  ADD COLUMN IF NOT EXISTS is_deleted boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS deleted_at timestamptz,
  ADD COLUMN IF NOT EXISTS updated_at timestamptz;

ALTER TABLE public.equipment_maintenance_logs
  ADD COLUMN IF NOT EXISTS is_deleted boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS deleted_at timestamptz,
  ADD COLUMN IF NOT EXISTS updated_at timestamptz;

ALTER TABLE public.vouchers_and_stock
  ADD COLUMN IF NOT EXISTS is_deleted boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS deleted_at timestamptz,
  ADD COLUMN IF NOT EXISTS updated_at timestamptz;

ALTER TABLE public.approval_audit_logs
  DROP CONSTRAINT IF EXISTS approval_audit_logs_alert_category_check,
  ADD CONSTRAINT approval_audit_logs_alert_category_check CHECK (alert_category IN (
    'PRICE_VARIANCE', 'THREE_WAY_MATCH', 'PO_OVER_LIMIT', 'WASTE_AVT',
    'CASH_POS_FRAUD', 'TEMP_TASK_OVERDUE', 'EQUIPMENT_REPAIR', 'RBAC_CHANGE',
    'MASTER_DATA_APPROVAL', 'SELF_CORRECTION'
  )),
  DROP CONSTRAINT IF EXISTS approval_audit_logs_action_check,
  ADD CONSTRAINT approval_audit_logs_action_check CHECK (action IN (
    'APPROVED', 'MODIFIED_APPROVED', 'REJECTED', 'RESOLVED',
    'RECOUNT_REQUESTED', 'ROLE_UPDATED', 'DEACTIVATED',
    'SELF_EDITED', 'SELF_SOFT_DELETED'
  )),
  DROP CONSTRAINT IF EXISTS approval_audit_logs_actor_role_check,
  ADD CONSTRAINT approval_audit_logs_actor_role_check CHECK (actor_role IN ('CEO', 'MANAGER', 'ACCOUNTANT', 'STAFF'));

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['suppliers', 'shift_logbooks']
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
