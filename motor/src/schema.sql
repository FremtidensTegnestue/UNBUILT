CREATE TABLE catalogue (
    id INTEGER PRIMARY KEY CHECK(id=1),
    revision INTEGER NOT NULL,
    image_pack INTEGER NOT NULL CHECK(image_pack IN (0,1)),
    projects TEXT NOT NULL
);
CREATE TABLE photos (
    id TEXT PRIMARY KEY NOT NULL,
    room TEXT NOT NULL,
    asset TEXT NOT NULL UNIQUE,
    part TEXT,
    content_type TEXT,
    metadata TEXT NOT NULL
);
CREATE TABLE jobs (
    id INTEGER PRIMARY KEY,
    photo TEXT NOT NULL REFERENCES photos(id),
    task TEXT NOT NULL,
    revision TEXT NOT NULL,
    state TEXT NOT NULL CHECK(state IN ('pending','running','retryable','done')),
    attempt INTEGER NOT NULL DEFAULT 0,
    error TEXT,
    UNIQUE(photo,task,revision)
);
CREATE INDEX jobs_by_state ON jobs(state,id);
CREATE INDEX photos_by_room ON photos(room);
CREATE TABLE observations (
    job INTEGER PRIMARY KEY REFERENCES jobs(id),
    result TEXT NOT NULL
);
-- Keep the original in SQLite only during the handoff to its native file.
CREATE TABLE incoming (
    photo TEXT PRIMARY KEY NOT NULL,
    registration TEXT NOT NULL,
    bytes BLOB NOT NULL
);
PRAGMA user_version=1;
