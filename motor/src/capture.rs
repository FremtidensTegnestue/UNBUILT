//! The first commit owns the original, its private spatial evidence and their registration intent.
//! Publishing those files and deleting that intent are replayable after process loss.
use crate::store::{self, Photo, Result};
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::{
    fs,
    io::{self, ErrorKind, Write},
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
    #[serde(default, skip_serializing_if = "Option::is_none")]
    sidecars: Option<Sidecars>,
}

// The sidecars are native UTF-8 JSON files. Keep their exact text in the incoming
// registration alongside the original BLOB. A legacy registration has no sidecars here.
#[derive(Debug, Deserialize, Serialize, PartialEq)]
struct Sidecars {
    geometry: Option<String>,
    depth: Option<String>,
}

impl Capture {
    fn validate_payload(&self, bytes: &[u8]) -> Result<()> {
        if bytes.is_empty() {
            return Err("Empty original".into());
        }
        if self
            .tasks
            .iter()
            .any(|t| t.task.trim().is_empty() || t.revision.trim().is_empty())
        {
            return Err("Missing analysis task or revision".into());
        }
        Ok(())
    }

    pub(super) fn sidecar_files(&self) -> Result<Vec<(String, &[u8])>> {
        let Some(sidecars) = &self.sidecars else {
            return Ok(Vec::new());
        };
        let photo = &self.photo;
        if photo.part_id.is_some() || photo.metadata["schema"] != "field-photo/1" {
            return Err("Missing photo metadata for spatial evidence".into());
        }
        let metadata: Value = serde_json::from_str(
            photo.metadata["json"]
                .as_str()
                .ok_or("Missing photo metadata")?,
        )?;
        let spatial = &metadata["spatial"];
        if spatial["schema"] != "arkit-keyframe/1" {
            return Err("Missing keyframe metadata for spatial evidence".into());
        }
        let frame: Value = serde_json::from_str(
            spatial["json"]
                .as_str()
                .ok_or("Missing keyframe metadata")?,
        )?;
        let epoch = frame["epochID"].as_str().ok_or("Missing keyframe epoch")?;
        if ![photo.room_id.as_str(), epoch, &photo.photo_id]
            .into_iter()
            .all(store::safe_component)
        {
            return Err("Invalid keyframe ID".into());
        }
        let directory = format!("spatial/{}/{epoch}", photo.room_id);
        let geometry = format!("{directory}/{}.room.json", photo.photo_id);
        let depth = format!("{directory}/{}.depth.json", photo.photo_id);
        let shared = format!("{directory}/room.json");
        let mut files = Vec::new();
        for (reference, path, text, shared) in [
            (
                &frame["geometryPath"],
                geometry,
                &sidecars.geometry,
                Some(shared.as_str()),
            ),
            (&frame["depthPath"], depth, &sidecars.depth, None),
        ] {
            match text {
                Some(text) if reference == path.as_str() && !text.trim().is_empty() => {
                    files.push((path, text.as_bytes()));
                }
                None if reference.is_null() || shared.is_some_and(|path| reference == path) => {}
                _ => return Err("Spatial evidence does not match the captured frame".into()),
            }
        }
        Ok(files)
    }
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

fn already_published(path: &Path, bytes: &[u8]) -> io::Result<bool> {
    match fs::read(path) {
        Ok(existing) if existing == bytes => Ok(true),
        Ok(_) => Err(io::Error::new(
            ErrorKind::AlreadyExists,
            "Photo ID already has different evidence bytes",
        )),
        Err(e) if e.kind() == ErrorKind::NotFound => Ok(false),
        Err(e) => Err(e),
    }
}

pub(super) fn stage(db: &mut Connection, capture: &Capture, bytes: &[u8]) -> Result<()> {
    capture.validate_payload(bytes)?;
    if capture.tasks.is_empty() {
        return Err("Missing analysis task or revision".into());
    }
    crate::deletion::retry_files(db)?;
    crate::deletion::ensure_available(db, &capture.photo)?;
    let path = filename(db, capture)?;
    let sidecars = capture.sidecar_files()?;
    let registered = store::verify_registration(db, &capture.photo)?;
    if !already_published(&path, bytes)? && registered {
        return Err("Registered original is missing".into());
    }
    for (path, bytes) in sidecars {
        if !already_published(&root(db)?.join(path), bytes)? && registered {
            return Err("Registered spatial evidence is missing".into());
        }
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

pub(super) fn original_partial(photo_id: &str) -> String {
    format!("originals/.{photo_id}.partial")
}

pub(super) fn sidecar_partial(path: &str) -> String {
    let (parent, name) = path.rsplit_once('/').expect("validated sidecar path");
    format!("{parent}/.{name}.partial")
}

fn remove_partial(path: &Path) -> Result<()> {
    match fs::remove_file(path) {
        Ok(()) => Ok(()),
        Err(e) if e.kind() == ErrorKind::NotFound => Ok(()),
        Err(e) => Err(e.into()),
    }
}

fn publish_file(root: &Path, path: &Path, partial: &Path, bytes: &[u8]) -> Result<()> {
    let parent = path.parent().ok_or("Missing original directory")?;
    fs::create_dir_all(parent)?;
    if !already_published(path, bytes)? {
        // The deterministic temporary name belongs to the durable incoming row.
        // Rebuild an interrupted write from SQLite and publish without replacing evidence.
        remove_partial(partial)?;
        let mut file = fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(partial)?;
        file.write_all(bytes)?;
        file.sync_all()?;
        drop(file);
        match fs::hard_link(partial, path) {
            Ok(()) => (),
            Err(e) if e.kind() == ErrorKind::AlreadyExists && already_published(path, bytes)? => (),
            Err(e) => return Err(e.into()),
        }
    }
    remove_partial(partial)?;
    for directory in parent.ancestors() {
        fs::File::open(directory)?.sync_all()?;
        if directory == root {
            break;
        }
    }
    Ok(())
}

pub(super) fn publish(db: &Connection, capture: &Capture, bytes: &[u8]) -> Result<()> {
    let root = root(db)?;
    let original = filename(db, capture)?;
    let sidecars = capture.sidecar_files()?;
    publish_file(
        root,
        &original,
        &root.join(original_partial(&capture.photo.photo_id)),
        bytes,
    )?;
    for (path, bytes) in sidecars {
        publish_file(
            root,
            &root.join(&path),
            &root.join(sidecar_partial(&path)),
            bytes,
        )?;
    }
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

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct PendingCapture {
    photo_id: String,
    pub(super) room_id: String,
}

pub(super) fn pending(db: &Connection) -> Result<Vec<PendingCapture>> {
    let mut query = db.prepare(
        "SELECT photo,json_extract(registration,'$.photo.roomId') FROM incoming ORDER BY rowid",
    )?;
    let rows = query
        .query_map([], |row| {
            Ok(PendingCapture {
                photo_id: row.get(0)?,
                room_id: row.get(1)?,
            })
        })?
        .collect::<rusqlite::Result<_>>()?;
    Ok(rows)
}

pub fn recover(db: &mut Connection) -> Result<()> {
    for staged in pending(db)? {
        let (registration, bytes): (String, Vec<u8>) = db.query_row(
            "SELECT registration,bytes FROM incoming WHERE photo=?1",
            [&staged.photo_id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        let capture: Capture = serde_json::from_str(&registration)?;
        if capture.photo.photo_id != staged.photo_id {
            return Err("Unexpected capture ID in staged original".into());
        }
        capture.validate_payload(&bytes)?;
        if let Err(error) = publish(db, &capture, &bytes) {
            // Only a blocked file is recoverable. Keep its incoming row intact for retry.
            if error.is::<io::Error>() {
                continue;
            }
            return Err(error);
        }
        finish(db, &capture)?;
    }
    Ok(())
}
