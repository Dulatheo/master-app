-- Confirmation codes for deleting a master's account. master_id has no foreign key on purpose:
-- the rows must outlive the deleted master so that the hourly request limits (per phone and per IP)
-- are not reset by deleting and re-creating the account.
CREATE TABLE account_deletion_challenges (
  id uuid PRIMARY KEY,
  master_id uuid NOT NULL,
  phone text NOT NULL,
  ip_hash text NOT NULL,
  attempts integer NOT NULL DEFAULT 0,
  consumed_at timestamptz,
  expires_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX account_deletion_challenges_phone_created ON account_deletion_challenges(phone, created_at);
CREATE INDEX account_deletion_challenges_ip_created ON account_deletion_challenges(ip_hash, created_at);
CREATE INDEX account_deletion_challenges_master ON account_deletion_challenges(master_id) WHERE consumed_at IS NULL;
