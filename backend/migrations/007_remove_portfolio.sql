-- Portfolio photos (work, diplomas, workplace) are no longer collected or shown.
-- Only the avatar remains.
DELETE FROM profile_photos p USING masters m
WHERE p.master_id = m.id
  AND p.id::text IS DISTINCT FROM lower(m.profile->'photos'->'avatar'->>'id');
UPDATE masters SET profile = jsonb_set(profile, '{photos,portfolio}', '[]'::jsonb)
WHERE jsonb_typeof(profile->'photos') = 'object';
