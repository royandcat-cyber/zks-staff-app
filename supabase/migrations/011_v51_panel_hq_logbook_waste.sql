-- ZKS-AIO OS v5.1 Migration (Public Repo Safe Mirror)
-- HQ Announcements & Read-Ack, Urgent Logbook Resolution, Waste Reason Codes, Shift 16:30-01:30

CREATE TABLE IF NOT EXISTS public.hq_announcements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id text NOT NULL REFERENCES public.stores(store_id),
  title text NOT NULL,
  content text NOT NULL,
  priority text NOT NULL DEFAULT 'NORMAL' CHECK (priority IN ('NORMAL','URGENT')),
  acked_users jsonb NOT NULL DEFAULT '[]'::jsonb,
  created_by text NOT NULL DEFAULT '',
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.hq_announcements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hq_announcements FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS deny_client_all ON public.hq_announcements;
CREATE POLICY deny_client_all ON public.hq_announcements
  AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false);
REVOKE ALL ON public.hq_announcements FROM anon, authenticated;

ALTER TABLE public.shift_logbooks
  ADD COLUMN IF NOT EXISTS resolution_status text NOT NULL DEFAULT 'OPEN'
    CHECK (resolution_status IN ('OPEN','CLAIMED','RESOLVED')),
  ADD COLUMN IF NOT EXISTS assigned_to text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS resolved_by text,
  ADD COLUMN IF NOT EXISTS resolved_at timestamptz;

ALTER TABLE public.shift_schedules
  ADD COLUMN IF NOT EXISTS shift_time_label text NOT NULL DEFAULT '16:30-01:30';

ALTER TABLE public.inventory_audits
  ADD COLUMN IF NOT EXISTS waste_reason text NOT NULL DEFAULT 'NONE'
    CHECK (waste_reason IN ('NONE','EXPIRED','BURNT_MISTAKE','DEFECTIVE_RAW','CLOSING_LEFTOVER'));
