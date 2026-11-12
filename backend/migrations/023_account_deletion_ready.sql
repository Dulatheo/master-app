-- A deletion code is checked only after the provider has sent it. Until then the provider may still
-- hold the previous code for the phone (for example a sign-in code), which must not confirm this one.
-- Codes created before this migration were never sent (the stub), so they stay usable as before.
ALTER TABLE account_deletion_challenges ADD COLUMN ready boolean NOT NULL DEFAULT false;
UPDATE account_deletion_challenges SET ready=true;
