-- Provider performance tracking: optional per-therapist weekly targets.
-- Null targets fall back to the provider's scheduled shift hours and to the default 30-minute buffer rule.

ALTER TABLE providers
  ADD COLUMN weekly_target_hours numeric(6, 2)
    CHECK (weekly_target_hours IS NULL OR (weekly_target_hours > 0 AND weekly_target_hours <= 168)),
  ADD COLUMN weekly_target_sessions integer
    CHECK (weekly_target_sessions IS NULL OR (weekly_target_sessions > 0 AND weekly_target_sessions <= 200));

ALTER TABLE providers
  ADD COLUMN profile_summary text NOT NULL DEFAULT ''
    CHECK (char_length(profile_summary) <= 800);

ALTER TABLE providers
  ADD COLUMN profile_focus text NOT NULL DEFAULT ''
    CHECK (char_length(profile_focus) <= 200);
