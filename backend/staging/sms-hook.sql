-- Run ONLY in masterapp-staging, in Supabase SQL Editor as postgres.
-- No SMS is sent. Only the two fictional test accounts below are enabled.
CREATE SCHEMA IF NOT EXISTS staging_auth;
REVOKE ALL ON SCHEMA staging_auth FROM PUBLIC, anon, authenticated;

CREATE TABLE IF NOT EXISTS staging_auth.allowed_phones (
  phone text PRIMARY KEY CHECK (phone ~ '^\+[1-9][0-9]{6,14}$'),
  valid_until timestamptz NOT NULL
);
CREATE TABLE IF NOT EXISTS staging_auth.sms_inbox (
  phone text PRIMARY KEY REFERENCES staging_auth.allowed_phones(phone) ON DELETE CASCADE,
  code text NOT NULL CHECK (code ~ '^[0-9]{6}$'),
  created_at timestamptz NOT NULL,
  expires_at timestamptz NOT NULL
);
ALTER TABLE staging_auth.allowed_phones ENABLE ROW LEVEL SECURITY;
ALTER TABLE staging_auth.sms_inbox ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA staging_auth FROM PUBLIC, anon, authenticated;

INSERT INTO staging_auth.allowed_phones(phone, valid_until)
VALUES ('+77000000001', now() + interval '7 days'),
       ('+77000000002', now() + interval '7 days')
ON CONFLICT (phone) DO NOTHING;

CREATE OR REPLACE FUNCTION public.masterapp_staging_sms(event jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
DECLARE
  target_phone text := '+' || ltrim(event->'user'->>'phone', '+');
  otp text := event->'sms'->>'otp';
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM staging_auth.allowed_phones
    WHERE phone = target_phone AND valid_until > now()
  ) THEN
    RETURN '{"error":{"http_code":403,"message":"Phone is not enabled for staging."}}'::jsonb;
  END IF;
  IF otp IS NULL OR otp !~ '^[0-9]{6}$' THEN
    RETURN '{"error":{"http_code":400,"message":"Expected a six-digit OTP."}}'::jsonb;
  END IF;
  DELETE FROM staging_auth.sms_inbox WHERE expires_at <= now();
  INSERT INTO staging_auth.sms_inbox(phone, code, created_at, expires_at)
  VALUES (target_phone, otp, now(), now() + interval '5 minutes')
  ON CONFLICT (phone) DO UPDATE SET code = EXCLUDED.code,
    created_at = EXCLUDED.created_at, expires_at = EXCLUDED.expires_at;
  RETURN '{}'::jsonb;
END;
$$;

GRANT USAGE ON SCHEMA public, staging_auth TO supabase_auth_admin;
GRANT SELECT ON staging_auth.allowed_phones TO supabase_auth_admin;
GRANT SELECT, INSERT, UPDATE, DELETE ON staging_auth.sms_inbox TO supabase_auth_admin;
DROP POLICY IF EXISTS staging_auth_read_allowlist ON staging_auth.allowed_phones;
CREATE POLICY staging_auth_read_allowlist ON staging_auth.allowed_phones
  FOR SELECT TO supabase_auth_admin USING (true);
DROP POLICY IF EXISTS staging_auth_manage_inbox ON staging_auth.sms_inbox;
CREATE POLICY staging_auth_manage_inbox ON staging_auth.sms_inbox
  FOR ALL TO supabase_auth_admin USING (true) WITH CHECK (true);
REVOKE ALL ON FUNCTION public.masterapp_staging_sms(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.masterapp_staging_sms(jsonb) TO supabase_auth_admin;
