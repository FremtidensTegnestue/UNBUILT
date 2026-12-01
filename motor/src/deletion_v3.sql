-- An analyzer can finish after its original was deleted. Never give its job ID to a new claim.
ALTER TABLE observations RENAME TO observations_v2;
ALTER TABLE jobs RENAME TO jobs_v2;
DROP INDEX jobs_by_state;
CREATE TABLE jobs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    photo TEXT NOT NULL REFERENCES photos(id),
    task TEXT NOT NULL,
    revision TEXT NOT NULL,
    input TEXT NOT NULL DEFAULT 'null',
    state TEXT NOT NULL CHECK(state IN ('pending','running','retryable','done')),
    attempt INTEGER NOT NULL DEFAULT 0,
    error TEXT,
    UNIQUE(photo,task,revision,input)
);
CREATE INDEX jobs_by_state ON jobs(state,id);
INSERT INTO jobs(id,photo,task,revision,input,state,attempt,error)
    SELECT id,photo,task,revision,input,state,attempt,error FROM jobs_v2;
CREATE TABLE observations (
    job INTEGER PRIMARY KEY REFERENCES jobs(id),
    result TEXT NOT NULL
);
INSERT INTO observations SELECT job,result FROM observations_v2;
DROP TABLE observations_v2;
DROP TABLE jobs_v2;

-- Deletion is visible at commit. File cleanup can be replayed after interruption.
CREATE TABLE pending_removals (
    path TEXT PRIMARY KEY NOT NULL,
    room TEXT NOT NULL,
    photo TEXT
);
PRAGMA user_version=3;
