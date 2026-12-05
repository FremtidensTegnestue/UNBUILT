//! Keep the catalogue edit, removal of evidence and filesystem cleanup intent in one transaction.
use crate::{
    capture::{self, Capture, Task},
    store::{photo_row, safe_component, Photo, Result},
};
use rusqlite::{params, Connection, OptionalExtension, Transaction};
use serde::Deserialize;
use serde_json::{value::RawValue, Value};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    io::ErrorKind,
    path::Path,
};

#[derive(Default, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Deletion {
    room_ids: BTreeSet<String>,
    rooms: Vec<RoomDeletion>,
}

#[derive(Default, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RoomDeletion {
    room_id: String,
    #[serde(default)]
    photo_ids: BTreeSet<String>,
    #[serde(default)]
    source_ids: BTreeSet<String>,
    #[serde(default)]
    detections: Vec<Detection>,
    #[serde(default)]
    crops: Vec<Crop>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Crop {
    photo_id: String,
    source_id: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Detection {
    photo_id: String,
    job_id: i64,
    index: i64,
}

impl Deletion {
    pub fn apply(self, tx: &Transaction, projects: &[Value]) -> Result<()> {
        for room_id in &self.room_ids {
            if !safe_component(room_id) {
                return Err("Invalid room ID".into());
            }
            RoomDeletion {
                room_id: room_id.clone(),
                ..Default::default()
            }
            .apply(tx, true, None)?;
            tx.execute(
                "INSERT OR IGNORE INTO pending_removals(path,room) VALUES(?1,?2)",
                params![format!("spatial/{room_id}"), room_id],
            )?;
        }
        for scope in self.rooms {
            if !self.room_ids.contains(&scope.room_id) {
                let room = projects
                    .iter()
                    .filter_map(|p| p["rooms"].as_array())
                    .flatten()
                    .find(|r| r["id"].as_str() == Some(&scope.room_id));
                scope.apply(tx, false, room)?;
            }
        }
        Ok(())
    }
}

impl RoomDeletion {
    fn selects(&self, photo: &Photo, whole_room: bool) -> bool {
        whole_room
            || self.photo_ids.contains(&photo.photo_id)
            || photo
                .part_id
                .as_ref()
                .is_some_and(|id| self.source_ids.contains(id))
    }

    fn apply(&self, tx: &Transaction, whole_room: bool, edited_room: Option<&Value>) -> Result<()> {
        // Publication may leave a file on disk with only its incoming row, before photo registration.
        let mut photos = tx
            .prepare("SELECT id,room,asset,part,metadata,content_type FROM photos WHERE room=?1")?
            .query_map([&self.room_id], |r| {
                let photo = photo_row(r, 0)?;
                Ok((photo.photo_id.clone(), (photo, None)))
            })?
            .collect::<rusqlite::Result<BTreeMap<_, _>>>()?;
        let mut staged = tx.prepare("SELECT registration FROM incoming")?;
        for registration in staged.query_map([], |r| r.get::<_, String>(0))? {
            let capture: Capture = serde_json::from_str(&registration?)?;
            if capture.photo.room_id == self.room_id {
                photos.insert(
                    capture.photo.photo_id.clone(),
                    (capture.photo, Some(capture.tasks)),
                );
            }
        }
        for (_, (photo, staged)) in photos {
            if self.selects(&photo, whole_room) {
                erase_photo(tx, &photo, staged.is_some(), whole_room)?;
            } else if !self.source_ids.is_empty()
                || self.crops.iter().any(|c| c.photo_id == photo.photo_id)
            {
                self.prune_surface_jobs(tx, photo, staged, edited_room)?;
            }
        }

        let mut boxes = BTreeMap::<(&str, i64), BTreeSet<i64>>::new();
        for d in &self.detections {
            boxes
                .entry((&d.photo_id, d.job_id))
                .or_default()
                .insert(d.index);
        }
        for ((photo, job), indices) in boxes {
            self.remove_boxes(tx, photo, job, &indices)?;
        }
        Ok(())
    }

    fn prune_surface_jobs(
        &self,
        tx: &Transaction,
        photo: Photo,
        staged: Option<Vec<Task>>,
        room: Option<&Value>,
    ) -> Result<()> {
        let mut removed = false;
        let mut query = tx.prepare(
            "SELECT id,input FROM jobs WHERE photo=?1 AND task='segment.visible-surface'",
        )?;
        let jobs = query
            .query_map([&photo.photo_id], |r| {
                Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?))
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        for (id, input) in jobs {
            if self.selects_crop(&photo.photo_id, &serde_json::from_str(&input)?)? {
                tx.execute("DELETE FROM observations WHERE job=?1", [id])?;
                tx.execute("DELETE FROM jobs WHERE id=?1", [id])?;
                removed = true;
            }
        }
        let was_staged = staged.is_some();
        let mut pending = Vec::new();
        if let Some(tasks) = staged {
            let count = tasks.len();
            for task in tasks {
                if task.task == "segment.visible-surface"
                    && self.selects_crop(&photo.photo_id, &task.input)?
                {
                    removed = true;
                } else {
                    pending.push(task);
                }
            }
            if pending.len() != count {
                tx.execute(
                    "UPDATE incoming SET registration=json_set(registration,'$.tasks',json(?1)) WHERE photo=?2",
                    params![serde_json::to_string(&pending)?, photo.photo_id],
                )?;
            }
        }
        // The example picker can copy an original solely to analyze one crop, with no photo.part owner.
        // Keep shared originals while any analysis, pending capture or surviving catalogue source uses them.
        if removed && pending.is_empty() && photo.part_id.is_none() && !catalogue_uses(&photo, room)
        {
            let jobs_remain: bool = tx.query_row(
                "SELECT EXISTS(SELECT 1 FROM jobs WHERE photo=?1)",
                [&photo.photo_id],
                |r| r.get(0),
            )?;
            if !jobs_remain {
                erase_photo(tx, &photo, was_staged, false)?;
            }
        }
        Ok(())
    }

    fn selects_crop(&self, photo_id: &str, input: &Value) -> Result<bool> {
        if input["schema"] != "surface-crop/1" {
            return Ok(false);
        }
        let crop: Value =
            serde_json::from_str(input["json"].as_str().ok_or("Missing surface crop")?)?;
        Ok(crop["sourceID"].as_str().is_some_and(|id| {
            self.source_ids.contains(id)
                || self
                    .crops
                    .iter()
                    .any(|c| c.photo_id == photo_id && c.source_id == id)
        }))
    }

    fn remove_boxes(
        &self,
        tx: &Transaction,
        photo: &str,
        job: i64,
        indices: &BTreeSet<i64>,
    ) -> Result<()> {
        let raw: Option<String> = tx.query_row(
            "SELECT o.result FROM observations o JOIN jobs j ON j.id=o.job JOIN photos p ON p.id=j.photo
             WHERE j.id=?1 AND p.id=?2 AND p.room=?3 AND j.state='done'",
            params![job, photo, self.room_id], |r| r.get(0),
        ).optional()?;
        let Some(raw) = raw else {
            return Ok(());
        };
        let mut result: Value = serde_json::from_str(&raw)?;
        if result["schema"] != "building-part-boxes/1" {
            return Ok(());
        }
        // A sibling may contain measurements with greater precision than an f64 round-trip.
        // Leave its JSON, including unknown fields from other model versions, byte-for-byte intact.
        let boxes: Vec<&RawValue> =
            serde_json::from_str(result["json"].as_str().ok_or("Missing detection data")?)?;
        let mut kept = Vec::with_capacity(boxes.len());
        #[derive(Deserialize)]
        struct BoxIndex {
            index: i64,
        }
        for item in &boxes {
            if !indices.contains(&serde_json::from_str::<BoxIndex>(item.get())?.index) {
                kept.push(item);
            }
        }
        if kept.len() == boxes.len() {
            return Ok(());
        }
        result["json"] = serde_json::to_string(&kept)?.into();
        tx.execute(
            "UPDATE observations SET result=?1 WHERE job=?2",
            params![result.to_string(), job],
        )?;
        Ok(())
    }
}

fn catalogue_uses(photo: &Photo, room: Option<&Value>) -> bool {
    let Some(room) = room else {
        return false;
    };
    let mut sources = room["parts"]
        .as_array()
        .into_iter()
        .flatten()
        .chain(
            room["identity"]["linkedSources"]
                .as_array()
                .into_iter()
                .flatten(),
        )
        .chain(room.get("mergedPart"));
    sources.any(|source| {
        source["photo"].as_str() == Some(&photo.asset_path)
            || source["detection"]["photoID"].as_str() == Some(&photo.photo_id)
            || source["plateConfirmationPhotoID"].as_str() == Some(&photo.photo_id)
    })
}

fn erase_photo(tx: &Transaction, photo: &Photo, staged: bool, whole_room: bool) -> Result<()> {
    queue_photo_files(tx, photo, whole_room)?;
    if staged {
        queue_file(tx, photo, &capture::original_partial(&photo.photo_id))?;
        if !whole_room {
            let registration: String = tx.query_row(
                "SELECT registration FROM incoming WHERE photo=?1",
                [&photo.photo_id],
                |row| row.get(0),
            )?;
            let capture: Capture = serde_json::from_str(&registration)?;
            for (path, _) in capture.sidecar_files()? {
                queue_file(tx, photo, &capture::sidecar_partial(&path))?;
            }
        }
        tx.execute("DELETE FROM incoming WHERE photo=?1", [&photo.photo_id])?;
    }
    tx.execute(
        "DELETE FROM observations WHERE job IN (SELECT id FROM jobs WHERE photo=?1)",
        [&photo.photo_id],
    )?;
    tx.execute("DELETE FROM jobs WHERE photo=?1", [&photo.photo_id])?;
    tx.execute("DELETE FROM photos WHERE id=?1", [&photo.photo_id])?;
    Ok(())
}

fn queue_file(tx: &Transaction, photo: &Photo, path: &str) -> Result<()> {
    tx.execute(
        "INSERT OR IGNORE INTO pending_removals(path,room,photo)
         SELECT ?1,?2,?3 WHERE NOT EXISTS(SELECT 1 FROM photos WHERE asset=?1 AND id<>?3)",
        params![path, photo.room_id, photo.photo_id],
    )?;
    Ok(())
}

fn queue_photo_files(tx: &Transaction, photo: &Photo, whole_room: bool) -> Result<()> {
    crate::store::validate_photo(photo)?;
    if !photo.asset_path.split('/').all(safe_component) {
        return Err("Invalid original path".into());
    }
    queue_file(tx, photo, &photo.asset_path)?;
    if whole_room || photo.metadata["schema"] != "field-photo/1" {
        return Ok(());
    }
    let metadata: Value = serde_json::from_str(
        photo.metadata["json"]
            .as_str()
            .ok_or("Missing capture metadata")?,
    )?;
    let spatial = &metadata["spatial"];
    if spatial["schema"] == "arkit-keyframe/1" {
        let frame: Value = serde_json::from_str(
            spatial["json"]
                .as_str()
                .ok_or("Missing keyframe metadata")?,
        )?;
        let epoch = frame["epochID"].as_str().ok_or("Missing keyframe epoch")?;
        if ![photo.room_id.as_str(), epoch, &photo.photo_id]
            .into_iter()
            .all(safe_component)
        {
            return Err("Invalid keyframe ID".into());
        }
        // Only a frame's own filenames are private. Older frames can reference the shared room.json.
        let prefix = format!("spatial/{}/{}/{}", photo.room_id, epoch, photo.photo_id);
        for suffix in [".room.json", ".depth.json"] {
            queue_file(tx, photo, &format!("{prefix}{suffix}"))?;
        }
    }
    Ok(())
}

/// Prevent re-registration while the previous owner's file still awaits unlink.
pub fn ensure_available(db: &Connection, photo: &Photo) -> Result<()> {
    let blocked: bool = db.query_row(
        "SELECT EXISTS(SELECT 1 FROM pending_removals
        WHERE photo=?1 OR path=?2 OR (room=?3 AND photo IS NULL))",
        params![photo.photo_id, photo.asset_path, photo.room_id],
        |r| r.get(0),
    )?;
    if blocked {
        return Err("Originalen afventer sletning.".into());
    }
    Ok(())
}

/// Prevent restoring a room while its old spatial directory still awaits removal.
pub fn check_rooms(db: &Connection, projects: &[Value]) -> Result<()> {
    let rooms = db
        .prepare("SELECT room FROM pending_removals WHERE photo IS NULL")?
        .query_map([], |r| r.get(0))?
        .collect::<rusqlite::Result<BTreeSet<String>>>()?;
    if !rooms.is_empty()
        && projects
            .iter()
            .filter_map(|p| p["rooms"].as_array())
            .flatten()
            .any(|r| r["id"].as_str().is_some_and(|id| rooms.contains(id)))
    {
        return Err("Rummet afventer sletning.".into());
    }
    Ok(())
}

pub fn retry_files(db: &Connection) -> Result<()> {
    let paths = db
        .prepare("SELECT path, photo IS NULL FROM pending_removals ORDER BY path")?
        .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, bool>(1)?)))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    for (path, directory) in paths {
        if db.path().is_none_or(str::is_empty)
            || unlink(capture::root(db)?, &path, directory).is_ok()
        {
            db.execute("DELETE FROM pending_removals WHERE path=?1", [&path])?;
        }
    }
    Ok(())
}

fn unlink(root: &Path, path: &str, directory: bool) -> Result<()> {
    let components: Vec<_> = path.split('/').collect();
    let allowed = match components.as_slice() {
        ["spatial", _] => directory,
        ["spatial", _, _, name] => {
            !directory
                && (name.ends_with(".room.json")
                    || name.ends_with(".depth.json")
                    || name.starts_with('.')
                        && (name.ends_with(".room.json.partial")
                            || name.ends_with(".depth.json.partial")))
        }
        ["originals", _, ..] => !directory,
        _ => false,
    };
    if !allowed || !components.iter().all(|s| safe_component(s)) {
        return Err("Ugyldig sti til sletning.".into());
    }
    // Never descend through a symbolic link. remove_dir_all does not follow links in the subtree.
    let mut parent = root.to_path_buf();
    for component in &components[..components.len() - 1] {
        let child = parent.join(component);
        match fs::symlink_metadata(&child) {
            Ok(meta) if meta.is_dir() => parent = child,
            Ok(_) => return Err("Ugyldig mappe til sletning.".into()),
            Err(e) if e.kind() == ErrorKind::NotFound => {
                return Ok(fs::File::open(parent)?.sync_all()?)
            }
            Err(e) => return Err(e.into()),
        }
    }
    let target = root.join(path);
    let result = if directory {
        match fs::symlink_metadata(&target) {
            Ok(meta) if meta.is_symlink() => fs::remove_file(target),
            Ok(_) => fs::remove_dir_all(target),
            Err(e) => Err(e),
        }
    } else {
        fs::remove_file(target)
    };
    match result {
        Err(e) if e.kind() != ErrorKind::NotFound => Err(e.into()),
        _ => Ok(fs::File::open(parent)?.sync_all()?),
    }
}
