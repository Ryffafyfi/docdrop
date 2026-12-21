ALTER TABLE files ADD COLUMN IF NOT EXISTS blocked boolean NOT NULL DEFAULT false;
CREATE TABLE IF NOT EXISTS staff (
    name text PRIMARY KEY,
    role text NOT NULL CHECK (role IN ('reader','editor','owner')),
    salt text NOT NULL,
    hash text NOT NULL
);
CREATE TABLE IF NOT EXISTS upload_policy (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    paused boolean NOT NULL DEFAULT false
);
INSERT INTO upload_policy DEFAULT VALUES ON CONFLICT DO NOTHING;