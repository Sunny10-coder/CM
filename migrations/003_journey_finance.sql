-- Backward-compatible extension: inquiries, customer/patient tracker, pre-assessment journey,
-- packages, payments, invoices, renewal notices, sales reporting, permissions and editable settings.
-- Existing tables, rows and constraints stay in place.

ALTER TYPE user_role ADD VALUE IF NOT EXISTS 'accounts';

-- ---------------------------------------------------------------------------
-- Settings: notification wording/toggles, tax, payment policy, online payments
-- ---------------------------------------------------------------------------
ALTER TABLE clinic_settings
  ADD COLUMN IF NOT EXISTS no_show_consumes_session boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS renewal_remaining_threshold integer NOT NULL DEFAULT 2 CHECK (renewal_remaining_threshold BETWEEN 1 AND 20),
  ADD COLUMN IF NOT EXISTS confirmation_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS reminder_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS arrival_instruction_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS renewal_notice_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS confirmation_template_text text NOT NULL DEFAULT '{clinic}: Your appointment is at {time} on {date}.',
  ADD COLUMN IF NOT EXISTS reminder_template_text text NOT NULL DEFAULT '{clinic}: Reminder — your appointment is at {time} on {date}.',
  ADD COLUMN IF NOT EXISTS renewal_template_text text NOT NULL DEFAULT '{clinic}: {patient} has {remaining} of {total} sessions remaining. Contact us to renew the package.',
  ADD COLUMN IF NOT EXISTS arrival_line_text text NOT NULL DEFAULT 'Please arrive by {arrival}.',
  ADD COLUMN IF NOT EXISTS internal_recipient_user_ids uuid[] NOT NULL DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS notification_channels text[] NOT NULL DEFAULT '{whatsapp}',
  ADD COLUMN IF NOT EXISTS tax_enabled boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS tax_label text NOT NULL DEFAULT 'Tax',
  ADD COLUMN IF NOT EXISTS tax_rate numeric(5,2) NOT NULL DEFAULT 0 CHECK (tax_rate >= 0 AND tax_rate <= 100),
  ADD COLUMN IF NOT EXISTS invoice_prefix text NOT NULL DEFAULT 'CMC-INV',
  ADD COLUMN IF NOT EXISTS invoice_footer text NOT NULL DEFAULT 'Thank you for choosing Choice Medical Centre.',
  ADD COLUMN IF NOT EXISTS payment_methods text[] NOT NULL DEFAULT '{cash,card_terminal,bank_transfer,other}',
  ADD COLUMN IF NOT EXISTS payment_reminder_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS payment_reminder_days_before integer NOT NULL DEFAULT 3 CHECK (payment_reminder_days_before BETWEEN 0 AND 60),
  ADD COLUMN IF NOT EXISTS payment_escalation_days integer NOT NULL DEFAULT 7 CHECK (payment_escalation_days BETWEEN 0 AND 120),
  ADD COLUMN IF NOT EXISTS online_payments_enabled boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS online_payment_provider text;

-- One-off clinic opening-hour changes and temporary closures.
CREATE TABLE IF NOT EXISTS clinic_hour_overrides (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  date date NOT NULL UNIQUE,
  closed boolean NOT NULL DEFAULT false,
  open_time time,
  close_time time,
  note text NOT NULL DEFAULT '' CHECK (char_length(note) <= 200),
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (closed OR (open_time IS NOT NULL AND close_time IS NOT NULL AND close_time > open_time))
);

-- Service-level scheduling values (nullable buffer inherits clinic default).
ALTER TABLE services
  ADD COLUMN IF NOT EXISTS kind text NOT NULL DEFAULT 'standard' CHECK (kind IN ('standard', 'pre_assessment', 'main_therapy')),
  ADD COLUMN IF NOT EXISTS slot_increment_minutes integer NOT NULL DEFAULT 15 CHECK (slot_increment_minutes IN (30, 60)),
  ADD COLUMN IF NOT EXISTS buffer_minutes integer CHECK (buffer_minutes IS NULL OR buffer_minutes BETWEEN 0 AND 180),
  ADD COLUMN IF NOT EXISTS description text NOT NULL DEFAULT '';

UPDATE services SET kind = 'pre_assessment' WHERE slug = 'consultation' AND kind = 'standard';

-- ---------------------------------------------------------------------------
-- Staff permissions: explicit list when customized, otherwise role defaults.
-- ---------------------------------------------------------------------------
ALTER TABLE users
  ADD COLUMN IF NOT EXISTS permissions text[] NOT NULL DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS permissions_customized boolean NOT NULL DEFAULT false;

-- ---------------------------------------------------------------------------
-- Customers and explicit patient links (one customer can pay for several patients).
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS customers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  kind text NOT NULL DEFAULT 'person' CHECK (kind IN ('person', 'organisation')),
  name text NOT NULL CHECK (char_length(btrim(name)) BETWEEN 1 AND 140),
  phone text,
  phone_digits text,
  email text,
  notes text NOT NULL DEFAULT '' CHECK (char_length(notes) <= 500),
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS customers_name_idx ON customers (lower(name));
CREATE INDEX IF NOT EXISTS customers_phone_digits_idx ON customers (phone_digits);

CREATE TABLE IF NOT EXISTS patient_contacts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  customer_id uuid NOT NULL REFERENCES customers(id) ON DELETE CASCADE,
  relationship text NOT NULL DEFAULT '',
  is_guardian boolean NOT NULL DEFAULT false,
  is_payer boolean NOT NULL DEFAULT false,
  is_nominated_contact boolean NOT NULL DEFAULT false,
  receives_messages boolean NOT NULL DEFAULT false,
  consent_recorded boolean NOT NULL DEFAULT false,
  contact_verified boolean NOT NULL DEFAULT false,
  opted_out_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (patient_id, customer_id)
);
CREATE INDEX IF NOT EXISTS patient_contacts_customer_idx ON patient_contacts (customer_id);

-- ---------------------------------------------------------------------------
-- Package templates and assigned packages (snapshot of agreed terms).
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS package_templates (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  service_id uuid NOT NULL REFERENCES services(id) ON DELETE RESTRICT,
  sessions_count integer NOT NULL CHECK (sessions_count BETWEEN 1 AND 100),
  price_aed numeric(10,2) NOT NULL CHECK (price_aed > 0),
  active boolean NOT NULL DEFAULT true,
  validity_days integer NOT NULL DEFAULT 90 CHECK (validity_days BETWEEN 1 AND 730),
  terms text NOT NULL DEFAULT '',
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (name, service_id, sessions_count)
);

-- ---------------------------------------------------------------------------
-- Inquiries, timeline, editable loss reasons and status history.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS inquiry_loss_reasons (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  label text NOT NULL UNIQUE,
  active boolean NOT NULL DEFAULT true,
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO inquiry_loss_reasons (label, sort_order) VALUES
  ('No response', 1), ('Price', 2), ('Schedule', 3), ('Unavailable service', 4), ('Other', 5)
ON CONFLICT (label) DO NOTHING;

CREATE TABLE IF NOT EXISTS inquiries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  inquiry_date date NOT NULL DEFAULT (now() AT TIME ZONE 'Asia/Dubai')::date,
  contact_name text NOT NULL CHECK (char_length(btrim(contact_name)) BETWEEN 1 AND 140),
  contact_phone text NOT NULL,
  contact_phone_digits text NOT NULL,
  requested_service_id uuid REFERENCES services(id) ON DELETE SET NULL,
  requested_service_text text NOT NULL DEFAULT '',
  source text NOT NULL DEFAULT 'phone',
  assigned_user_id uuid REFERENCES users(id) ON DELETE SET NULL,
  next_follow_up_date date,
  notes text NOT NULL DEFAULT '' CHECK (char_length(notes) <= 1000),
  status text NOT NULL DEFAULT 'new' CHECK (status IN ('new', 'contacted', 'follow_up_due', 'converted', 'not_converted')),
  patient_id uuid REFERENCES patients(id) ON DELETE SET NULL,
  customer_id uuid REFERENCES customers(id) ON DELETE SET NULL,
  converted_by uuid REFERENCES users(id) ON DELETE SET NULL,
  converted_at timestamptz,
  loss_reason_id uuid REFERENCES inquiry_loss_reasons(id) ON DELETE SET NULL,
  outcome_remarks text NOT NULL DEFAULT '' CHECK (char_length(outcome_remarks) <= 1000),
  idempotency_key text,
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (status <> 'not_converted' OR (loss_reason_id IS NOT NULL AND char_length(btrim(outcome_remarks)) > 0))
);
CREATE UNIQUE INDEX IF NOT EXISTS inquiries_idempotency_unique ON inquiries (idempotency_key) WHERE idempotency_key IS NOT NULL;
CREATE INDEX IF NOT EXISTS inquiries_date_idx ON inquiries (inquiry_date);
CREATE INDEX IF NOT EXISTS inquiries_status_idx ON inquiries (status);
CREATE INDEX IF NOT EXISTS inquiries_patient_idx ON inquiries (patient_id);

CREATE TABLE IF NOT EXISTS inquiry_activities (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  inquiry_id uuid NOT NULL REFERENCES inquiries(id) ON DELETE CASCADE,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  channel text NOT NULL CHECK (channel IN ('call', 'whatsapp', 'sms', 'email', 'in_person', 'other')),
  direction text NOT NULL CHECK (direction IN ('inbound', 'outbound')),
  outcome text NOT NULL DEFAULT '' CHECK (char_length(outcome) <= 200),
  note text NOT NULL DEFAULT '' CHECK (char_length(note) <= 1000),
  sent boolean NOT NULL DEFAULT false,
  is_follow_up boolean NOT NULL DEFAULT false,
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS inquiry_activities_inquiry_idx ON inquiry_activities (inquiry_id, occurred_at);

CREATE TABLE IF NOT EXISTS inquiry_status_history (
  id bigserial PRIMARY KEY,
  inquiry_id uuid NOT NULL REFERENCES inquiries(id) ON DELETE CASCADE,
  status text NOT NULL,
  loss_reason_id uuid REFERENCES inquiry_loss_reasons(id) ON DELETE SET NULL,
  remarks text NOT NULL DEFAULT '',
  changed_by uuid REFERENCES users(id) ON DELETE SET NULL,
  changed_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS inquiry_status_history_inquiry_idx ON inquiry_status_history (inquiry_id, changed_at);

-- ---------------------------------------------------------------------------
-- Pre-assessment / main therapy journey: appointments links and packages.
-- ---------------------------------------------------------------------------
ALTER TABLE appointments
  ADD COLUMN IF NOT EXISTS appointment_kind text NOT NULL DEFAULT 'standard' CHECK (appointment_kind IN ('standard', 'pre_assessment', 'main_therapy')),
  ADD COLUMN IF NOT EXISTS package_id uuid,
  ADD COLUMN IF NOT EXISTS series_id uuid,
  ADD COLUMN IF NOT EXISTS pre_assessment_completed_at timestamptz,
  ADD COLUMN IF NOT EXISTS pre_assessment_completed_by uuid REFERENCES users(id) ON DELETE SET NULL;

UPDATE appointments a SET appointment_kind = 'pre_assessment'
  FROM services s WHERE s.id = a.service_id AND s.kind = 'pre_assessment' AND a.appointment_kind = 'standard';

CREATE TABLE IF NOT EXISTS therapy_packages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE RESTRICT,
  customer_id uuid NOT NULL REFERENCES customers(id) ON DELETE RESTRICT,
  service_id uuid NOT NULL REFERENCES services(id) ON DELETE RESTRICT,
  provider_id uuid NOT NULL REFERENCES providers(id) ON DELETE RESTRICT,
  pre_assessment_id uuid NOT NULL REFERENCES appointments(id) ON DELETE RESTRICT,
  template_id uuid REFERENCES package_templates(id) ON DELETE SET NULL,
  name text NOT NULL,
  sessions_total integer NOT NULL CHECK (sessions_total BETWEEN 1 AND 100),
  price_aed numeric(10,2) NOT NULL CHECK (price_aed > 0),
  terms text NOT NULL DEFAULT '',
  due_date date NOT NULL,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'completed', 'cancelled')),
  billing_override text NOT NULL DEFAULT 'none' CHECK (billing_override IN ('none', 'waived', 'disputed')),
  billing_note text NOT NULL DEFAULT '',
  is_renewal boolean NOT NULL DEFAULT false,
  previous_package_id uuid REFERENCES therapy_packages(id) ON DELETE SET NULL,
  inquiry_id uuid REFERENCES inquiries(id) ON DELETE SET NULL,
  won_at timestamptz,
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (is_renewal = false OR previous_package_id IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS therapy_packages_patient_idx ON therapy_packages (patient_id);
CREATE INDEX IF NOT EXISTS therapy_packages_customer_idx ON therapy_packages (customer_id);
CREATE INDEX IF NOT EXISTS therapy_packages_provider_idx ON therapy_packages (provider_id);

ALTER TABLE appointments
  DROP CONSTRAINT IF EXISTS appointments_package_fk;
ALTER TABLE appointments
  ADD CONSTRAINT appointments_package_fk FOREIGN KEY (package_id) REFERENCES therapy_packages(id) ON DELETE RESTRICT;

-- Payment request is created automatically with the package (not an invoice).
CREATE TABLE IF NOT EXISTS payment_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  package_id uuid NOT NULL UNIQUE REFERENCES therapy_packages(id) ON DELETE CASCADE,
  billed_customer_id uuid NOT NULL REFERENCES customers(id) ON DELETE RESTRICT,
  amount_aed numeric(10,2) NOT NULL CHECK (amount_aed > 0),
  due_date date NOT NULL,
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Verified payments and refunds. Amounts are positive; kind tells direction.
CREATE TABLE IF NOT EXISTS payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  package_id uuid NOT NULL REFERENCES therapy_packages(id) ON DELETE RESTRICT,
  kind text NOT NULL DEFAULT 'payment' CHECK (kind IN ('payment', 'refund')),
  amount_aed numeric(10,2) NOT NULL CHECK (amount_aed > 0),
  method text NOT NULL,
  paid_at timestamptz NOT NULL DEFAULT now(),
  reference text NOT NULL DEFAULT '',
  notes text NOT NULL DEFAULT '' CHECK (char_length(notes) <= 500),
  received_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  idempotency_key text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS payments_idempotency_unique ON payments (idempotency_key) WHERE idempotency_key IS NOT NULL;
CREATE INDEX IF NOT EXISTS payments_package_idx ON payments (package_id, paid_at);
CREATE INDEX IF NOT EXISTS payments_paid_at_idx ON payments (paid_at);

CREATE SEQUENCE IF NOT EXISTS invoice_number_seq START 1;

CREATE TABLE IF NOT EXISTS invoices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  package_id uuid NOT NULL UNIQUE REFERENCES therapy_packages(id) ON DELETE RESTRICT,
  invoice_number text NOT NULL UNIQUE,
  status text NOT NULL DEFAULT 'generating' CHECK (status IN ('generating', 'issued', 'generation_failed')),
  billed_customer_name text NOT NULL,
  billed_customer_phone text,
  patient_name text NOT NULL,
  parent_guardian_name text,
  clinic_name text NOT NULL,
  clinic_contact text NOT NULL,
  clinic_address text NOT NULL DEFAULT '',
  currency text NOT NULL DEFAULT 'AED',
  subtotal_aed numeric(10,2) NOT NULL,
  tax_label text NOT NULL DEFAULT 'Tax',
  tax_rate numeric(5,2) NOT NULL DEFAULT 0,
  tax_amount_aed numeric(10,2) NOT NULL DEFAULT 0,
  total_aed numeric(10,2) NOT NULL,
  lines jsonb NOT NULL DEFAULT '[]'::jsonb,
  notes text NOT NULL DEFAULT '',
  due_date date,
  issued_at timestamptz,
  failed_at timestamptz,
  last_error text,
  attempts integer NOT NULL DEFAULT 0,
  pdf_data bytea,
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Renewal notices (separate from appointment reminders). One per package.
CREATE TABLE IF NOT EXISTS renewal_notices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  package_id uuid NOT NULL UNIQUE REFERENCES therapy_packages(id) ON DELETE CASCADE,
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE CASCADE,
  remaining_sessions integer NOT NULL,
  message text NOT NULL,
  recipient_phone text NOT NULL DEFAULT '',
  recipient_type text NOT NULL DEFAULT 'patient',
  state text NOT NULL DEFAULT 'queued' CHECK (state IN ('queued', 'draft_opened', 'marked_sent', 'provider_sent', 'provider_delivered', 'failed', 'suppressed')),
  last_error text,
  opened_at timestamptz,
  opened_by uuid REFERENCES users(id) ON DELETE SET NULL,
  sent_at timestamptz,
  sent_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Payment reminders (separate from appointment and renewal reminders).
CREATE TABLE IF NOT EXISTS payment_reminder_notices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  package_id uuid NOT NULL REFERENCES therapy_packages(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('before_due', 'escalation')),
  due_date date NOT NULL,
  outstanding_aed numeric(10,2) NOT NULL,
  message text NOT NULL,
  recipient_phone text NOT NULL DEFAULT '',
  recipient_type text NOT NULL DEFAULT 'patient',
  state text NOT NULL DEFAULT 'queued' CHECK (state IN ('queued', 'draft_opened', 'marked_sent', 'suppressed', 'failed')),
  last_error text,
  opened_at timestamptz,
  opened_by uuid REFERENCES users(id) ON DELETE SET NULL,
  sent_at timestamptz,
  sent_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (package_id, kind, due_date)
);

-- Optional online payment provider reconciliation (disabled by default).
CREATE TABLE IF NOT EXISTS payment_webhook_events (
  id bigserial PRIMARY KEY,
  provider text NOT NULL,
  event_id text NOT NULL,
  event_type text NOT NULL,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  outcome text NOT NULL DEFAULT 'received',
  error text,
  processed_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (provider, event_id)
);

CREATE TABLE IF NOT EXISTS payment_exceptions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  provider text NOT NULL,
  event_id text,
  reason text NOT NULL,
  amount_aed numeric(10,2),
  currency text,
  reference text,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  resolved boolean NOT NULL DEFAULT false,
  resolved_by uuid REFERENCES users(id) ON DELETE SET NULL,
  resolved_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
