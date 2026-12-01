-- Preserve job IDs referenced by observations and existing catalogue entries.
ALTER TABLE observations RENAME TO observations_v1;
ALTER TABLE jobs RENAME TO jobs_v1;
DROP INDEX jobs_by_state;
CREATE TABLE jobs (
    id INTEGER PRIMARY KEY,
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
INSERT INTO jobs(id,photo,task,revision,state,attempt,error)
    SELECT id,photo,task,revision,state,attempt,error FROM jobs_v1;
CREATE TABLE observations (
    job INTEGER PRIMARY KEY REFERENCES jobs(id),
    result TEXT NOT NULL
);
INSERT INTO observations SELECT job,result FROM observations_v1;
DROP TABLE observations_v1;
DROP TABLE jobs_v1;
PRAGMA user_version=2;
