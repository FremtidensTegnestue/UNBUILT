# UNBUILT til iPhone

Appen kræver Xcode, en iPhone med iOS 17 eller nyere (eller en tilsvarende simulator) og Rust installeret med rustup. På en Mac med Apple Silicon kan du installere Rust-målene med denne kommando.

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
```

På en Intel-Mac bruger simulatoren `x86_64-apple-ios`. Åbn [UNBUILT.xcodeproj](UNBUILT.xcodeproj), vælg **UNBUILT** og en iPhone-simulator, og tryk **Run**. Xcode bygger Rust-motoren fra [motor/](../motor) med Cargo og linker mod platformens SQLite. Projektets `Cargo.lock` fastlægger afhængighederne. Første build kræver adgang til de Cargo-pakker, som ikke allerede er hentet. Ved ændringer af projektstrukturen kan projektet gendannes med `xcodegen generate` fra denne mappe.

## Lokalt katalog og fotojob

`FieldBook` bruger én `LocalMotor` for det åbne katalog. Appen læser eksisterende projekter og billedpakkevalg fra UserDefaults ved første initialisering og gemmer dem i en SQLite-transaktion. Originale indstillinger bevares. Senere starter går direkte til SQLite. Ændringer vises først i kataloget, når transaktionen er gennemført. Stier til fotos er relative til feltbogens mappe i Application Support. UI-test og SwiftUI-preview bruger egne lagre.

- Brug `captureOriginal(_:photoID:roomID:partID:fileExtension:contentType:metadata:tasks:)` til nye originaler. Giv hvert foto et UUID ved optagelsen, behold originalens filendelse og UTType, og send de uændrede bytes. Motoren gemmer først bytes og registrering samlet i SQLite. Derefter skriver den originalfilen atomisk og registrerer foto og alle opgaver i én transaktion. Ved næste åbning færdiggør motoren en afbrudt overdragelse. Gentagelse med samme identitet, bytes og opgaver returnerer de eksisterende job. En konflikt giver en fejl.
- `MotorPayload(schema:value:)` gemmer versionsmærkede `Codable`-data. Optagelsen kan vedlægge kilde, kamerastilling, intrinsics og reference til rumgeometri. Hver opgave har eget navn og egen revision. Brug `enqueue(_:task:revision:)` til en yderligere analyse af en eksisterende original.
- Hent ét ventende job med `claim(task:)`. `assetURL(for: job.photo.assetPath)` finder originalen. Aflevér OCR-linjer, detektioner eller anden dokumentation med `complete(_:result:)`. Gemte resultater bevarer foto, rum, delreference, opgave og revision. Den første gennemførte aflevering vinder også ved gentagen levering. `fail(_:error:)` gemmer en fejl til visning, `retry(_:)` sætter jobbet tilbage i køen. Ved genstart sættes afbrudte, kørende job tilbage i køen. Hvert nyt forsøg får et nyt forsøgsnummer.
- `jobs(roomID:)` viser lokal status. `observations(roomID:)` genlæser afsluttede resultater med stabilt job-ID, også efter genstart. Brug `result.decode(_:)` til den type, som resultatets skema betegner.

Rust-testene køres fra repo-roden med `cargo test --locked --manifest-path motor/Cargo.toml`. **Product → Test** i Xcode kører også Swift-test af C-broen, dataoverførsel fra den tidligere version og feltbesøgets eksisterende UI-forløb.

## Prøv et feltbesøg

1. På startsiden **UNBUILT by Fremtidens Tegnestue** vælger du **Åbn projekter → Skovvang Skole → Genoptag rum → Gennemgå rum**. Åbn radiatoren ved døren for at rette oplysninger eller zoome ind på vægfotoet.
2. Brug **…** i rumgennemgangen til **Mulig dublet** eller **Ret fælles type**. Ændringer kan fortrydes i samme rum. **Tag nærfoto** åbner den simulerede mærkeplade.
3. Vælg **Del rumoversigt → Klargør ZIP → Del fil**. Den lokale ZIP indeholder en læsbar HTML-oversigt, CSV, JSON og tilknyttede JPEG-fotos. Den kan gemmes med iOS-delingsarket.
4. Vælg **Start rum** ved et projekt for at begynde i et tomt rum. Brug **Tilføj del**, eller vælg **Registrér eksempel** for at prøve den samme rundgang med to radiatorer. Tryk på rumnavnet i kameraet for at omdøbe rummet.
5. Under **Søg i dele** kan du prøve **radiator ved døren** eller **hvide døre over 80 cm**. Prøvedørene i Sløjd har bredder på 79, 80 og 81 cm samt én ukendt bredde.

Alle registreringer gemmes på enheden. Kamera, mærkeplade, forslag og offlineklargøring er simuleret med lokale eksempeldata. Skoleinteriøret på startsiden er et AI-genereret illustrationsfoto. Feltbogens dokumentationsbilleder er beskåret fra [skærmmockupperne](../mockups/skaerme). Tastaturet bruges til noter og kan anvende telefonens diktering. Den eneste eksterne destination er tegnestuens link under **Om**.

UI-testene kan køres med **Product → Test**. UI-testene bruger et separat lokalt datalager og gendanner egne eksempler ved teststart.
