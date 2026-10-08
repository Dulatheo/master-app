-- Run as postgres in the staging project's SQL Editor after requesting a code.
-- Only shows unexpired codes for currently enabled test accounts.
SELECT i.phone, i.code, i.created_at, i.expires_at
FROM staging_auth.sms_inbox i
JOIN staging_auth.allowed_phones a USING (phone)
WHERE i.expires_at > now() AND a.valid_until > now()
ORDER BY i.created_at DESC;
