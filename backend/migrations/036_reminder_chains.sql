-- One WhatsApp reminder per chain of back-to-back visits (backend/src/client-reminders.ts).

-- The first visit of a chain gets the reminder (the row as before) and is the reminder's group: the
-- buttons of its message act on every visit of the group. The other visits of the chain get a
-- 'covered' row: no message was sent for it, it points to the group's first row, and it does not
-- count against the reminder limits. A visit moved inside its chain gets a new 'covered' row for
-- the new start under the same group, so the old message still reaches it.
ALTER TABLE client_reminders DROP CONSTRAINT client_reminders_status_check;
ALTER TABLE client_reminders ADD CONSTRAINT client_reminders_status_check
  CHECK (status IN ('sending', 'sent', 'failed', 'skipped', 'covered'));

-- The group's first row. It may be a row of the same visit: the first visit moved behind the
-- others is covered at its new start by the reminder it got at the old one.
ALTER TABLE client_reminders
  ADD COLUMN head_event_id uuid,
  ADD COLUMN head_starts_at timestamptz,
  ADD CONSTRAINT client_reminders_covered_head
    CHECK ((status = 'covered') = (head_event_id IS NOT NULL AND head_starts_at IS NOT NULL) AND (head_event_id IS NULL) = (head_starts_at IS NULL)),
  ADD CONSTRAINT client_reminders_head FOREIGN KEY (master_id, head_event_id, head_starts_at)
    REFERENCES client_reminders (master_id, event_id, starts_at) ON DELETE CASCADE;

-- The buttons' lookup of a group's rows.
CREATE INDEX client_reminders_head ON client_reminders (master_id, head_event_id, head_starts_at)
  WHERE head_event_id IS NOT NULL;
