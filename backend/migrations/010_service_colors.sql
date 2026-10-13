-- Backfill catalog services and appointment snapshots without changing other data.
CREATE FUNCTION pg_temp.service_color(service_id text) RETURNS text LANGUAGE SQL IMMUTABLE AS $$
  SELECT (ARRAY['#0F766E','#2563EB','#7C3AED','#BE185D','#B45309','#15803D','#4338CA','#B91C1C'])[
    get_byte(decode(left(service_id, 2), 'hex'), 0) % 8 + 1
  ];
$$;
UPDATE masters SET profile = jsonb_set(profile, '{services}', (
  SELECT jsonb_agg(service || jsonb_build_object('color', COALESCE(service->>'color', pg_temp.service_color(service->>'id'))) ORDER BY ordinal)
  FROM jsonb_array_elements(profile->'services') WITH ORDINALITY AS items(service, ordinal)
)) WHERE jsonb_array_length(COALESCE(profile->'services', '[]'::jsonb)) > 0;
UPDATE calendar_events e SET services = (
  SELECT jsonb_agg(service || jsonb_build_object('color', COALESCE(service->>'color',
    (SELECT catalog->>'color' FROM masters m, jsonb_array_elements(m.profile->'services') catalog
     WHERE m.id=e.master_id AND lower(catalog->>'id')=lower(service->>'id') LIMIT 1),
    pg_temp.service_color(service->>'id'))) ORDER BY ordinal)
  FROM jsonb_array_elements(e.services) WITH ORDINALITY AS items(service, ordinal)
) WHERE jsonb_array_length(services) > 0;
