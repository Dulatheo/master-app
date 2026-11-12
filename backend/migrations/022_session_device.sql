-- What the master's app runs on, per signed-in session: for support (which phone, OS and app
-- version a master uses) and for knowing which app versions are still in use. The app sends it
-- after sign-in and on every launch; a session the app never reported keeps NULLs.
ALTER TABLE sessions
  ADD COLUMN device_model text,
  ADD COLUMN os_version text,
  ADD COLUMN app_version text,
  ADD COLUMN device_reported_at timestamptz;
