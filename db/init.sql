-- Схема БД DocDrop. Выполняется один раз при первом старте pg-primary
-- (docker-entrypoint-initdb.d), standby получает её через репликацию.

-- Загруженные документы.
-- Сам файл лежит в колонке content намеренно: так репликация и бэкап
-- покрывают и документы. В продакшене файлы лежали бы в S3, а здесь — только ссылка.
CREATE TABLE files (
    id          BIGSERIAL PRIMARY KEY,
    token       TEXT        NOT NULL UNIQUE,          -- секрет из ссылки /<token> (24 буквы и цифры)
    session_id  TEXT        NOT NULL,                 -- чья это загрузка (сессия аккаунта)
    filename    TEXT        NOT NULL,
    size        INTEGER     NOT NULL,
    content     BYTEA       NOT NULL,
    password_hash TEXT,
    sha256      TEXT,                                 -- считает worker
    status      TEXT        NOT NULL DEFAULT 'pending'
                CHECK (status IN ('pending', 'clean', 'rejected')),
    downloads   INTEGER     NOT NULL DEFAULT 0,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at  TIMESTAMPTZ NOT NULL
);

-- Список файлов строится по сессии — нужен индекс.
CREATE INDEX files_session_idx ON files (session_id);

-- Журнал событий, которые обработал worker (для демо и разбора инцидентов).
CREATE TABLE events (
    id          BIGSERIAL PRIMARY KEY,
    type        TEXT        NOT NULL,
    payload     JSONB       NOT NULL,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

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
