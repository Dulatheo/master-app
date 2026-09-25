-- GoTrue owns its own database/schema. Never write its tables from MasterApp.
-- Existing profile/client/booking identifiers are preserved on verified phone login.
ALTER TABLE masters ADD COLUMN auth_user_id uuid UNIQUE;
ALTER TABLE customers ADD COLUMN auth_user_id uuid UNIQUE;
ALTER TABLE sessions ADD COLUMN provider_session text;
ALTER TABLE customer_sessions ADD COLUMN provider_session text;
ALTER TABLE auth_challenges ALTER COLUMN code_hash DROP NOT NULL;
ALTER TABLE auth_challenges ADD COLUMN provider text NOT NULL DEFAULT 'legacy';
ALTER TABLE auth_challenges ADD COLUMN ready boolean NOT NULL DEFAULT false;
-- Old sessions and challenges remain for audit, but guards reject them. Users sign in again.
