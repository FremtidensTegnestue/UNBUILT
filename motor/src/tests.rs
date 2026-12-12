use super::store::{open, run, Result};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::time::{SystemTime, UNIX_EPOCH};

fn call(db: &mut Connection, command: Value) -> Result<Value> {
    run(db, serde_json::from_value(command)?)
}

#[test]
fn interruption_retry_and_duplicate_delivery_keep_one_observation() -> Result<()> {
    let path = std::env::temp_dir().join(format!(
        "unbuilt-{}-{}.sqlite",
        std::process::id(),
        SystemTime::now().duration_since(UNIX_EPOCH)?.as_nanos()
    ));
    let path = path.to_str().unwrap();
    let mut db = open(path)?;
    let photo = json!({"photoId":"a","roomId":"r","assetPath":"originals/a.jpg","contentType":null,"partId":"R-014","metadata":{"pose":[1,2],"schema":"capture/1"}});
    let enqueue = json!({"op":"enqueue","task":"vision","revision":"v1","photo":photo});
    let job = call(&mut db, enqueue.clone())?;
    let id = &job["id"];
    assert_eq!(job, call(&mut db, enqueue.clone())?);
    let mut conflict = enqueue.clone();
    conflict["photo"]["roomId"] = json!("other");
    assert!(call(&mut db, conflict).is_err());
    let mut upgrade = enqueue;
    upgrade["revision"] = json!("v2");
    assert_ne!(*id, call(&mut db, upgrade)?["id"]);
    let claim = json!({"op":"claim","task":"vision"});
    let first = call(&mut db, claim.clone())?;
    assert_eq!(first["photo"], photo);
    assert!(
        open(path).is_err(),
        "a second live owner must not reclaim a running job"
    );
    drop(db);
    let mut db = open(path)?;
    let second = call(&mut db, claim.clone())?;
    assert_eq!(second["id"], *id);
    assert!(call(
        &mut db,
        json!({"op":"complete","id":id,"attempt":first["attempt"],"result":{}})
    )
    .is_err());
    let failed = call(
        &mut db,
        json!({"op":"fail","id":id,"attempt":second["attempt"],"error":"file locked"}),
    )?;
    assert_eq!(failed["state"], "retryable");
    drop(db);
    let mut db = open(path)?;
    assert_eq!(
        call(&mut db, json!({"op":"jobs","roomId":"r"}))?[0]["error"],
        "file locked"
    );
    call(&mut db, json!({"op":"retry","id":id}))?;
    let last = call(&mut db, claim)?;
    let complete = json!({"op":"complete","id":id,"attempt":last["attempt"],"result":{"schema":"ocr/1","lines":["Danfoss"]}});
    let observation = call(&mut db, complete.clone())?;
    let mut duplicate = complete;
    duplicate["result"] = json!({});
    assert_eq!(call(&mut db, duplicate)?, observation);
    drop(db);
    let mut db = open(path)?;
    assert_eq!(
        call(&mut db, json!({"op":"observations","roomId":"r"}))?,
        json!([observation])
    );
    assert_eq!(
        call(&mut db, json!({"op":"observations","roomId":"other"}))?,
        json!([])
    );
    drop(db);
    std::fs::remove_file(path)?;
    Ok(())
}

#[test]
fn detection_write_failure_keeps_claim_and_catalogue_rejects_stale_saves() -> Result<()> {
    let mut db = open(":memory:")?;
    assert_eq!(call(&mut db, json!({"op":"loadCatalogue"}))?, Value::Null);
    let save = json!({"op":"saveCatalogue","expectedRevision":0,"imagePackReady":false,"projects":[{"id":"original"}]});
    assert_eq!(call(&mut db, save.clone())?, 1);
    assert!(call(&mut db, save).is_err());
    assert_eq!(
        call(&mut db, json!({"op":"loadCatalogue"}))?["projects"][0]["id"],
        "original"
    );
    let photo = json!({"photoId":"p","roomId":"r","assetPath":"originals/p.jpg","metadata":null});
    call(
        &mut db,
        json!({"op":"enqueue","task":"ocr","revision":"1","photo":photo}),
    )?;
    let job = call(&mut db, json!({"op":"claim","task":"ocr"}))?;
    db.execute_batch("CREATE TRIGGER broken BEFORE INSERT ON observations BEGIN SELECT RAISE(FAIL,'disk failure'); END;")?;
    assert!(call(
        &mut db,
        json!({"op":"complete","id":job["id"],"attempt":job["attempt"],"result":{}})
    )
    .is_err());
    assert_eq!(
        call(&mut db, json!({"op":"jobs","roomId":"r"}))?[0]["state"],
        "running"
    );
    assert_eq!(
        call(&mut db, json!({"op":"observations","roomId":"r"}))?,
        json!([])
    );
    Ok(())
}

#[test]
fn replay_capture_bytes_and_all_jobs_at_both_handoff_boundaries() -> Result<()> {
    use super::capture::{self, Capture};
    use std::fs;
    for after_publish in [false, true] {
        let dir = std::env::temp_dir().join(format!(
            "unbuilt-capture-{}-{}",
            std::process::id(),
            SystemTime::now().duration_since(UNIX_EPOCH)?.as_nanos()
        ));
        fs::create_dir(&dir)?;
        let db_path = dir.join("catalogue.sqlite");
        let db_path = db_path.to_str().unwrap();
        let mut db = open(db_path)?;
        let photo = json!({"photoId":"a234","roomId":"r","assetPath":"originals/a234.heic","partId":"R-014","contentType":"public.heic","metadata":{"registration":"1","camera":[1,2,3]}});
        let request = json!({"photo":photo,"tasks":[{"task":"ocr","revision":"1"},{"task":"detection","revision":"1","supersedes":"0"}]});
        let original: &[u8] = &[0, 255, 1, 7, 0];
        let input: Capture = serde_json::from_value(request.clone())?;
        let file = dir.join("originals/a234.heic");
        capture::stage(&mut db, &input, original)?;
        if after_publish {
            capture::publish(&db, &input, original)?;
        }
        assert_eq!(file.exists(), after_publish);
        assert_eq!(call(&mut db, json!({"op":"jobs","roomId":"r"}))?, json!([]));
        drop(db);
        let mut db = open(db_path)?;
        let jobs = call(&mut db, json!({"op":"jobs","roomId":"r"}))?;
        assert_eq!(jobs.as_array().unwrap().len(), 2);
        assert_eq!(fs::read(&file)?, original);
        assert_eq!(jobs[1]["photo"], photo);
        assert_eq!(
            Value::Array(capture::save(&mut db, &input, original)?),
            jobs
        );
        assert!(capture::save(&mut db, &input, b"different").is_err());
        let mut changed = request;
        changed["photo"]["roomId"] = json!("other");
        assert!(capture::save(&mut db, &serde_json::from_value(changed)?, original).is_err());
        assert_eq!(
            db.query_row("SELECT count(*) FROM incoming", [], |r| r
                .get::<_, usize>(0))?,
            0
        );
        assert_eq!(fs::read(&file)?, original);
        // A failed job insert rolls back every requested job and retains the original intent.
        let mut another: Value = serde_json::to_value(&input)?;
        another["photo"]["photoId"] = json!("b");
        another["photo"]["assetPath"] = json!("originals/b.heic");
        db.execute_batch("CREATE TRIGGER broken BEFORE INSERT ON jobs WHEN NEW.task='detection' BEGIN SELECT RAISE(FAIL,'disk failure'); END;")?;
        assert!(capture::save(&mut db, &serde_json::from_value(another)?, original).is_err());
        assert!(call(&mut db, json!({"op":"retryCaptures"}))
            .unwrap_err()
            .to_string()
            .contains("disk failure"));
        assert_eq!(
            db.query_row("SELECT count(*) FROM jobs WHERE photo='b'", [], |r| r
                .get::<_, usize>(0))?,
            0
        );
        assert_eq!(
            db.query_row("SELECT count(*) FROM incoming", [], |r| r
                .get::<_, usize>(0))?,
            1
        );
        db.execute_batch("DROP TRIGGER broken")?;
        drop(db);
        let db = open(db_path)?;
        assert_eq!(
            db.query_row("SELECT count(*) FROM jobs WHERE photo='b'", [], |r| r
                .get::<_, usize>(0))?,
            2
        );
        drop(db);
        fs::remove_dir_all(&dir)?;
    }
    Ok(())
}

#[test]
fn failed_file_publication_retains_original_and_unrelated_files() -> Result<()> {
    use super::capture;
    use std::fs;
    let dir = std::env::temp_dir().join(format!(
        "unbuilt-write-failure-{}-{}",
        std::process::id(),
        SystemTime::now().duration_since(UNIX_EPOCH)?.as_nanos()
    ));
    let originals = dir.join("originals");
    let partial = originals.join(".capture.partial");
    fs::create_dir_all(&partial)?; // Block publication with a directory at the stage file location.
    let unrelated = originals.join("other.jpg");
    fs::write(&unrelated, b"preserve")?;
    let db_path = dir.join("catalogue.sqlite");
    let db_path = db_path.to_str().unwrap();
    let mut db = open(db_path)?;
    let capture = serde_json::from_value(json!({"photo":{
        "photoId":"capture","roomId":"r","assetPath":"originals/capture.jpg","contentType":"public.jpeg"
    },"tasks":[{"task":"ocr","revision":"1"}]}))?;
    assert!(capture::save(&mut db, &capture, b"original bytes").is_err());
    assert_eq!(call(&mut db, json!({"op":"jobs","roomId":"r"}))?, json!([]));
    drop(db);
    let mut db = open(db_path)?;
    let pending = json!([{"photoId":"capture","roomId":"r"}]);
    assert_eq!(call(&mut db, json!({"op":"pendingCaptures"}))?, pending);
    assert_eq!(call(&mut db, json!({"op":"retryCaptures"}))?, pending);
    assert_eq!(call(&mut db, json!({"op":"jobs","roomId":"r"}))?, json!([]));
    drop(db);
    fs::remove_dir(&partial)?;
    let mut db = open(db_path)?;
    assert_eq!(call(&mut db, json!({"op":"pendingCaptures"}))?, json!([]));
    let job = call(&mut db, json!({"op":"claim","task":"ocr"}))?;
    assert_eq!(job["photo"]["photoId"], "capture");
    assert_eq!(fs::read(originals.join("capture.jpg"))?, b"original bytes");
    assert_eq!(fs::read(unrelated)?, b"preserve");
    drop(db);
    fs::remove_dir_all(dir)?;
    Ok(())
}

#[test]
fn export_freezes_room_files_jobs_and_revision_before_writing_reports() -> Result<()> {
    use std::{fs, io::Read};
    let root = std::env::temp_dir().join(format!(
        "unbuilt-export-{}-{}",
        std::process::id(),
        SystemTime::now().duration_since(UNIX_EPOCH)?.as_nanos()
    ));
    fs::create_dir_all(root.join("spatial/a/e"))?;
    fs::create_dir(root.join("originals"))?;
    let mut db = open(root.join("catalogue.sqlite").to_str().unwrap())?;
    let project = json!({"id":"project", "rooms":[{"id":"a", "geometry":[{"epochID":"e", "assetPath":"spatial/a/e/room.json"}]}, {"id":"b"}]});
    let save = json!({"op":"saveCatalogue","projects":[project], "expectedRevision":0,"imagePackReady":false});
    call(&mut db, save.clone())?;
    let frame = json!({"epochID":"e", "geometryPath":"spatial/a/e/p.room.json", "depthPath":"spatial/a/e/p.depth.json"});
    let metadata = json!({"schema":"field-photo/1", "json":json!({"spatial":{"schema":"arkit-keyframe/1", "json":frame.to_string()}}).to_string()});
    let photo = json!({"photoId":"p", "roomId":"a", "assetPath":"originals/p.HEIC", "contentType":"public.heic", "metadata":metadata});
    let foreign = json!({"photoId":"q", "roomId":"b", "assetPath":"originals/foreign.png"});
    for (original, value) in [("p.HEIC", "original"), ("foreign.png", "private")] {
        fs::write(root.join("originals").join(original), value)?;
    }
    for file in ["room.json", "p.room.json", "p.depth.json"] {
        fs::write(root.join("spatial/a/e").join(file), file)?
    }
    for (photo, task) in [
        (&photo, "detect"),
        (&photo, "other task"),
        (&foreign, "detect"),
    ] {
        call(
            &mut db,
            json!({"op":"enqueue","task":task,"revision":"1","photo":photo}),
        )?;
    }
    let job = call(&mut db, json!({"op":"claim","task":"detect"}))?;
    call(
        &mut db,
        json!({"op":"complete","id":job["id"],"attempt":job["attempt"],"result":{"schema":"building-part-boxes/1","json":"[]"}}),
    )?;
    let staging = root.join("stage.partial");
    let begin = json!({"op":"beginExport","projectId":"project", "roomId":"a", "staging": staging});
    let snapshot = call(&mut db, begin.clone())?;
    assert_eq!(snapshot["revision"], 1);
    assert_eq!(snapshot["rooms"][0]["photos"].as_array().unwrap().len(), 1);
    assert_eq!(snapshot["rooms"][0]["jobs"].as_array().unwrap().len(), 2);
    assert_eq!(
        snapshot["rooms"][0]["observations"][0]["result"]["json"],
        "[]"
    );
    assert_eq!(snapshot["project"]["rooms"].as_array().unwrap().len(), 1);
    let mut update = save.clone();
    update["expectedRevision"] = json!(1);
    call(&mut db, update)?;
    fs::write(root.join("spatial/a/e/room.json"), "later revision")?;
    fs::remove_file(root.join("originals/p.HEIC"))?;
    let destination = root.join("delivery.zip");
    call(
        &mut db,
        json!({"op":"finishExport","staging":staging, "destination":destination, "fixtures":[], "reports":{"html":"html","csv":"csv","json":"json","navigation":[{"path":"manifest.json","content":"{}"}]}}),
    )?;
    assert!(!staging.exists());
    let mut archive = zip::ZipArchive::new(fs::File::open(&destination)?)?;
    assert_eq!(archive.len(), 10);
    assert_eq!(archive.by_index(0)?.name(), "README.md");
    assert!(archive.by_name("originals/foreign.png").is_err());
    let mut frozen = String::new();
    archive
        .by_name("originals/p.HEIC")?
        .read_to_string(&mut frozen)?;
    assert_eq!(frozen, "original");
    frozen.clear();
    archive
        .by_name("spatial/a/e/room.json")?
        .read_to_string(&mut frozen)?;
    assert_eq!(frozen, "room.json");
    let persisted: Value = serde_json::from_reader(archive.by_name("evidens.json")?)?;
    assert_eq!(persisted, snapshot);
    let failure = call(&mut db, begin.clone()).unwrap_err().to_string();
    assert!(failure.contains("originals/p.HEIC"), "{failure}");
    fs::remove_file(staging)?;
    // A forged path may not import another room's geometry, even if its file exists.
    let mut corrupt = save;
    corrupt["expectedRevision"] = json!(2);
    corrupt["projects"][0]["rooms"][0]["geometry"][0]["assetPath"] = json!("spatial/b/e/room.json");
    call(&mut db, corrupt)?;
    assert!(call(&mut db, begin)
        .unwrap_err()
        .to_string()
        .contains("valgte scanning"));
    drop(archive);
    drop(db);
    fs::remove_dir_all(root)?;
    Ok(())
}

#[test]
fn legacy_jobs_keep_ids_and_gain_independent_crop_inputs() -> Result<()> {
    let path = std::env::temp_dir().join(format!(
        "unbuilt-job-inputs-{}-{}.sqlite",
        std::process::id(),
        SystemTime::now().duration_since(UNIX_EPOCH)?.as_nanos()
    ));
    {
        let old = Connection::open(&path)?;
        old.execute_batch(include_str!("schema.sql"))?;
        old.execute_batch(
            "INSERT INTO photos(id,room,asset,metadata) VALUES('photo','room','originals/x.jpg','null');
             INSERT INTO jobs(id,photo,task,revision,state,attempt) VALUES(42,'photo','detect','1','done',3);
             INSERT INTO observations(job,result) VALUES(42,'{\"schema\":\"boxes/1\"}');"
        )?;
    }
    let mut db = open(path.to_str().unwrap())?;
    let legacy = call(&mut db, json!({"op":"observations","roomId":"room"}))?;
    assert_eq!(legacy[0]["job"]["id"], 42);
    assert_eq!(legacy[0]["job"]["attempt"], 3);
    assert_eq!(legacy[0]["result"]["schema"], "boxes/1");
    assert!(legacy[0]["job"]["input"].is_null());
    let mut request = json!({"op":"enqueue","task":"surface","revision":"1","photo":legacy[0]["job"]["photo"],"input":{"x":14,"side":12}});
    let first = call(&mut db, request.clone())?;
    assert_eq!(first, call(&mut db, request.clone())?);
    request["input"]["x"] = json!(15);
    assert_ne!(first["id"], call(&mut db, request)?["id"]);
    drop(db);
    std::fs::remove_file(path)?;
    Ok(())
}

struct DeletionFixture(std::path::PathBuf);

impl DeletionFixture {
    fn new() -> Result<Self> {
        use std::sync::atomic::{AtomicU64, Ordering};
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let root = std::env::temp_dir().join(format!(
            "unbuilt-delete-{}-{}-{}",
            std::process::id(),
            SystemTime::now().duration_since(UNIX_EPOCH)?.as_nanos(),
            NEXT.fetch_add(1, Ordering::Relaxed),
        ));
        std::fs::create_dir(&root)?;
        Ok(Self(root))
    }

    fn open(&self) -> Result<Connection> {
        open(self.0.join("catalogue.sqlite").to_str().unwrap())
    }

    fn write(&self, path: &str, data: &[u8]) -> Result<()> {
        let target = self.0.join(path);
        std::fs::create_dir_all(target.parent().unwrap())?;
        Ok(std::fs::write(target, data)?)
    }
}

impl Drop for DeletionFixture {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn capture_request(room: &str, photo: &str, part: Option<&str>, tasks: Value) -> Value {
    json!({"photo":{"photoId":photo,"roomId":room,"partId":part,"assetPath":format!("originals/{photo}.jpg"),
                    "contentType":"public.jpeg"},"tasks":tasks})
}

const CAPTURE_DEPTH: &str = r#"{"evidence":"depth from this frame"}"#;
const CAPTURE_GEOMETRY: &str = r#"{"evidence":"geometry from this frame"}"#;

fn keyframe_request(room: &str, id: &str, scan: bool, tasks: Value) -> Value {
    let mut request = capture_request(room, id, None, tasks);
    let frame = json!({
        "epochID":"epoch",
        "geometryPath":scan.then(|| format!("spatial/{room}/epoch/{id}.room.json")),
        "depthPath":format!("spatial/{room}/epoch/{id}.depth.json"),
        "depthStatus":"scene-depth",
    });
    request["photo"]["metadata"] = json!({"schema":"field-photo/1", "json":json!({
        "source":if scan {"Rumscanning"} else {"Kamera"},
        "spatial":{"schema":"arkit-keyframe/1", "json":frame.to_string()}
    }).to_string()});
    request["sidecars"] =
        json!({"geometry":scan.then_some(CAPTURE_GEOMETRY), "depth":CAPTURE_DEPTH});
    request
}

fn save_capture(db: &mut Connection, request: &Value) -> Result<Vec<Value>> {
    super::capture::save(db, &serde_json::from_value(request.clone())?, b"original")
}

fn save_edit(
    db: &mut Connection,
    revision: i64,
    projects: &Value,
    deleting: Value,
) -> Result<Value> {
    call(
        db,
        json!({"op":"saveCatalogue","expectedRevision":revision,"imagePackReady":true,
                    "projects":projects,"deleting":deleting}),
    )
}

fn complete_next(db: &mut Connection, task: &str, result: &Value) -> Result<Value> {
    let claim = call(db, json!({"op":"claim","task":task}))?;
    assert!(!claim.is_null());
    call(
        db,
        json!({"op":"complete","id":claim["id"],"attempt":claim["attempt"],"result":result}),
    )
}

#[test]
fn blocked_depth_keeps_its_room_pending_while_later_captures_recover_and_export() -> Result<()> {
    use std::fs;
    let fixture = DeletionFixture::new()?;
    let mut db = fixture.open()?;
    let projects = json!([{"id":"P","rooms":[{"id":"a","name":"Køkken"},{"id":"b"}]}]);
    save_edit(&mut db, 0, &projects, Value::Null)?;
    let tasks = json!([{"task":"vision","revision":"1"}]);
    let blocked = serde_json::from_value(keyframe_request("a", "scan", true, tasks.clone()))?;
    let later = serde_json::from_value(capture_request("b", "later", None, tasks))?;
    crate::capture::stage(&mut db, &blocked, b"scan")?;
    crate::capture::stage(&mut db, &later, b"later")?;
    let depth = "spatial/a/epoch/scan.depth.json";
    fixture.write(depth, b"existing evidence")?;
    drop(db);

    let mut db = fixture.open()?;
    let pending = json!([{"photoId":"scan","roomId":"a"}]);
    assert_eq!(call(&mut db, json!({"op":"pendingCaptures"}))?, pending);
    assert_eq!(call(&mut db, json!({"op":"retryCaptures"}))?, pending);
    assert_eq!(fs::read(fixture.0.join(depth))?, b"existing evidence");
    assert_eq!(call(&mut db, json!({"op":"jobs","roomId":"a"}))?, json!([]));
    let other = complete_next(&mut db, "vision", &json!("result"))?;
    assert_eq!(other["job"]["photo"]["photoId"], "later");
    save_edit(&mut db, 1, &projects, Value::Null)?;
    let staging = fixture.0.join("delivery.partial");
    let begin = json!({"op":"beginExport","projectId":"P","staging":staging});
    let mut room = begin.clone();
    room["roomId"] = json!("a");
    for request in [room, begin.clone()] {
        let error = call(&mut db, request).unwrap_err().to_string();
        assert!(
            error.contains("Køkken") && error.contains("foto"),
            "{error}"
        );
        assert!(!staging.exists());
    }
    let snapshot = call(
        &mut db,
        json!({"op":"beginExport","projectId":"P","roomId":"b","staging":fixture.0.join("b.partial")}),
    )?;
    assert_eq!(
        snapshot["rooms"][0]["files"],
        json!(["originals/later.jpg"])
    );
    assert_eq!(snapshot["rooms"][0]["observations"], json!([other]));

    fs::remove_file(fixture.0.join(depth))?;
    assert_eq!(call(&mut db, json!({"op":"pendingCaptures"}))?, pending);
    assert_eq!(call(&mut db, json!({"op":"retryCaptures"}))?, json!([]));
    assert_eq!(fs::read(fixture.0.join("originals/scan.jpg"))?, b"scan");
    assert_eq!(fs::read_to_string(fixture.0.join(depth))?, CAPTURE_DEPTH);
    let recovered = complete_next(&mut db, "vision", &json!("recovered"))?;
    assert_eq!(call(&mut db, json!({"op":"retryCaptures"}))?, json!([]));
    drop(db);
    let mut db = fixture.open()?;
    let snapshot = call(&mut db, begin)?;
    assert_eq!(snapshot["rooms"][0]["jobs"], json!([recovered["job"]]));
    assert_eq!(snapshot["rooms"][1]["jobs"], json!([other["job"]]));
    Ok(())
}

#[test]
fn malformed_staged_sidecars_still_fail_to_open() -> Result<()> {
    let fixture = DeletionFixture::new()?;
    let mut db = fixture.open()?;
    let tasks = json!([{"task":"vision","revision":"1"}]);
    let capture = serde_json::from_value(keyframe_request("r", "photo", true, tasks))?;
    crate::capture::stage(&mut db, &capture, b"photo")?;
    db.execute_batch(
        "UPDATE incoming SET registration=json_remove(registration,'$.sidecars.depth')",
    )?;
    drop(db);
    let error = fixture.open().unwrap_err().to_string();
    assert!(error.contains("Spatial evidence does not match"), "{error}");
    assert!(!fixture.0.join("originals/photo.jpg").exists());
    Ok(())
}

#[test]
fn camera_depth_only_archive_keeps_and_deletes_its_original_evidence() -> Result<()> {
    let fixture = DeletionFixture::new()?;
    let mut db = fixture.open()?;
    let projects = json!([{"id":"P","rooms":[{"id":"room"}]}]);
    save_edit(&mut db, 0, &projects, Value::Null)?;
    let depth_path = "spatial/room/epoch/photo.depth.json";
    let photo = keyframe_request(
        "room",
        "photo",
        false,
        json!([{"task":"vision","revision":"1"}]),
    );
    let exists = json!({"op":"captureExists", "photoId":"photo"});
    assert_eq!(call(&mut db, exists.clone())?, false);
    crate::capture::stage(
        &mut db,
        &serde_json::from_value(photo.clone())?,
        b"original",
    )?;
    assert_eq!(call(&mut db, exists.clone())?, true);
    assert_eq!(
        call(&mut db, json!({"op":"jobs","roomId":"room"}))?,
        json!([])
    );
    assert!(!fixture.0.join("originals/photo.jpg").exists());
    assert!(!fixture.0.join(depth_path).exists());
    let before = fixture.0.join("before-recovery");
    assert!(call(
        &mut db,
        json!({"op":"beginExport","projectId":"P","roomId":"room","staging":before})
    )
    .is_err());
    assert!(!before.exists());
    let mut conflict = photo.clone();
    conflict["sidecars"]["depth"] = json!("different depth");
    assert!(save_capture(&mut db, &conflict).is_err());
    assert!(!fixture.0.join(depth_path).exists());
    drop(db);

    let mut db = fixture.open()?;
    let jobs = call(&mut db, json!({"op":"jobs","roomId":"room"}))?;
    assert_eq!(jobs.as_array().unwrap().len(), 1);
    assert_eq!(Value::Array(save_capture(&mut db, &photo)?), jobs);
    assert!(save_capture(&mut db, &conflict).is_err());
    assert_eq!(call(&mut db, exists.clone())?, true);

    let staging = fixture.0.join("stage.partial");
    let destination = fixture.0.join("delivery.zip");
    let begin = json!({"op":"beginExport","projectId":"P","roomId":"room","staging":staging});
    let snapshot = call(&mut db, begin.clone())?;
    assert_eq!(
        snapshot["rooms"][0]["files"],
        json!(["originals/photo.jpg", depth_path])
    );
    call(
        &mut db,
        json!({"op":"finishExport","staging":staging,"destination":destination,"fixtures":[],
        "reports":{"html":"html","csv":"csv","json":"json","navigation":[]}}),
    )?;
    let mut archive = zip::ZipArchive::new(std::fs::File::open(&destination)?)?;
    let mut saved_depth = String::new();
    use std::io::Read;
    archive
        .by_name(depth_path)?
        .read_to_string(&mut saved_depth)?;
    assert_eq!(saved_depth, CAPTURE_DEPTH);
    assert!(archive.by_name("spatial/room/epoch/room.json").is_err());
    assert!(archive
        .by_name("spatial/room/epoch/photo.room.json")
        .is_err());
    drop(archive);

    save_edit(
        &mut db,
        1,
        &projects,
        json!({"rooms":[{"roomId":"room","photoIds":["photo"]}]}),
    )?;
    assert_eq!(call(&mut db, exists)?, false);
    assert!(!fixture.0.join(depth_path).exists());
    assert!(!fixture.0.join("originals/photo.jpg").exists());
    assert_eq!(call(&mut db, begin)?["rooms"][0]["files"], json!([]));
    Ok(())
}

#[test]
fn roomplan_capture_recovers_after_partial_publication_and_deletes_only_its_files() -> Result<()> {
    use std::fs;
    let fixture = DeletionFixture::new()?;
    let mut db = fixture.open()?;
    let projects = json!([{"id":"P","rooms":[{"id":"room"}]}]);
    save_edit(&mut db, 0, &projects, Value::Null)?;
    let tasks = json!([{"task":"vision","revision":"1"}]);
    let request = keyframe_request("room", "photo", true, tasks.clone());
    let root = &fixture.0;
    let original = "originals/photo.jpg";
    let geometry = "spatial/room/epoch/photo.room.json";
    let depth = "spatial/room/epoch/photo.depth.json";
    let partial = "spatial/room/epoch/.photo.depth.json.partial";
    let shared = "spatial/room/epoch/room.json";
    fixture.write(shared, b"independent geometry")?;

    let mut incomplete = request.clone();
    incomplete["sidecars"]["geometry"] = Value::Null;
    assert!(save_capture(&mut db, &incomplete).is_err());
    assert_eq!(
        call(&mut db, json!({"op":"captureExists","photoId":"photo"}))?,
        false
    );
    for path in [original, geometry, depth] {
        assert!(!root.join(path).exists(), "{path}");
    }

    // Interrupt at the last publication. Neither detection nor an explicit enqueue
    // may register the capture while its required depth file is still missing.
    fs::create_dir(root.join(partial))?;
    assert!(save_capture(&mut db, &request).is_err());
    assert_eq!(fs::read(root.join(original))?, b"original");
    assert_eq!(fs::read_to_string(root.join(geometry))?, CAPTURE_GEOMETRY);
    assert!(!root.join(depth).exists());
    assert!(call(
        &mut db,
        json!({"op":"enqueue","photo":request["photo"],
                                 "task":"vision","revision":"1"})
    )
    .is_err());
    assert_eq!(
        call(&mut db, json!({"op":"jobs","roomId":"room"}))?,
        json!([])
    );
    fs::remove_dir(root.join(partial))?;
    fixture.write(partial, b"interrupted write")?;
    drop(db);

    let mut db = fixture.open()?;
    assert_eq!(fs::read_to_string(root.join(depth))?, CAPTURE_DEPTH);
    assert!(!root.join(partial).exists());
    assert_eq!(
        call(&mut db, json!({"op":"jobs","roomId":"room"}))?
            .as_array()
            .unwrap()
            .len(),
        1
    );
    let staged = keyframe_request("room", "staged", true, tasks);
    let staged_capture = serde_json::from_value(staged)?;
    super::capture::stage(&mut db, &staged_capture, b"staged")?;
    let staged_files = [
        "originals/.staged.partial",
        "spatial/room/epoch/staged.room.json",
        "spatial/room/epoch/.staged.depth.json.partial",
    ];
    for path in staged_files {
        fixture.write(path, b"interrupted publication")?;
    }
    let adjacent_partial = "spatial/room/other-epoch/.staged.depth.json.partial";
    fixture.write(adjacent_partial, b"different epoch")?;
    save_edit(
        &mut db,
        1,
        &projects,
        json!({"rooms":[{"roomId":"room","photoIds":["staged"]}]}),
    )?;
    for path in staged_files {
        assert!(!root.join(path).exists(), "{path}");
    }
    assert_eq!(
        call(&mut db, json!({"op":"captureExists","photoId":"staged"}))?,
        false
    );
    assert_eq!(fs::read(root.join(adjacent_partial))?, b"different epoch");
    assert_eq!(fs::read(root.join(shared))?, b"independent geometry");
    assert_eq!(fs::read_to_string(root.join(depth))?, CAPTURE_DEPTH);
    assert_eq!(fs::read_to_string(root.join(geometry))?, CAPTURE_GEOMETRY);
    assert_eq!(fs::read(root.join(original))?, b"original");
    Ok(())
}

#[test]
fn photo_removal_is_transactional_and_preserves_surviving_evidence() -> Result<()> {
    let fixture = DeletionFixture::new()?;
    let mut db = fixture.open()?;
    let before =
        json!([{"id":"P","rooms":[{"id":"room","parts":["copy","survivor"]},{"id":"elsewhere"}]}]);
    let after = json!([{"id":"P","rooms":[{"id":"room","parts":["survivor"]},{"id":"elsewhere"}]}]);
    save_edit(&mut db, 0, &before, Value::Null)?;
    let tasks = json!([{"task":"vision","revision":"1"}]);
    let mut photo = capture_request("room", "first", None, tasks.clone());
    let frame = json!({"epochID":"epoch","geometryPath":"spatial/room/epoch/room.json",
                       "depthPath":"spatial/room/epoch/first.depth.json"});
    photo["photo"]["metadata"] = json!({"schema":"field-photo/1","json":json!({"spatial":{
        "schema":"arkit-keyframe/1","json":frame.to_string()}}).to_string()});
    save_capture(&mut db, &photo)?;
    save_capture(
        &mut db,
        &capture_request("room", "second", None, tasks.clone()),
    )?;
    save_capture(
        &mut db,
        &capture_request("elsewhere", "foreign", None, tasks),
    )?;
    complete_next(&mut db, "vision", &json!({"schema":"old","json":"[]"}))?;
    for name in [
        "room.json",
        "first.room.json",
        "first.depth.json",
        "second.depth.json",
    ] {
        fixture.write(&format!("spatial/room/epoch/{name}"), name.as_bytes())?;
    }
    let delete = json!({"rooms":[{"roomId":"room","photoIds":["first","foreign"]}]});
    assert!(save_edit(&mut db, 0, &after, delete.clone()).is_err());
    // Simulate the final catalogue write failing after evidence and unlink intents were prepared.
    db.execute_batch("CREATE TRIGGER broken BEFORE UPDATE ON catalogue BEGIN SELECT RAISE(FAIL,'disk failure'); END;")?;
    assert!(save_edit(&mut db, 1, &after, delete.clone()).is_err());
    assert_eq!(
        call(&mut db, json!({"op":"loadCatalogue"}))?["projects"],
        before
    );
    assert_eq!(
        db.query_row("SELECT count(*) FROM pending_removals", [], |r| r
            .get::<_, usize>(0))?,
        0
    );
    assert_eq!(
        std::fs::read(fixture.0.join("originals/first.jpg"))?,
        b"original"
    );
    assert_eq!(
        call(&mut db, json!({"op":"observations","roomId":"room"}))?
            .as_array()
            .unwrap()
            .len(),
        1
    );
    db.execute_batch("DROP TRIGGER broken")?;
    assert_eq!(save_edit(&mut db, 1, &after, delete)?, 2);
    drop(db);
    let mut db = fixture.open()?;
    assert_eq!(
        call(&mut db, json!({"op":"loadCatalogue"}))?["projects"],
        after
    );
    for file in [
        "originals/first.jpg",
        "spatial/room/epoch/first.room.json",
        "spatial/room/epoch/first.depth.json",
    ] {
        assert!(!fixture.0.join(file).exists(), "{file}");
    }
    for file in [
        "originals/second.jpg",
        "originals/foreign.jpg",
        "spatial/room/epoch/room.json",
        "spatial/room/epoch/second.depth.json",
    ] {
        assert!(fixture.0.join(file).is_file(), "{file}");
    }
    let jobs = call(&mut db, json!({"op":"jobs","roomId":"room"}))?;
    assert_eq!(jobs.as_array().unwrap().len(), 1);
    assert_eq!(jobs[0]["photo"]["photoId"], "second");
    assert_eq!(
        call(&mut db, json!({"op":"observations","roomId":"room"}))?,
        json!([])
    );
    Ok(())
}

#[test]
fn part_removal_filters_exactly_the_selected_sources_and_detection_jobs() -> Result<()> {
    let fixture = DeletionFixture::new()?;
    let mut db = fixture.open()?;
    let projects = json!([{"id":"p","rooms":[{"id":"r"},{"id":"s"}]}]);
    save_edit(&mut db, 0, &projects, Value::Null)?;
    let crop = |source: &str| {
        json!({"task":"segment.visible-surface","revision":"1","input":{
        "schema":"surface-crop/1","json":json!({"sourceID":source,"crop":{"x":14}}).to_string()}})
    };
    let wall = capture_request(
        "r",
        "wall",
        None,
        json!([
            {"task":"detect.building-parts","revision":"1"},
            {"task":"detect.building-parts","revision":"2"},crop("F-001"),crop("F-002")
        ]),
    );
    let jobs = save_capture(&mut db, &wall)?;
    let keep_box = json!({"index":27,"name":"door","unrecognizedField":["keep",42]});
    let boxes = json!({"schema":"building-part-boxes/1","json":json!([
        {"index":8,"name":"window"},keep_box
    ]).to_string()});
    let mut precise = boxes.clone();
    let sibling_json = r#"{"index":27, "precise":0.12345678901234567890123456789, "name":"door", "unrecognizedField":["keep",42]}"#;
    precise["json"] = json!(format!(r#"[{{"index":8,"name":"window"}},{sibling_json}]"#));
    let first = complete_next(&mut db, "detect.building-parts", &precise)?;
    let second = complete_next(&mut db, "detect.building-parts", &boxes)?;
    complete_next(
        &mut db,
        "segment.visible-surface",
        &json!({"sourceID":"F-001"}),
    )?;
    let other_surface = complete_next(
        &mut db,
        "segment.visible-surface",
        &json!({"sourceID":"F-002"}),
    )?;
    let ocr = json!([{"task":"ocr","revision":"1"}]);
    save_capture(
        &mut db,
        &capture_request("r", "detail", Some("alias"), ocr.clone()),
    )?;
    save_capture(
        &mut db,
        &capture_request("r", "sibling", Some("F-002"), ocr.clone()),
    )?;
    save_capture(&mut db, &capture_request("s", "other", Some("F-001"), ocr))?;
    complete_next(&mut db, "ocr", &json!({"lines":["gone"]}))?;
    let foreign_jobs = call(&mut db, json!({"op":"jobs","roomId":"s"}))?;
    let scope = json!({"rooms":[{"roomId":"r","sourceIds":["F-001","alias"], "detections":[
        {"photoId":"wall","jobId":first["job"]["id"],"index":8},
        {"photoId":"unrelated","jobId":second["job"]["id"],"index":27}]}]});
    save_edit(&mut db, 1, &projects, scope)?;
    drop(db);
    let mut db = fixture.open()?;
    let kept = call(&mut db, json!({"op":"observations","roomId":"r"}))?;
    assert_eq!(kept.as_array().unwrap().len(), 3);
    assert_eq!(kept[0]["result"]["json"], format!("[{sibling_json}]"));
    assert_eq!(kept[1], second);
    assert_eq!(kept[2], other_surface);
    let duplicate = call(
        &mut db,
        json!({"op":"complete","id":jobs[0]["id"],"attempt":1,"result":boxes}),
    )?;
    assert_eq!(duplicate, kept[0]);
    let remaining = call(&mut db, json!({"op":"jobs","roomId":"r"}))?;
    assert_eq!(remaining.as_array().unwrap().len(), 4);
    assert_eq!(remaining[3]["photo"]["photoId"], "sibling");
    assert!(!fixture.0.join("originals/detail.jpg").exists());
    for name in ["wall", "sibling", "other"] {
        assert_eq!(
            std::fs::read(fixture.0.join(format!("originals/{name}.jpg")))?,
            b"original"
        );
    }
    assert_eq!(
        call(&mut db, json!({"op":"jobs","roomId":"s"}))?,
        foreign_jobs
    );
    Ok(())
}

#[test]
fn deleting_project_rooms_removes_pending_captures_and_late_claims_cannot_repopulate_them(
) -> Result<()> {
    let fixture = DeletionFixture::new()?;
    let mut db = fixture.open()?;
    let survivor = json!({"id":"keep","rooms":[{"id":"elsewhere"}]});
    let projects = json!([{"id":"gone","rooms":[{"id":"a"},{"id":"b"}]}, survivor]);
    save_edit(&mut db, 0, &projects, Value::Null)?;
    let task = json!([{"task":"work","revision":"1"}]);
    let original = capture_request("a", "live", None, task.clone());
    save_capture(&mut db, &original)?;
    let running = call(&mut db, json!({"op":"claim","task":"work"}))?;
    assert_eq!(running["state"], "running");
    for (room, photo) in [("b", "staged"), ("elsewhere", "unrelated")] {
        let capture = serde_json::from_value(keyframe_request(room, photo, true, task.clone()))?;
        super::capture::stage(&mut db, &capture, b"staged")?;
        super::capture::publish(&db, &capture, b"staged")?;
        fixture.write(&format!("spatial/{room}/epoch/room.json"), b"geometry")?;
    }
    fixture.write("originals/.staged.partial", b"interrupted")?;
    fixture.write(
        "spatial/b/epoch/.staged.depth.json.partial",
        b"interrupted depth",
    )?;
    fixture.write("spatial/a/e/unknown-frame.depth.json", b"orphaned keyframe")?;
    fixture.write("fixture.jpg", b"bundled")?;
    assert_eq!(
        save_edit(&mut db, 1, &json!([survivor]), json!({"roomIds":["a","b"]}))?,
        2
    );
    drop(db);
    let mut db = fixture.open()?;
    assert_eq!(
        call(&mut db, json!({"op":"loadCatalogue"}))?["projects"],
        json!([survivor])
    );
    assert_eq!(
        db.query_row("SELECT count(*) FROM incoming", [], |r| r
            .get::<_, usize>(0))?,
        0
    );
    assert_eq!(
        db.query_row(
            "SELECT count(*) FROM photos WHERE room IN ('a','b')",
            [],
            |r| r.get::<_, usize>(0)
        )?,
        0
    );
    for name in ["live.jpg", "staged.jpg", ".staged.partial"] {
        assert!(!fixture.0.join("originals").join(name).exists());
    }
    for room in ["a", "b"] {
        assert!(!fixture.0.join("spatial").join(room).exists());
    }
    assert_eq!(
        std::fs::read(fixture.0.join("spatial/elsewhere/epoch/room.json"))?,
        b"geometry"
    );
    assert_eq!(std::fs::read(fixture.0.join("fixture.jpg"))?, b"bundled");
    assert_eq!(
        std::fs::read(fixture.0.join("originals/unrelated.jpg"))?,
        b"staged"
    );
    assert_eq!(
        std::fs::read_to_string(
            fixture
                .0
                .join("spatial/elsewhere/epoch/unrelated.depth.json")
        )?,
        CAPTURE_DEPTH
    );
    // A user can reuse a display name, original ID or even the same room ID without reviving an old claim.
    save_edit(&mut db, 2, &projects, Value::Null)?;
    save_capture(&mut db, &original)?;
    let other = complete_next(&mut db, "work", &json!("elsewhere"))?;
    assert_eq!(other["job"]["photo"]["photoId"], "unrelated");
    let new = call(&mut db, json!({"op":"claim","task":"work"}))?;
    assert_eq!(new["photo"]["photoId"], "live");
    assert!(new["id"].as_i64() > running["id"].as_i64());
    assert_eq!(new["attempt"], running["attempt"]);
    assert!(call(
        &mut db,
        json!({"op":"complete","id":running["id"],"attempt":1,"result":"old"})
    )
    .is_err());
    assert!(call(
        &mut db,
        json!({"op":"fail","id":running["id"],"attempt":1,"error":"old"})
    )
    .is_err());
    assert_eq!(
        call(&mut db, json!({"op":"jobs","roomId":"a"}))?[0]["state"],
        "running"
    );
    assert_eq!(
        db.query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get::<_, usize>(0)
        })?,
        0
    );
    Ok(())
}

#[cfg(unix)]
#[test]
fn deferred_unlink_never_crosses_a_symlink_and_replays_on_open() -> Result<()> {
    use std::{fs, os::unix::fs::symlink};
    let fixture = DeletionFixture::new()?;
    let outside = DeletionFixture::new()?;
    let mut db = fixture.open()?;
    let projects = json!([{"id":"p","rooms":[{"id":"r"}]}]);
    save_edit(&mut db, 0, &projects, Value::Null)?;
    let photo = capture_request("r", "one", None, json!([{"task":"ocr","revision":"1"}]));
    save_capture(&mut db, &photo)?;
    outside.write("one.jpg", b"external original")?;
    let originals = fixture.0.join("originals");
    let parked = fixture.0.join("parked");
    fs::rename(&originals, &parked)?;
    symlink(&outside.0, &originals)?;
    let delete = json!({"rooms":[{"roomId":"r","photoIds":["one"]}]});
    assert_eq!(save_edit(&mut db, 1, &projects, delete)?, 2);
    assert_eq!(
        db.query_row("SELECT count(*) FROM pending_removals", [], |r| r
            .get::<_, usize>(0))?,
        1
    );
    assert!(save_capture(&mut db, &photo).is_err());
    assert_eq!(fs::read(outside.0.join("one.jpg"))?, b"external original");
    drop(db);
    fs::remove_file(&originals)?;
    fs::rename(parked, &originals)?;
    let mut db = fixture.open()?;
    assert!(!originals.join("one.jpg").exists());
    assert_eq!(
        db.query_row("SELECT count(*) FROM pending_removals", [], |r| r
            .get::<_, usize>(0))?,
        0
    );
    save_capture(&mut db, &photo)?;
    drop(db);
    let _db = fixture.open()?;
    assert_eq!(fs::read(originals.join("one.jpg"))?, b"original");
    assert_eq!(fs::read(outside.0.join("one.jpg"))?, b"external original");
    Ok(())
}

#[test]
fn staged_and_published_surface_only_photos_follow_remaining_owners_on_reopen() -> Result<()> {
    let fixture = DeletionFixture::new()?;
    let mut db = fixture.open()?;
    let projects =
        json!([{"id":"p","rooms":[{"id":"r","parts":[{"photo":"originals/shared.jpg"}]}]}]);
    save_edit(&mut db, 0, &projects, Value::Null)?;
    let crop = |source: &str| {
        json!({"task":"segment.visible-surface","revision":"1","input":{
        "schema":"surface-crop/1","json":json!({"sourceID":source}).to_string()}})
    };
    for photo in ["shared", "staged-only", "two-crops"] {
        let tasks = if photo == "two-crops" {
            json!([crop("F-001"), crop("F-002")])
        } else {
            json!([crop("F-001")])
        };
        let request = serde_json::from_value(keyframe_request("r", photo, true, tasks))?;
        super::capture::stage(&mut db, &request, b"staged")?;
        if photo == "staged-only" {
            super::capture::publish(&db, &request, b"staged")?;
        }
    }
    save_capture(
        &mut db,
        &capture_request("r", "surface-only", None, json!([crop("F-001")])),
    )?;
    save_edit(
        &mut db,
        1,
        &projects,
        json!({"rooms":[{"roomId":"r","sourceIds":["F-001"]}]}),
    )?;
    drop(db);
    let mut db = fixture.open()?;
    assert_eq!(
        db.query_row("SELECT count(*) FROM incoming", [], |r| r
            .get::<_, usize>(0))?,
        0
    );
    let retained = db
        .prepare("SELECT id FROM photos ORDER BY id")?
        .query_map([], |r| r.get(0))?
        .collect::<rusqlite::Result<Vec<String>>>()?;
    assert_eq!(retained, ["shared", "two-crops"]);
    assert!(!fixture.0.join("originals/staged-only.jpg").exists());
    assert!(!fixture
        .0
        .join("spatial/r/epoch/staged-only.depth.json")
        .exists());
    assert!(!fixture.0.join("originals/surface-only.jpg").exists());
    assert_eq!(
        std::fs::read(fixture.0.join("originals/shared.jpg"))?,
        b"staged"
    );
    assert_eq!(
        std::fs::read(fixture.0.join("originals/two-crops.jpg"))?,
        b"staged"
    );
    for photo in ["shared", "two-crops"] {
        assert_eq!(
            std::fs::read_to_string(fixture.0.join(format!("spatial/r/epoch/{photo}.room.json")))?,
            CAPTURE_GEOMETRY
        );
        assert_eq!(
            std::fs::read_to_string(
                fixture
                    .0
                    .join(format!("spatial/r/epoch/{photo}.depth.json"))
            )?,
            CAPTURE_DEPTH
        );
    }
    let jobs = call(&mut db, json!({"op":"jobs","roomId":"r"}))?;
    assert_eq!(jobs.as_array().unwrap().len(), 1);
    assert_eq!(jobs[0]["photo"]["photoId"], "two-crops");
    assert_eq!(
        serde_json::from_str::<Value>(jobs[0]["input"]["json"].as_str().unwrap())?["sourceID"],
        "F-002"
    );
    Ok(())
}

#[test]
fn guarded_capture_rejects_an_outdated_destination_before_publishing_bytes() -> Result<()> {
    use std::{
        ffi::{CStr, CString},
        ptr,
    };
    let fixture = DeletionFixture::new()?;
    {
        let mut db = fixture.open()?;
        save_edit(
            &mut db,
            0,
            &json!([{"id":"p","rooms":[{"id":"r"}]}]),
            Value::Null,
        )?;
        save_edit(&mut db, 1, &json!([]), json!({"roomIds":["r"]}))?;
    }
    let path = CString::new(fixture.0.join("catalogue.sqlite").to_str().unwrap())?;
    let mut request =
        keyframe_request("r", "late", true, json!([{"task":"vision","revision":"1"}]));
    request["expectedRevision"] = json!(1);
    let request = CString::new(request.to_string())?;
    // Exercise the same JSON contract and mutex as the native bridge.
    unsafe {
        let mut err = ptr::null_mut();
        let motor = super::unbuilt_open(path.as_ptr(), &mut err);
        assert!(!motor.is_null());
        let reply = super::unbuilt_capture(motor, request.as_ptr(), b"photo".as_ptr(), 5, &mut err);
        assert!(reply.is_null());
        assert!(!err.is_null());
        assert!(CStr::from_ptr(err).to_str()?.contains("Catalogue changed"));
        super::unbuilt_free(err);
        super::unbuilt_close(motor);
    }
    let db = fixture.open()?;
    assert_eq!(
        db.query_row("SELECT count(*) FROM incoming", [], |r| r
            .get::<_, usize>(0))?,
        0
    );
    assert!(!fixture.0.join("originals/late.jpg").exists());
    assert!(!fixture.0.join("spatial/r/epoch").exists());
    Ok(())
}
