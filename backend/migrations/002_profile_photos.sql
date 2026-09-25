-- Small, bounded profile images stay transactional with the local profile.
-- A future object store can replace the bytes without changing photo IDs.
CREATE TABLE profile_photos (
  master_id uuid NOT NULL REFERENCES masters(id),
  id uuid NOT NULL,
  source_hash text NOT NULL,
  image bytea NOT NULL CHECK(octet_length(image) BETWEEN 1 AND 1048576),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(master_id, id)
);
