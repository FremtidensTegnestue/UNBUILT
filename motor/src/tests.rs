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
        let request = json!({"photo":photo,"tasks":[{"task":"ocr","revision":"1"},{"task":"detection","revision":"1"}]});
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
    fs::remove_dir(&partial)?;
    let mut db = open(db_path)?;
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
