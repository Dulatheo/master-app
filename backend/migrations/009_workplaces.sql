ALTER TABLE calendar_events ADD COLUMN workplace jsonb;
CREATE TABLE workplace_changes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  master_id uuid NOT NULL REFERENCES masters(id),
  changed_at timestamptz NOT NULL DEFAULT now(),
  before_profile jsonb NOT NULL,
  after_profile jsonb NOT NULL
);
CREATE INDEX workplace_changes_recent ON workplace_changes(master_id, changed_at);
-- Existing masters keep their address and hours as their first workplace.
DO $$
DECLARE m record; place jsonb; intervals jsonb; place_id text;
BEGIN
  FOR m IN SELECT id,profile FROM masters WHERE profile_complete AND coalesce(profile->>'address','')<>'' AND coalesce(profile->>'city','')<>'' LOOP
    place_id := gen_random_uuid()::text;
    place := jsonb_build_object('id',place_id,'name','',
      'city',m.profile->>'city','region',coalesce(m.profile->>'region',''),
      'address',m.profile->>'address','apartment',coalesce(m.profile->>'apartment',''),
      'floor',coalesce(m.profile->>'floor',''),'entrance',coalesce(m.profile->>'entrance',''),
      'additionalInfo',coalesce(m.profile->>'additionalInfo',''));
    SELECT coalesce(jsonb_agg(jsonb_build_object('id',gen_random_uuid()::text,'weekday',d.value::int,
      'date',null,'start',span.start_minute,'end',span.end_minute,'workplaceId',place_id)), '[]'::jsonb)
      INTO intervals FROM jsonb_array_elements_text(m.profile->'hours'->'weekdays') d
      LEFT JOIN LATERAL (SELECT value AS custom FROM jsonb_array_elements(coalesce(m.profile->'hours'->'days','[]')) WHERE (value->>'weekday')::int=d.value::int LIMIT 1) hours ON true
      CROSS JOIN LATERAL (SELECT coalesce(custom->>'start',m.profile->'hours'->>'start')::int AS opening,
        coalesce(custom->>'end',m.profile->'hours'->>'end')::int AS closing,
        (m.profile->'hours'->>'breakStart')::int AS pause_start,
        (m.profile->'hours'->>'breakEnd')::int AS pause_end) bounds
      CROSS JOIN LATERAL (
        SELECT opening AS start_minute, least(closing,pause_start) AS end_minute WHERE pause_end>pause_start
        UNION ALL SELECT greatest(opening,pause_end), closing WHERE pause_end>pause_start
        UNION ALL SELECT opening,closing WHERE pause_end<=pause_start OR pause_end IS NULL
      ) span WHERE span.end_minute>span.start_minute;
    UPDATE masters SET profile=profile || jsonb_build_object('workplaces',jsonb_build_array(place),'defaultWorkplaceId',place_id,'workIntervals',intervals) WHERE id=m.id;
    UPDATE calendar_events SET workplace=place WHERE master_id=m.id AND kind='booking';
  END LOOP;
END $$;
