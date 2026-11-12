-- Push notifications to the master's devices.

-- One row is one app install signed in to one session. Signing out (or the session being
-- removed any other way) removes the device, so a phone that changed hands stops getting pushes.
CREATE TABLE push_devices (
  platform text NOT NULL CHECK (platform IN ('ios', 'android')),
  token text NOT NULL,
  master_id uuid NOT NULL REFERENCES masters(id),
  session_hash text NOT NULL REFERENCES sessions(token_hash) ON DELETE CASCADE,
  -- Which APNs host the iOS token belongs to; NULL for Android.
  apns_environment text CHECK (apns_environment IN ('sandbox', 'production')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (platform, token),
  CHECK ((platform = 'ios') = (apns_environment IS NOT NULL))
);
CREATE INDEX push_devices_master ON push_devices (master_id);
-- One device per session, also under concurrent registrations (see PushService.registerDevice).
CREATE UNIQUE INDEX push_devices_session ON push_devices (session_hash);

-- The master's choice of which events push. No row means everything is on.
CREATE TABLE push_settings (
  master_id uuid PRIMARY KEY REFERENCES masters(id),
  booking_requests boolean NOT NULL DEFAULT true,
  cancellations boolean NOT NULL DEFAULT true,
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- When a notification was taken for pushing. A notification is pushed at most once; the ones
-- from before this migration count as already taken, so nothing old is pushed on deploy.
ALTER TABLE notifications ADD COLUMN push_claimed_at timestamptz;
UPDATE notifications SET push_claimed_at = created_at;
CREATE INDEX notifications_push_pending ON notifications (master_id) WHERE push_claimed_at IS NULL;
