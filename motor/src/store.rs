use rusqlite::{params, Connection, OptionalExtension, Row, TransactionBehavior};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{error::Error, time::Duration};

pub type Result<T> = std::result::Result<T, Box<dyn Error>>;

#[derive(Debug, Deserialize, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Photo {
    pub photo_id: String,
    pub room_id: String,
    pub asset_path: String,
    pub part_id: Option<String>,
    pub content_type: Option<String>,
    #[serde(default)]
    pub metadata: Value,
}

// Earlier app versions staged a single predecessor. Both forms are valid JSON inputs to
// SQLite's json_each, including when recovering a capture interrupted during an upgrade.
#[derive(Debug, Deserialize, Serialize, PartialEq)]
#[serde(untagged)]
pub enum PriorRevisions {
    One(String),
    Multiple(Vec<String>),
}

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "camelCase", rename_all_fields = "camelCase")]
pub enum Command {
    LoadCatalogue,
    BeginExport {
        project_id: String,
        room_id: Option<String>,
        #[serde(default)]
        registered_by: String,
        staging: std::path::PathBuf,
    },
    FinishExport {
        staging: std::path::PathBuf,
        destination: std::path::PathBuf,
        reports: crate::export::Reports,
        fixtures: Vec<crate::export::Fixture>,
    },
    ResolveIdentity {
        sources: Vec<crate::identity::Source>,
        decisions: Vec<crate::identity::Decision>,
        suggestions: Vec<crate::identity::Pair>,
        #[serde(default)]
        previous_groups: Vec<Vec<String>>,
    },
    SaveCatalogue {
        expected_revision: i64,
        image_pack_ready: bool,
        projects: Vec<Value>,
        deleting: Option<crate::deletion::Deletion>,
    },
    Enqueue {
        photo: Photo,
        task: String,
        revision: String,
        #[serde(default)]
        input: Value,
    },
    Claim {
        task: String,
        revision: Option<String>,
        supersedes: Option<PriorRevisions>,
    },
    Fail {
        id: i64,
        attempt: i64,
        error: String,
    },
    Retry {
        id: i64,
    },
    Complete {
        id: i64,
        attempt: i64,
        result: Value,
    },
    Jobs {
        room_id: String,
    },
    CaptureExists {
        photo_id: String,
    },
    PendingCaptures,
    RetryCaptures,
    Observations {
        room_id: String,
    },
}

pub fn open(path: &str) -> Result<Connection> {
    let fresh = if path == ":memory:" {
        true
    } else {
        match std::fs::metadata(path) {
            Ok(_) => false,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => true,
            Err(e) => return Err(e.into()),
        }
    };
    let mut db = Connection::open(path)?;
    db.busy_timeout(Duration::from_secs(1))?;
    // One app owns a catalogue. A second handle must not recover a live worker's claim.
    db.execute_batch("PRAGMA foreign_keys=ON; PRAGMA locking_mode=EXCLUSIVE;")?;
    let tx = db.transaction_with_behavior(TransactionBehavior::Immediate)?;
    let version: i64 = tx.query_row("PRAGMA user_version", [], |r| r.get(0))?;
    match version {
        0 if fresh => {
            let count: i64 = tx.query_row(
                "SELECT count(*) FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'",
                [],
                |r| r.get(0),
            )?;
            if count != 0 {
                return Err("Unrecognized database".into());
            }
            tx.execute_batch(include_str!("schema.sql"))?;
        }
        1..=4 => (),
        _ => return Err(format!("Unsupported database version {version}").into()),
    }
    if version < 2 {
        tx.execute_batch(include_str!("jobs_v2.sql"))?;
    }
    if version < 3 {
        tx.execute_batch(include_str!("deletion_v3.sql"))?;
    }
    if version < 4 {
        // The requested revision remains part of the idempotency key.
        tx.execute_batch(
            "ALTER TABLE jobs ADD COLUMN executed_revision TEXT; PRAGMA user_version=4;",
        )?;
    }
    tx.execute(
        "UPDATE jobs SET state='pending', error=NULL WHERE state='running'",
        [],
    )?;
    tx.commit()?;
    crate::deletion::retry_files(&db)?;
    crate::capture::recover(&mut db)?;
    Ok(db)
}

const JOB_SELECT: &str =
    "SELECT j.id,p.id,p.room,p.asset,p.part,p.metadata,p.content_type,j.task,COALESCE(j.executed_revision,j.revision),j.state,j.attempt,j.error,j.input,j.revision
    FROM jobs j JOIN photos p ON p.id=j.photo";

pub(super) fn photo_row(r: &Row, start: usize) -> rusqlite::Result<Photo> {
    let meta: String = r.get(start + 4)?;
    let metadata = serde_json::from_str(&meta).map_err(|e| {
        rusqlite::Error::FromSqlConversionFailure(
            start + 4,
            rusqlite::types::Type::Text,
            Box::new(e),
        )
    })?;
    Ok(Photo {
        photo_id: r.get(start)?,
        room_id: r.get(start + 1)?,
        asset_path: r.get(start + 2)?,
        part_id: r.get(start + 3)?,
        metadata,
        content_type: r.get(start + 5)?,
    })
}

fn job_row(r: &Row) -> rusqlite::Result<Value> {
    let input: String = r.get(12)?;
    let input: Value = serde_json::from_str(&input).map_err(|e| {
        rusqlite::Error::FromSqlConversionFailure(12, rusqlite::types::Type::Text, Box::new(e))
    })?;
    Ok(json!({
        "id": r.get::<_,i64>(0)?,
        "photo": photo_row(r, 1)?,
        "task": r.get::<_,String>(7)?,
        "revision": r.get::<_,String>(8)?,
        "requestedRevision": r.get::<_,String>(13)?,
        "state": r.get::<_,String>(9)?,
        "attempt": r.get::<_,i64>(10)?,
        "error": r.get::<_,Option<String>>(11)?,
        "input": input
    }))
}

fn job(db: &Connection, id: i64) -> Result<Value> {
    Ok(db.query_row(&format!("{JOB_SELECT} WHERE j.id=?1"), [id], job_row)?)
}

fn observation(db: &Connection, id: i64) -> Result<Value> {
    let result: String =
        db.query_row("SELECT result FROM observations WHERE job=?1", [id], |r| {
            r.get(0)
        })?;
    Ok(json!({ "job":job(db, id)?, "result":serde_json::from_str::<Value>(&result)? }))
}

pub(super) fn safe_component(s: &str) -> bool {
    !s.is_empty()
        && s != "."
        && s != ".."
        && !s.contains(['/', '\\', ':'])
        && !s.chars().any(char::is_control)
}

pub fn validate_photo(photo: &Photo) -> Result<()> {
    if photo.photo_id.trim().is_empty()
        || photo.room_id.trim().is_empty()
        || !photo.asset_path.starts_with("originals/")
        || photo
            .asset_path
            .split('/')
            .any(|p| p.is_empty() || p == "." || p == "..")
    {
        return Err("Invalid photo reference".into());
    }
    Ok(())
}

pub fn verify_registration(db: &Connection, photo: &Photo) -> Result<bool> {
    let mut registered = false;
    let mut query = db.prepare(
        "SELECT id,room,asset,part,metadata,content_type FROM photos WHERE id=?1 OR asset=?2",
    )?;
    for row in query.query_map(params![photo.photo_id, photo.asset_path], |r| {
        photo_row(r, 0)
    })? {
        if row? != *photo {
            return Err("Photo ID or file belongs to a different capture".into());
        }
        registered = true;
    }
    Ok(registered)
}

pub(super) fn register(db: &Connection, photo: &Photo) -> Result<()> {
    validate_photo(photo)?;
    crate::deletion::ensure_available(db, photo)?;
    verify_registration(db, photo)?;
    db.execute("INSERT INTO photos(id,room,asset,part,metadata,content_type) VALUES(?1,?2,?3,?4,?5,?6) ON CONFLICT(id) DO NOTHING",
        params![photo.photo_id, photo.room_id, photo.asset_path, photo.part_id, photo.metadata.to_string(), photo.content_type])?;
    Ok(())
}

pub fn enqueue(
    db: &Connection,
    photo: &Photo,
    task: &str,
    revision: &str,
    input: &Value,
) -> Result<Value> {
    if task.trim().is_empty() || revision.trim().is_empty() {
        return Err("Missing task or revision".into());
    }
    register(db, photo)?;
    db.execute("INSERT INTO jobs(photo,task,revision,input,state) VALUES(?1,?2,?3,?4,'pending') ON CONFLICT(photo,task,revision,input) DO NOTHING",
        params![photo.photo_id, task, revision, input.to_string()])?;
    let id = db.query_row(
        "SELECT id FROM jobs WHERE photo=?1 AND task=?2 AND revision=?3 AND input=?4",
        params![photo.photo_id, task, revision, input.to_string()],
        |r| r.get(0),
    )?;
    job(db, id)
}

pub(super) fn check_revision(db: &Connection, expected: i64) -> Result<()> {
    let revision: i64 = db
        .query_row("SELECT revision FROM catalogue WHERE id=1", [], |r| {
            r.get(0)
        })
        .optional()?
        .unwrap_or(0);
    if revision != expected {
        return Err("Catalogue changed since loading".into());
    }
    Ok(())
}

pub fn run(db: &mut Connection, command: Command) -> Result<Value> {
    use Command::*;
    let deleting_files = matches!(
        command,
        SaveCatalogue {
            deleting: Some(_),
            ..
        }
    );
    if matches!(command, SaveCatalogue { .. } | Enqueue { .. }) {
        crate::deletion::retry_files(db)?;
    }
    if matches!(command, RetryCaptures) {
        // Recovery commits each successfully published capture in its own transaction.
        crate::capture::recover(db)?;
    }
    let tx = db.transaction()?;
    let output = match command {
        ResolveIdentity {
            sources,
            decisions,
            suggestions,
            previous_groups,
        } => serde_json::to_value(crate::identity::resolve(
            &sources,
            &decisions,
            &suggestions,
            &previous_groups,
        ))?,
        LoadCatalogue => {
            let row = tx
                .query_row(
                    "SELECT revision,projects,image_pack FROM catalogue WHERE id=1",
                    [],
                    |r| {
                        Ok((
                            r.get::<_, i64>(0)?,
                            r.get::<_, String>(1)?,
                            r.get::<_, bool>(2)?,
                        ))
                    },
                )
                .optional()?;
            match row {
                Some((revision, projects, image_pack_ready)) => {
                    json!({"revision":revision,"imagePackReady":image_pack_ready,"projects":serde_json::from_str::<Vec<Value>>(&projects)?})
                }
                None => Value::Null,
            }
        }
        SaveCatalogue {
            expected_revision,
            image_pack_ready,
            projects,
            deleting,
        } => {
            check_revision(&tx, expected_revision)?;
            if let Some(deleting) = deleting {
                deleting.apply(&tx, &projects)?;
            }
            crate::deletion::check_rooms(&tx, &projects)?;
            tx.execute(
                "INSERT INTO catalogue(id,revision,projects,image_pack) VALUES(1,?1,?2,?3)
                 ON CONFLICT(id) DO UPDATE SET revision=excluded.revision,
                     projects=excluded.projects,image_pack=excluded.image_pack",
                params![
                    expected_revision + 1,
                    serde_json::to_string(&projects)?,
                    image_pack_ready
                ],
            )?;
            json!(expected_revision + 1)
        }
        Enqueue {
            photo,
            task,
            revision,
            input,
        } => {
            let awaiting_publication: bool = tx.query_row(
                "SELECT EXISTS(SELECT 1 FROM incoming
                 WHERE photo=?1 OR json_extract(registration,'$.photo.assetPath')=?2)",
                params![photo.photo_id, photo.asset_path],
                |row| row.get(0),
            )?;
            if awaiting_publication {
                return Err("Capture is awaiting publication".into());
            }
            enqueue(&tx, &photo, &task, &revision, &input)?
        }
        Claim {
            task,
            revision,
            supersedes,
        } => {
            let id: Option<i64> = tx
                .query_row(
                    "SELECT id FROM jobs WHERE state='pending' AND task=?1 ORDER BY id LIMIT 1",
                    [task],
                    |r| r.get(0),
                )
                .optional()?;
            if let Some(id) = id {
                tx.execute(
                    "UPDATE jobs SET state='running',attempt=attempt+1,executed_revision=
                     CASE WHEN COALESCE(executed_revision,revision) IN (SELECT value FROM json_each(?2))
                               AND ?3 IS NOT NULL THEN ?3
                          ELSE executed_revision END WHERE id=?1",
                    params![id, serde_json::to_string(&supersedes)?, revision],
                )?;
                job(&tx, id)?
            } else {
                Value::Null
            }
        }
        Fail { id, attempt, error } => {
            let updated = tx.execute(
                "UPDATE jobs SET state='retryable',error=?3 WHERE id=?1 AND attempt=?2 AND state='running'",
                params![id, attempt, error],
            )?;
            if updated != 1 {
                return Err("Job claim is no longer active".into());
            }
            job(&tx, id)?
        }
        Retry { id } => {
            if tx.execute(
                "UPDATE jobs SET state='pending',error=NULL WHERE id=?1 AND state='retryable'",
                [id],
            )? != 1
            {
                return Err("Job is not waiting for retry".into());
            }
            job(&tx, id)?
        }
        Complete {
            id,
            attempt,
            result,
        } => {
            let state: String =
                tx.query_row("SELECT state FROM jobs WHERE id=?1", [id], |r| r.get(0))?;
            if state != "done" {
                let updated = tx.execute(
                    "UPDATE jobs SET state='done',error=NULL WHERE id=?1 AND attempt=?2 AND state='running'",
                    params![id, attempt],
                )?;
                if updated != 1 {
                    return Err("Job claim is no longer active".into());
                }
                tx.execute(
                    "INSERT INTO observations(job,result) VALUES(?1,?2)",
                    params![id, result.to_string()],
                )?;
            }
            observation(&tx, id)?
        }
        Jobs { room_id } => Value::Array(room_jobs(&tx, &room_id)?),
        PendingCaptures | RetryCaptures => serde_json::to_value(crate::capture::pending(&tx)?)?,
        CaptureExists { photo_id } => Value::Bool(tx.query_row(
            "SELECT EXISTS(SELECT 1 FROM photos WHERE id=?1 UNION ALL SELECT 1 FROM incoming WHERE photo=?1)",
            [photo_id],
            |r| r.get(0),
        )?),
        Observations { room_id } => Value::Array(room_observations(&tx, &room_id)?),
        BeginExport {
            project_id,
            room_id,
            registered_by,
            staging,
        } => crate::export::begin(
            &tx,
            &project_id,
            room_id.as_deref(),
            &registered_by,
            &staging,
        )?,
        FinishExport {
            staging,
            destination,
            reports,
            fixtures,
        } => {
            crate::export::finish(&staging, &destination, reports, fixtures)?;
            Value::Bool(true)
        }
    };
    tx.commit()?;
    // The edit is already durable. A failed unlink remains queued for the next save or open.
    if deleting_files {
        let _ = crate::deletion::retry_files(db);
    }
    Ok(output)
}

pub(super) fn room_jobs(db: &Connection, room: &str) -> Result<Vec<Value>> {
    let mut query = db.prepare(&format!("{JOB_SELECT} WHERE p.room=?1 ORDER BY j.id"))?;
    let rows = query
        .query_map([room], job_row)?
        .collect::<rusqlite::Result<_>>()?;
    Ok(rows)
}

pub(super) fn room_observations(db: &Connection, room: &str) -> Result<Vec<Value>> {
    let mut query = db.prepare(
        "SELECT o.job FROM observations o JOIN jobs j ON j.id=o.job
         JOIN photos p ON p.id=j.photo WHERE p.room=?1 ORDER BY o.job",
    )?;
    let ids = query
        .query_map([room], |r| r.get(0))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    ids.into_iter().map(|id| observation(db, id)).collect()
}
