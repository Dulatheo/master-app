-- Global public configuration, not master-owned data. No policies means no update prompt.
CREATE TABLE app_update_policies (
  platform text PRIMARY KEY CHECK (platform IN ('ios', 'android')),
  policy jsonb NOT NULL CHECK (jsonb_typeof(policy) = 'object' AND policy->>'platform' = platform),
  updated_at timestamptz NOT NULL DEFAULT now()
);
