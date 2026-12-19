-- Choice Medical Centre staff portal: initial schema.
-- All timestamps are stored as UTC instants (timestamptz). The application renders them in Asia/Dubai.

CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE TYPE user_role AS ENUM ('owner', 'reception', 'therapist');
CREATE TYPE appointment_status AS ENUM ('booked', 'confirmed', 'completed', 'cancelled', 'no_show');
CREATE TYPE time_off_kind AS ENUM ('break', 'leave', 'holiday', 'block');
CREATE TYPE message_type AS ENUM ('confirmation', 'reminder');
CREATE TYPE message_state AS ENUM (
  'queued', 'draft_opened', 'marked_sent', 'provider_sent', 'provider_delivered', 'failed', 'suppressed'
);

CREATE TABLE clinic_settings (
  id integer PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  clinic_name text NOT NULL DEFAULT 'Choice Medical Centre',
  contact_number text NOT NULL DEFAULT '+971 6 000 0000',
  timezone text NOT NULL DEFAULT 'Asia/Dubai',
  day_start time NOT NULL DEFAULT '08:00',
  day_end time NOT NULL DEFAULT '19:00',
  working_days smallint[] NOT NULL DEFAULT '{1,2,3,4,5,6}',
  off_dates date[] NOT NULL DEFAULT '{}',
  buffer_minutes integer NOT NULL DEFAULT 30 CHECK (buffer_minutes BETWEEN 0 AND 180),
  arrival_lead_minutes integer NOT NULL DEFAULT 10 CHECK (arrival_lead_minutes BETWEEN 0 AND 60),
  reminder_lead_hours integer NOT NULL DEFAULT 24 CHECK (reminder_lead_hours BETWEEN 1 AND 336),
  slot_minutes integer NOT NULL DEFAULT 30 CHECK (slot_minutes IN (15, 30, 60)),
  theme_primary text NOT NULL DEFAULT '#6B2A5B' CHECK (theme_primary ~ '^#[0-9A-Fa-f]{6}$'),
  whatsapp_mode text NOT NULL DEFAULT 'manual' CHECK (whatsapp_mode IN ('manual', 'business_api')),
  whatsapp_phone_number_id text,
  whatsapp_confirmation_template text,
  whatsapp_reminder_template text,
  logo_data bytea,
  logo_mime text,
  favicon_data bytea,
  favicon_mime text,
  branding_updated_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid,
  CHECK (day_end > day_start)
);

INSERT INTO clinic_settings (id) VALUES (1) ON CONFLICT (id) DO NOTHING;

CREATE TABLE providers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code text NOT NULL,
  name text NOT NULL,
  initials text NOT NULL,
  title text NOT NULL DEFAULT '',
  active boolean NOT NULL DEFAULT true,
  photo_data bytea,
  photo_mime text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX providers_code_unique ON providers (lower(code));
CREATE INDEX providers_active_idx ON providers (active);

CREATE TABLE services (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  slug text NOT NULL UNIQUE,
  name text NOT NULL,
  duration_minutes integer NOT NULL CHECK (duration_minutes BETWEEN 15 AND 240 AND duration_minutes % 15 = 0),
  active boolean NOT NULL DEFAULT true,
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email text NOT NULL,
  name text NOT NULL,
  role user_role NOT NULL,
  password_hash text NOT NULL,
  provider_id uuid REFERENCES providers(id) ON DELETE SET NULL,
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  last_login_at timestamptz,
  CHECK (role = 'therapist' OR provider_id IS NULL),
  CHECK (role <> 'therapist' OR provider_id IS NOT NULL)
);
CREATE UNIQUE INDEX users_email_unique ON users (lower(email));
CREATE UNIQUE INDEX users_provider_unique ON users (provider_id) WHERE provider_id IS NOT NULL;

CREATE TABLE sessions (
  token_hash text PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  expires_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX sessions_user_idx ON sessions (user_id);
CREATE INDEX sessions_expires_idx ON sessions (expires_at);

CREATE TABLE provider_services (
  provider_id uuid NOT NULL REFERENCES providers(id) ON DELETE CASCADE,
  service_id uuid NOT NULL REFERENCES services(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (provider_id, service_id)
);
CREATE INDEX provider_services_service_idx ON provider_services (service_id);

CREATE TABLE provider_shifts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  provider_id uuid NOT NULL REFERENCES providers(id) ON DELETE CASCADE,
  weekday smallint NOT NULL CHECK (weekday BETWEEN 1 AND 7), -- ISO weekday: 1 Monday ... 7 Sunday
  start_time time NOT NULL,
  end_time time NOT NULL,
  break_start time,
  break_end time,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (end_time > start_time),
  CHECK (
    (break_start IS NULL AND break_end IS NULL)
    OR (break_start IS NOT NULL AND break_end IS NOT NULL AND break_end > break_start
        AND break_start >= start_time AND break_end <= end_time)
  ),
  UNIQUE (provider_id, weekday, start_time)
);
CREATE INDEX provider_shifts_provider_idx ON provider_shifts (provider_id, weekday);

CREATE TABLE provider_time_off (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  provider_id uuid NOT NULL REFERENCES providers(id) ON DELETE CASCADE,
  kind time_off_kind NOT NULL,
  start_at timestamptz NOT NULL,
  end_at timestamptz NOT NULL,
  note text NOT NULL DEFAULT '' CHECK (char_length(note) <= 200),
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (end_at > start_at)
);
CREATE INDEX provider_time_off_range_idx ON provider_time_off (provider_id, start_at, end_at);

CREATE TABLE patients (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  full_name text NOT NULL CHECK (char_length(btrim(full_name)) BETWEEN 1 AND 120),
  phone text NOT NULL,
  phone_digits text NOT NULL,
  guardian_name text,
  guardian_phone text,
  guardian_phone_digits text,
  contact_for_messages text NOT NULL DEFAULT 'patient' CHECK (contact_for_messages IN ('patient', 'guardian')),
  messaging_consent boolean NOT NULL DEFAULT false,
  consent_recorded_at timestamptz,
  consent_recorded_by uuid REFERENCES users(id) ON DELETE SET NULL,
  contact_verified boolean NOT NULL DEFAULT false,
  opted_out_at timestamptz,
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (contact_for_messages <> 'guardian' OR guardian_phone_digits IS NOT NULL)
);
CREATE UNIQUE INDEX patients_name_phone_unique ON patients (lower(btrim(full_name)), phone_digits);
CREATE INDEX patients_phone_digits_idx ON patients (phone_digits);
CREATE INDEX patients_name_idx ON patients (lower(full_name));

CREATE TABLE appointments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  provider_id uuid NOT NULL REFERENCES providers(id) ON DELETE RESTRICT,
  service_id uuid NOT NULL REFERENCES services(id) ON DELETE RESTRICT,
  patient_id uuid NOT NULL REFERENCES patients(id) ON DELETE RESTRICT,
  starts_at timestamptz NOT NULL,
  ends_at timestamptz NOT NULL,
  status appointment_status NOT NULL DEFAULT 'booked',
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),
  consultation_mode text CHECK (consultation_mode IS NULL OR consultation_mode IN ('in_person', 'video', 'phone')),
  note text NOT NULL DEFAULT '' CHECK (char_length(note) <= 500),
  needs_attention boolean NOT NULL DEFAULT false,
  attention_reason text,
  created_by uuid REFERENCES users(id) ON DELETE SET NULL,
  updated_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  confirmed_at timestamptz,
  confirmed_by uuid REFERENCES users(id) ON DELETE SET NULL,
  cancelled_at timestamptz,
  cancelled_by uuid REFERENCES users(id) ON DELETE SET NULL,
  cancellation_reason text,
  completed_at timestamptz,
  completed_by uuid REFERENCES users(id) ON DELETE SET NULL,
  CHECK (ends_at > starts_at),
  -- Final authority against double booking. Buffers are enforced by provider row locks in the
  -- booking transaction; cancelled visits leave this constraint and release both slot and buffer.
  CONSTRAINT appointments_provider_no_overlap
    EXCLUDE USING gist (
      provider_id WITH =,
      tstzrange(starts_at, ends_at, '[)') WITH &&
    ) WHERE (status IN ('booked', 'confirmed', 'completed', 'no_show'))
);
CREATE INDEX appointments_provider_time_idx ON appointments (provider_id, starts_at, ends_at);
CREATE INDEX appointments_patient_idx ON appointments (patient_id, starts_at);
CREATE INDEX appointments_status_idx ON appointments (status);

CREATE TABLE notification_outbox (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  appointment_id uuid NOT NULL REFERENCES appointments(id) ON DELETE CASCADE,
  appointment_version integer NOT NULL,
  message_type message_type NOT NULL,
  recipient_phone text NOT NULL,
  recipient_type text NOT NULL CHECK (recipient_type IN ('patient', 'guardian')),
  scheduled_at timestamptz NOT NULL,
  state message_state NOT NULL DEFAULT 'queued',
  idempotency_key text NOT NULL,
  attempts integer NOT NULL DEFAULT 0,
  last_error text,
  provider_message_id text,
  opened_at timestamptz,
  opened_by uuid REFERENCES users(id) ON DELETE SET NULL,
  sent_at timestamptz,
  sent_by uuid REFERENCES users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT notification_outbox_idempotency_unique UNIQUE (idempotency_key),
  CONSTRAINT notification_outbox_version_type_unique UNIQUE (appointment_id, appointment_version, message_type)
);
CREATE INDEX notification_outbox_due_idx ON notification_outbox (state, scheduled_at);
CREATE INDEX notification_outbox_appointment_idx ON notification_outbox (appointment_id);

CREATE TABLE audit_events (
  id bigserial PRIMARY KEY,
  actor_user_id uuid REFERENCES users(id) ON DELETE SET NULL,
  actor_role text,
  action text NOT NULL,
  entity_type text NOT NULL,
  entity_id text,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX audit_events_created_idx ON audit_events (created_at DESC);
CREATE INDEX audit_events_entity_idx ON audit_events (entity_type, entity_id);
