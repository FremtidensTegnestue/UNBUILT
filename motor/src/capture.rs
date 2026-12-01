//! The first commit owns both the original bytes and their registration intent.
//! Publishing a file and deleting that intent are replayable after process loss.
use crate::store::{self, Photo, Result};
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::{
    fs,
    io::{ErrorKind, Write},
    path::{Path, PathBuf},
};

#[derive(Debug, Deserialize, Serialize, PartialEq)]
pub struct Task {
    pub(super) task: String,
    revision: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    supersedes: Option<store::PriorRevisions>,
    #[serde(default)]
    pub(super) input: Value,
}

#[derive(Debug, Deserialize, Serialize, PartialEq)]
pub struct Capture {
    pub(super) photo: Photo,
    pub(super) tasks: Vec<Task>,
}

pub(super) fn root(db: &Connection) -> Result<&Path> {
    Ok(db
        .path()
        .and_then(|path| Path::new(path).parent())
        .ok_or("Native original requires a database on disk")?)
}

fn filename(db: &Connection, capture: &Capture) -> Result<PathBuf> {
    let photo = &capture.photo;
    store::validate_photo(photo)?;
    let prefix = format!("originals/{}.", photo.photo_id);
    let extension = photo
        .asset_path
        .strip_prefix(&prefix)
        .ok_or("Invalid original filename")?;
    if !photo
        .photo_id
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || c == '-')
        || extension.is_empty()
        || !extension.chars().all(|c| c.is_ascii_alphanumeric())
        || photo
            .content_type
            .as_deref()
            .unwrap_or("")
            .trim()
            .is_empty()
    {
        return Err("Missing original format or invalid filename".into());
    }
    Ok(root(db)?.join(&photo.asset_path))
}

fn already_published(path: &Path, bytes: &[u8]) -> Result<bool> {
    match fs::read(path) {
        Ok(existing) if existing == bytes => Ok(true),
        Ok(_) => Err("Photo ID already has different original bytes".into()),
        Err(e) if e.kind() == ErrorKind::NotFound => Ok(false),
        Err(e) => Err(e.into()),
    }
}

pub(super) fn stage(db: &mut Connection, capture: &Capture, bytes: &[u8]) -> Result<()> {
    if bytes.is_empty() {
        return Err("Empty original".into());
    }
    if capture.tasks.is_empty()
        || capture
            .tasks
            .iter()
            .any(|t| t.task.trim().is_empty() || t.revision.trim().is_empty())
    {
        return Err("Missing analysis task or revision".into());
    }
    crate::deletion::retry_files(db)?;
    crate::deletion::ensure_available(db, &capture.photo)?;
    let path = filename(db, capture)?;
    let registered = store::verify_registration(db, &capture.photo)?;
    if !already_published(&path, bytes)? && registered {
        return Err("Registered original is missing".into());
    }
    let tx = db.transaction()?;
    let existing: Option<(String, Vec<u8>)> = tx
        .query_row(
            "SELECT registration,bytes FROM incoming WHERE photo=?1",
            [&capture.photo.photo_id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?;
    if let Some((registration, prior)) = existing {
        if serde_json::from_str::<Capture>(&registration)? != *capture || prior != bytes {
            return Err("A different capture is awaiting registration".into());
        }
    } else {
        tx.execute(
            "INSERT INTO incoming(photo,registration,bytes) VALUES(?1,?2,?3)",
            params![
                capture.photo.photo_id,
                serde_json::to_string(capture)?,
                bytes
            ],
        )?;
    }
    tx.commit()?;
    Ok(())
}

pub(super) fn publish(db: &Connection, capture: &Capture, bytes: &[u8]) -> Result<()> {
    let path = filename(db, capture)?;
    let parent = path.parent().ok_or("Missing original directory")?;
    fs::create_dir_all(parent)?;
    if !already_published(&path, bytes)? {
        // The deterministic temporary name belongs to the durable incoming row.
        // Its authoritative bytes remain in SQLite throughout publication.
        let partial = parent.join(format!(".{}.partial", capture.photo.photo_id));
        let mut file = fs::File::create(&partial)?;
        file.write_all(bytes)?;
        file.sync_all()?;
        drop(file);
        fs::rename(partial, &path)?;
    }
    fs::File::open(parent)?.sync_all()?;
    fs::File::open(root(db)?)?.sync_all()?;
    Ok(())
}

fn finish(db: &mut Connection, capture: &Capture) -> Result<Vec<Value>> {
    let tx = db.transaction()?;
    let mut jobs = Vec::new();
    if capture.tasks.is_empty() {
        // A deletion removed the staged crop job while retaining the shared wall original.
        store::register(&tx, &capture.photo)?;
    }
    for task in &capture.tasks {
        // A replay of an original keeps its original job, including a completed older detector.
        // Explicit enqueue requests remain independent and can request a new revision.
        let original_revision = if let Some(prior) = &task.supersedes {
            tx.query_row(
                "SELECT revision FROM jobs
                 WHERE photo=?1 AND task=?2 AND (revision=?3 OR revision IN (SELECT value FROM json_each(?4)))
                   AND input=?5 ORDER BY id LIMIT 1",
                params![capture.photo.photo_id, task.task, task.revision, serde_json::to_string(prior)?, task.input.to_string()],
                |row| row.get::<_, String>(0),
            ).optional()?
        } else {
            None
        };
        jobs.push(store::enqueue(
            &tx,
            &capture.photo,
            &task.task,
            original_revision.as_deref().unwrap_or(&task.revision),
            &task.input,
        )?);
    }
    tx.execute(
        "DELETE FROM incoming WHERE photo=?1",
        [&capture.photo.photo_id],
    )?;
    tx.commit()?;
    Ok(jobs)
}

pub fn save(db: &mut Connection, capture: &Capture, bytes: &[u8]) -> Result<Vec<Value>> {
    stage(db, capture, bytes)?;
    publish(db, capture, bytes)?;
    finish(db, capture)
}

pub fn recover(db: &mut Connection) -> Result<()> {
    let ids = db
        .prepare("SELECT photo FROM incoming ORDER BY rowid")?
        .query_map([], |r| r.get(0))?
        .collect::<rusqlite::Result<Vec<String>>>()?;
    for id in ids {
        let (registration, bytes): (String, Vec<u8>) = db.query_row(
            "SELECT registration,bytes FROM incoming WHERE photo=?1",
            [&id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        let capture: Capture = serde_json::from_str(&registration)?;
        if capture.photo.photo_id != id {
            return Err("Unexpected capture ID in staged original".into());
        }
        publish(db, &capture, &bytes)?;
        finish(db, &capture)?;
    }
    Ok(())
}
