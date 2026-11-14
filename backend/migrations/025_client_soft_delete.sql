-- "Удалить клиента": the row leaves the master's base but stays for their past visits, so the
-- schedule history and the reports keep them. A deleted row keeps only the name and phone.
ALTER TABLE clients ADD COLUMN deleted_at timestamptz;

-- A phone is unique among the master's current clients only. When the number comes back (added by
-- the master or booked online), the new row takes over the deleted row's visits (workspace.ts).
ALTER TABLE clients DROP CONSTRAINT clients_master_id_phone_key;
CREATE UNIQUE INDEX clients_master_phone_live ON clients(master_id, phone) WHERE deleted_at IS NULL;
