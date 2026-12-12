//! Freeze one catalogue revision and its room evidence in a single read transaction.
//! The private staging ZIP already contains the original bytes before Swift renders its reports.
use crate::store::{self, safe_component, Result};
use rusqlite::Connection;
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
    collections::BTreeSet,
    fs::{self, File, OpenOptions},
    io::{self, Write},
    path::{Path, PathBuf},
};
use zip::{write::SimpleFileOptions, CompressionMethod, ZipWriter};

#[derive(Deserialize)]
pub struct Reports {
    html: String,
    csv: String,
    json: String,
    navigation: Vec<ReportFile>,
}

#[derive(Deserialize)]
pub struct ReportFile {
    path: String,
    content: String,
}

#[derive(Deserialize)]
pub struct Fixture {
    name: String,
    source: PathBuf,
}

fn options(size: u64) -> SimpleFileOptions {
    SimpleFileOptions::default()
        .compression_method(CompressionMethod::Stored)
        .large_file(size >= u32::MAX as u64)
}

fn stream(zip: &mut ZipWriter<File>, entry: &str, path: &Path) -> Result<()> {
    let mut input = File::open(path).map_err(|e| format!("Kunne ikke åbne {entry}: {e}"))?;
    let metadata = input.metadata()?;
    if !metadata.is_file() {
        return Err(format!("Forventede en fil ved {entry}").into());
    }
    zip.start_file(entry, options(metadata.len()))?;
    if io::copy(&mut input, zip)? != metadata.len() {
        return Err(format!("Filen ændrede sig under aflevering: {entry}").into());
    }
    Ok(())
}

fn spatial(
    paths: &mut BTreeSet<String>,
    room: &str,
    epoch: &str,
    path: &str,
    names: &[String],
) -> Result<()> {
    let prefix = format!("spatial/{room}/{epoch}/");
    if !safe_component(room)
        || !safe_component(epoch)
        || !path
            .strip_prefix(&prefix)
            .is_some_and(|s| safe_component(s) && names.iter().any(|n| n == s))
    {
        return Err("Rumdata henviser uden for den valgte scanning.".into());
    }
    paths.insert(path.to_owned());
    Ok(())
}

fn field<'a>(value: &'a Value, key: &str) -> Result<&'a str> {
    Ok(value[key]
        .as_str()
        .ok_or_else(|| format!("Manglende felt i registrering: {key}"))?)
}

fn payload(value: &Value) -> Result<Value> {
    Ok(serde_json::from_str(field(value, "json")?)?)
}

fn asset_paths(room: &Value, photos: &[store::Photo]) -> Result<BTreeSet<String>> {
    let id = field(room, "id")?;
    let mut paths = BTreeSet::new();
    if let Some(references) = room["geometry"].as_array() {
        for reference in references {
            spatial(
                &mut paths,
                id,
                field(reference, "epochID")?,
                field(reference, "assetPath")?,
                &["room.json".into()],
            )?;
        }
    }
    for photo in photos {
        let path = &photo.asset_path;
        if !path.starts_with("originals/") || !path.split('/').all(safe_component) {
            return Err("Ugyldig sti til originalfotoet.".into());
        }
        paths.insert(path.clone());
        if photo.metadata["schema"] != "field-photo/1" {
            continue;
        }
        let metadata = payload(&photo.metadata)?;
        if metadata["spatial"]["schema"] != "arkit-keyframe/1" {
            continue;
        }
        let frame = payload(&metadata["spatial"])?;
        let epoch = field(&frame, "epochID")?;
        if !safe_component(id) || !safe_component(epoch) {
            return Err("Rumdata henviser uden for den valgte scanning.".into());
        }
        if !frame["geometryPath"].is_null() || metadata["source"] != "Kamera" {
            spatial(
                &mut paths,
                id,
                epoch,
                field(&frame, "geometryPath")?,
                &["room.json".into(), format!("{}.room.json", photo.photo_id)],
            )?;
        }
        if let Some(depth) = frame["depthPath"].as_str() {
            spatial(
                &mut paths,
                id,
                epoch,
                depth,
                &[format!("{}.depth.json", photo.photo_id)],
            )?;
        }
    }
    Ok(paths)
}

// Catalogue names and IDs are quoted data, including embedded backticks and newlines.
fn literal(value: &str) -> String {
    let value = value.split_whitespace().collect::<Vec<_>>().join(" ");
    let fence = "`".repeat(value.split(|c| c != '`').map(str::len).max().unwrap_or(0) + 1);
    format!("{fence} {value} {fence}")
}

fn readme(
    project_name: &str,
    rooms: &[Value],
    room_scope: bool,
    registered_by: &str,
) -> Result<String> {
    let count = |room: &Value| room["parts"].as_array().map_or(0, Vec::len);
    let total: usize = rooms.iter().map(count).sum();
    let mut links = Vec::new();
    let mut names = std::collections::BTreeMap::new();
    for room in rooms {
        *names.entry(room["name"].as_str()).or_insert(0) += 1;
    }
    for room in rooms.iter().take(30) {
        let id = field(room, "id")?.to_ascii_lowercase();
        if id.is_empty() || !id.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'-') {
            return Err("Ugyldigt rum-ID.".into());
        }
        let name = room["name"].as_str();
        let disambiguator = if names[&name] > 1 {
            format!(" · rum-ID {id}")
        } else {
            String::new()
        };
        let n = count(room);
        links.push(format!(
            "- {}{disambiguator} · {} · [Åbn rumoversigt](rum/{id}/README.md)",
            literal(name.unwrap_or("Ukendt")),
            if n == 1 {
                "1 del".into()
            } else {
                format!("{n} dele")
            }
        ));
    }
    if rooms.len() > links.len() {
        links.push(format!(
            "- [Find alle {} rum i arkivkortet](manifest.json)",
            rooms.len()
        ));
    } else if links.is_empty() {
        links.push("Ingen rum registreret.".into());
    }
    let example = rooms.iter().filter_map(|r| r["identity"]["groups"].as_array()).flatten()
        .find_map(|group| Some((group.get(1)?.as_str()?, group.get(0)?.as_str()?)))
        .map_or_else(|| "- Hvilke fotos dokumenterer en del? Følg delpasset fra rumoversigten.".into(),
            |(alias, canonical)| format!("- Hvilke fotos hører til {}? ID-registeret henviser til {}. Åbn dette pas og læs kildernes fotostier.", literal(alias), literal(canonical)));
    Ok(format!(
        include_str!("export-guide.md"),
        project_name = literal(project_name),
        registrant = literal(if registered_by.trim().is_empty() {
            "Ikke angivet"
        } else {
            registered_by.trim()
        }),
        scope = if room_scope {
            "Ét udvalgt rum"
        } else {
            "Hele projektet"
        },
        room_count = rooms.len(),
        count_label = if total == 1 {
            "1 fysisk bygningsdel".into()
        } else {
            format!("{total} fysiske bygningsdele")
        },
        rooms = links.join("\n"),
        example = example
    ))
}

pub fn begin(
    db: &Connection,
    project_id: &str,
    room_id: Option<&str>,
    registered_by: &str,
    staging: &Path,
) -> Result<Value> {
    let (revision, projects): (i64, String) = db.query_row(
        "SELECT revision,projects FROM catalogue WHERE id=1",
        [],
        |row| Ok((row.get(0)?, row.get(1)?)),
    )?;
    let mut project = serde_json::from_str::<Vec<Value>>(&projects)?
        .into_iter()
        .find(|p| p["id"] == project_id)
        .ok_or("Projektet findes ikke længere.")?;
    let project_name = project["name"].as_str().unwrap_or("Ukendt").to_owned();
    let rooms = project["rooms"]
        .as_array_mut()
        .ok_or("Projektets rum kunne ikke læses.")?;
    if let Some(id) = room_id {
        rooms.retain(|r| r["id"] == id);
        if rooms.len() != 1 {
            return Err("Rummet findes ikke i projektet.".into());
        }
    }
    for capture in crate::capture::pending(db)? {
        if let Some(room) = rooms.iter().find(|room| room["id"] == capture.room_id) {
            let name = room["name"].as_str().unwrap_or(&capture.room_id);
            return Err(format!(
                "Et foto i rummet »{name}« er endnu ikke gemt færdigt. Prøv at gemme det igen før aflevering."
            )
            .into());
        }
    }
    let guide = readme(&project_name, rooms, room_id.is_some(), registered_by)?;
    let root = Path::new(db.path().ok_or("Kataloget mangler en filsti.")?)
        .parent()
        .ok_or("Katalogmappe mangler.")?
        .canonicalize()?;
    let mut zip = ZipWriter::new(File::create_new(staging)?);
    zip.start_file("README.md", options(guide.len() as u64))?;
    zip.write_all(guide.as_bytes())?;
    let mut evidence = Vec::new();
    let mut query = db.prepare(
        "SELECT id,room,asset,part,metadata,content_type FROM photos WHERE room=?1 ORDER BY id",
    )?;
    for room in rooms.iter() {
        let id = field(room, "id")?;
        let photos = query
            .query_map([id], |r| store::photo_row(r, 0))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        let paths = asset_paths(room, &photos)?;
        for entry in &paths {
            let path = root.join(entry);
            if path
                .canonicalize()
                .map_err(|e| format!("Kunne ikke åbne {entry}: {e}"))?
                != path
            {
                return Err(format!("Ugyldig filhenvisning: {entry}").into());
            }
            stream(&mut zip, entry, &path)?;
        }
        evidence.push(json!({"roomId":id, "photos":photos, "files":paths,
            "jobs":store::room_jobs(db,id)?, "observations":store::room_observations(db,id)?}));
    }
    let snapshot = json!({"schema":"unbuilt-evidence/1", "revision":revision, "project":project, "rooms":evidence});
    zip.start_file("evidens.json", options(0))?;
    serde_json::to_writer_pretty(&mut zip, &snapshot)?;
    zip.finish()?;
    Ok(snapshot)
}

pub fn finish(
    staging: &Path,
    destination: &Path,
    reports: Reports,
    fixtures: Vec<Fixture>,
) -> Result<()> {
    if staging.parent() != destination.parent() || destination.exists() {
        return Err("Afleveringen kræver en ledig fil i samme mappe.".into());
    }
    let file = OpenOptions::new().read(true).write(true).open(staging)?;
    let mut zip = ZipWriter::new_append(file)?;
    for report in reports.navigation {
        let components: Vec<_> = report.path.split('/').collect();
        let allowed = matches!(
            components.as_slice(),
            ["manifest.json" | "del-id.json"]
                | ["rum", _, "README.md" | "fotos.json"]
                | ["rum", _, "dele", _]
        );
        if !allowed || !components.iter().all(|s| safe_component(s)) {
            return Err("Ugyldig sti til arkivets navigation.".into());
        }
        zip.start_file(&report.path, options(report.content.len() as u64))?;
        zip.write_all(report.content.as_bytes())?;
    }
    for fixture in fixtures {
        if !safe_component(&fixture.name)
            || !fixture.name.ends_with(".jpg")
            || fixture.source.file_name().and_then(|n| n.to_str()) != Some(&fixture.name)
        {
            return Err("Ugyldig henvisning til eksempelfoto.".into());
        }
        stream(
            &mut zip,
            &format!("fotos/{}", fixture.name),
            &fixture.source,
        )?;
    }
    for (name, value) in [
        ("oversigt.html", reports.html),
        ("dele.csv", reports.csv),
        ("dele.json", reports.json),
    ] {
        zip.start_file(name, options(value.len() as u64))?;
        zip.write_all(value.as_bytes())?;
    }
    zip.finish()?.sync_all()?;
    fs::rename(staging, destination)?;
    Ok(())
}
