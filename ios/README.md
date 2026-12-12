# UNBUILT til iPhone

Appen kræver Xcode, en iPhone med iOS 17 eller nyere (eller en tilsvarende simulator) og Rust installeret med rustup. På en Mac med Apple Silicon kan du installere Rust-målene med denne kommando.

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
```

På en Intel-Mac bruger simulatoren `x86_64-apple-ios`. Kør `scripts/local-build run` fra repo-roden med en installeret iOS-runtime, der understøtter iPhone 17. Xcode bygger Rust-motoren fra [motor/](../motor) med Cargo og linker mod platformens SQLite. Projektets `Cargo.lock` fastlægger afhængighederne. Første build kræver adgang til de Cargo-pakker, som ikke allerede er hentet. Ved ændringer af projektstrukturen kan projektet gendannes med `xcodegen generate` fra denne mappe.

## Diskplads til lokal udvikling

Kør følgende fra repo-roden. Første kørsel opretter APFS-diskbilleder efter behov under `~/Library/Application Support/UNBUILT/DiskBudget`. Alle projektets worktrees deler et diskbillede på **8 GiB til byggefiler og midlertidige filer** og et på **8 GiB til simulatorens enheder og deres logfiler**. Hver checkout har sit eget byggekatalog. Diskbillederne vokser med indholdet. En fuld disk giver en skrivefejl.

| Opgave | Kommando |
| --- | --- |
| Se forbrug og fri plads | `scripts/local-build status` |
| Byg til simulator | `scripts/local-build build` |
| Start appen på projektets simulator | `scripts/local-build run` |
| Kør Rust-test | `scripts/local-build cargo-test` |
| Kør Swift- og UI-test | `scripts/local-build test` |
| Vælg en testklasse | `scripts/local-build test --only UNBUILTTests/LocalMotorTests` |
| Ryd appens Core ML-cache på simulatoren | `scripts/local-build clean-coreml-cache` |
| Byg signeret Release til iPhone | `scripts/local-build device-build "$PHONE_UDID" "$SIGNING_TEAM"` |
| Sluk projektets simulator | `scripts/local-build shutdown` |
| Slet projektets simulator med apps og data | `scripts/local-build delete-simulator` |
| Åbn en shell til midlertidigt arbejde | `scripts/local-build shell` |

Shellen bruger `$TMPDIR` på byggedisken. Brug `mktemp -d "${TMPDIR%/}/job.XXXXXX"` til en ny arbejdsmappe. `exit` afslutter shellen. Sandkassen forhindrer direkte skrivning til f.eks. `/tmp`, Downloads og kildekoden. Gem ønskede resultater fra den almindelige shell efter kørslen. Xcode bruger diskbilledet til DerivedData, Rust-arkiver, modulcacher og `.xcresult`. Test bruger projektets private enhedssæt og én simulator ad gangen. Appen kan læses og redigeres i Xcode. Start builds og test med kommandoerne i tabellen.

`test` forsøger at rydde UNBUILTs gendannelige Core ML-cache på projektets simulator før og efter testen, også ved fejl. Fotos og databaser bevares. Hvis appen, en test eller et Xcode-build kører, eller cachen er i brug, udsættes oprydningen med en advarsel. Testresultatet ændres ikke. Kør `scripts/local-build clean-coreml-cache` igen, når alt er afsluttet. Kommandoen afviser at rydde en optaget cache.

Simulatorens installerede iOS-runtime, SDK’er og Rust-værktøjskæder er fælles systeminstallationer. De to grænser gælder for projektets arbejdsvolumener. Xcode og Apple-hjælpeprocesser kan desuden bruge macOS’ fælles midlertidige katalog til interne filer. Cargo får efter første opsætning et link fra en ledig `motor/target` til byggedisken. En eksisterende mappe bevares. Andre terminaler og programmer har deres normale adgang til Mac’en. Xcode kan skrive lidt metadata, før en direkte GUI-kørsel når projektets kontrol.

For at frigøre plads kan du slette færdige jobs i byggediskens `tmp` eller gamle resultater i `worktrees/<checkout>/DerivedData/Logs/Runs`. De enkelte mapper er synlige på stien vist af `status`. Efter alle job er afsluttet kan du afmontere en disk med `hdiutil detach "/Volumes/UNBUILT-Build-$(id -u)"` og frigive tom plads på værtsdisken med `hdiutil compact "$HOME/Library/Application Support/UNBUILT/DiskBudget/Build.sparseimage"`. Samme fremgangsmåde gælder for `Simulator` efter `shutdown`. Næste kørsel monterer diskene igen.

## Lokalt katalog og fotojob

`FieldBook` bruger én `LocalMotor` for det åbne katalog. Appen læser eksisterende projekter og billedpakkevalg fra UserDefaults ved første initialisering og gemmer dem i en SQLite-transaktion. Originale indstillinger bevares. Senere starter går direkte til SQLite. Ændringer vises først i kataloget, når transaktionen er gennemført. Stier til fotos er relative til feltbogens mappe i Application Support. UI-test og SwiftUI-preview bruger egne lagre.

- Brug `captureOriginal` til nye originaler. Giv hvert foto et UUID ved optagelsen, behold originalens filendelse og UTType, og send de uændrede bytes sammen med eventuel dybde og rumgeometri fra optagelsen. Motoren gemmer først originalen, optagelsens rumdata og registreringen samlet i SQLite. Den publicerer filerne atomisk én ad gangen og registrerer foto og alle opgaver i én transaktion, når filerne er gemt. Ved næste åbning færdiggør motoren en afbrudt optagelse. Gentagelse med samme identitet, bytes og opgaver returnerer de eksisterende job. En konflikt giver en fejl.
- `MotorPayload(schema:value:)` gemmer versionsmærkede `Codable`-data. Optagelsen kan vedlægge kilde, kamerastilling, intrinsics og reference til rumgeometri. Hver opgave har eget navn og egen revision. Brug `enqueue(_:task:revision:input:)` til en yderligere analyse af en eksisterende original. Et versionsmærket input indgår i jobbets identitet, så to udsnit af samme foto kan undersøges hver for sig.
- Hent ét ventende job med `claim(task:)`. `assetURL(for: job.photo.assetPath)` finder originalen. Aflevér OCR-linjer, detektioner eller anden dokumentation med `complete(_:result:)`. Gemte resultater bevarer foto, rum, delreference, opgave og revision. Den første gennemførte aflevering vinder også ved gentagen levering. `fail(_:error:)` gemmer en fejl til visning, `retry(_:)` sætter jobbet tilbage i køen. Ved genstart sættes afbrudte, kørende job tilbage i køen. Hvert nyt forsøg får et nyt forsøgsnummer.
- `jobs(roomID:)` viser lokal status. `observations(roomID:)` genlæser afsluttede resultater med stabilt job-ID, også efter genstart. Brug `result.decode(_:)` til den type, som resultatets skema betegner.

Rust-testene køres fra repo-roden med `scripts/local-build cargo-test`. `scripts/local-build test` kører også Swift-test af C-broen, dataoverførsel fra den tidligere version og feltbesøgets eksisterende UI-forløb.

## Prøv med dine egne fotos

1. Åbn eller opret et projekt, og vælg **Nyt rum med foto**. På en iPhone med kameraadgang åbner søgeren direkte. Tryk **Tag foto** for at gemme ét vægfoto i det nye rum. Uden kamera eller tilladelse kan du bruge **Vælg foto** fra Fotos eller mappeknappen for at åbne Filer. Under **Rumfotos** kan du se fundene fra seneste foto. Tryk på rækken for at åbne originalerne eller prøve en afbrudt analyse igen. Fotos uden fund gemmes også.
2. Vælg **Gennemgå rum**. For hvert fund viser listen den beskårne del af billedet. Tryk på delen for at rette oplysninger eller åbne det fulde vægfoto. Dobbelttryk eller knib for at zoome. **Tilføj del** opretter en manuel registrering, som kan knyttes til et vægfoto.
3. Vælg **… → Tag nærfoto** på en bygningsdel. Vælg et billede af mærkepladen, kontrollér det, og tryk **Brug foto**. Apple Vision læser teksten. **Brug tekstforslag** kopierer teksten til det bekræftede mærkepladefelt. Billedet, det oprindelige tekstforslag og registrantens rettelser bevares hver for sig.
4. Åbn en del, og vælg **Undersøg overflade**. Vælg eventuelt et andet kildefoto. Tryk på den synlige overflade for at flytte kvadratet, og vælg **Analysér udsnit**. DMS46 viser op til tre forslag med deres andel af udsnittets pixel. På en detekteret del holder appen kvadratet inden for den stiplede detektionsboks. På et nærfoto eller et manuelt tilknyttet foto kan du placere det overalt. Bekræft det øverste forslag, skriv din egen angivelse, eller vælg **Angiv som ukendt**. Du kan også angive et synligt materiale under **Ret**, selv uden foto.
5. **Offlineklargøring** kontrollerer billedpakken på enheden. Her vælger du også modeller og bygningsdele til fotokameraets og rumscannerens søgere. Fotos fra iCloud skal være hentet til telefonen for at kunne importeres offline. Billedanalysen og kataloget kører lokalt.

Når flere fund deler plads i søgeren, åbner **Alle fund** en liste med danske typer og antal fra det øjeblik, du trykkede. Luk listen for at se det aktuelle motiv igen. Listen er tilgængelig i både fotokameraet og LiDAR-scanneren.

I rummets fotokamera og i LiDAR-scanneren viser **hurtig genkendelse** de første bygningsdele med danske navne og gennemsigtige masker. Hold sigtet roligt et øjeblik. **Supplerende genkendelse** kan så vise flere dele med stiplet boks og dansk navn, eksempelvis et dørgreb. Når du vender kameraet væk, forsvinder de gamle forslag.

**Vis billedforslag** er slået til fra start og husker samme valg i begge søgere. Du kan udløse kameraet med det samme, også når forslagene er skjult. **Tag foto** i fotokameraet og **Tag billede** i LiDAR-scanneren gemmer én original til analyse i feltbogen. **Tag nærfoto** bruger mærkepladens tekstlæsning.

I rummets almindelige fotosøger kan en iPhone med LiDAR anslå radiatorens bredde og højde på et enkelt foto. Vis hele fronten nogenlunde forfra. Når dybden rækker, vises et omtrentligt mål i centimeter. Du kan tage billedet med målet åbent, hvis søgeren mangler en kant eller dybde. Delkortet og ZIP-filen viser fotoets eget estimat med dets kilde. Brug målebånd eller laser, når bredden skal kontrolleres. Estimatet bevares sammen med fotoet.

**Skovvang Skole** og **Registrér eksempel** viser fortsat prøvekataloget. Her kan du afprøve dubletter, fælles type, søgning og deling. Skoleinteriøret på startsiden er et AI-genereret illustrationsfoto. Prøvekatalogets dokumentationsbilleder stammer fra [skærmmockupperne](../mockups/skaerme).

### Find flere dele på et rumfoto

Åbn det gemte vægfoto under **Rumfotos** eller på en registrering, og vælg **Find flere dele**. På en iPhone med iOS 27 og Apple Intelligences lokale billedmodel får du forslag til synlige bygningsdele og inventar ud over kameraets faste typer. Hvert forslag har et dansk navn og en placering på billedet. Tryk **Bekræft** på den del, du kan genkende. Registreringen og dens delpas i ZIP-pakken knytter forslaget og din bekræftelse til originalfotoet.

Vælg **Tilføj del manuelt** for at skrive dit eget navn og din egen type på samme foto. Den mulighed findes også på ældre iPhones, og når den lokale model er slået fra eller endnu ikke er klar.

### Scan med LiDAR

Åbn et igangværende rum på en iPhone med LiDAR og vælg **Scan rum med LiDAR**. Giv kameraadgang, ret telefonen mod en oplyst væg med tydelige detaljer og bevæg den langsomt. RoomPlans kameravisning tegner de registrerede konturer på vægge og åbninger og viser rummodellen undervejs. Når sporingen er stabil, kan du trykke på **Tag billede**. Hvert tryk på den aktive knap gemmer ét foto af det aktuelle motiv sammen med kameraets placering. Du kan også gennemføre hele opmålingen uden at tage fotos.

**Afslut scanning** venter på, at et igangværende foto bliver gemt, og gemmer derefter RoomPlans færdige opmåling i samme scanning. Appen åbner rummet igen, når opmålingen er gemt. Ved fejl, afbrydelse eller timeout bevarer appen de allerede gemte flader. Vælg **Tilbage til rummet** for at arbejde videre med dem eller **Start scanning igen** for at åbne kameraet i samme rum. Hver start har sit eget koordinatsystem.

**Vis billedforslag** er slået til fra start. Kameraet viser op til seks genkendte bygningsdele med danske navne og en gennemsigtig farve over hver dels omrids. Ved manglende maskedata vises en stiplet ramme. Forslagene følger dit sigte og forsvinder, når du går videre eller vender telefonen. VoiceOver kan læse de aktuelle forslag ved fokus. Kontakten husker dit valg til næste scanning. Når du skjuler forslagene, fortsætter RoomPlans opmåling, og du kan stadig bruge **Tag billede**. Feltbogen opretter billedobservationer fra de gemte originaler. Du vælger fortsat selv mærkepladen til tekstlæsning og fotoudsnittet til overfladeanalyse.

RoomPlan foreslår døre og vinduer med estimeret bredde. Vælg målemetode i delens redigering, når du har kontrolleret bredden. På telefoner uden LiDAR og i simulatoren kan rummet stadig registreres med fotos og manuelle dele.

Ret kameraet mod radiatorens front. Når hele fronten er i søgeren, og LiDAR kan måle den, viser billedforslaget en omtrentlig bredde × højde i centimeter. Hvis en kant er uden for søgeren, vises **Få hele radiatoren med**. Tag gerne billedet, selv om et mål mangler. Feltbogen beregner fotoets eget estimat fra originalen og dens dybdekort. På delens kort åbner **LiDAR-estimat** det tilhørende foto. Du kan erstatte den estimerede bredde med et kontrolmål og beholde fotoets oprindelige mål som dokumentation.

Åbn **Tjekliste** i scanneren for at se næste manglende punkt. **Vis kun mangler** skjuler dokumenterede dele i listen og deres statusmarkeringer i søgeren. Ved sikkert genfund følger status samme del i den sporede scanning. En ny scanning bruger sin egen sporing. Afklar mulige dubletter i **Gennemgå rum**.

### Fotodata til rumregistrering og eksport

`FieldBook.ingest(_:photoID:projectID:roomID:partID:fileExtension:metadata:depthSidecar:)` tager originale billedbytes, en stabil optagelsesidentitet og eventuelt dybdedata fra optagelsen. `PhotoCaptureMetadata` rummer kilde, registreringstidspunkt, væg, placering og valgfri versionsmærket `spatial`-dokumentation. Angiv bygningsdelens ID ved mærkeplader. Monteringen af kataloget fra gennemførte resultater sker også ved appstart. Hvert billedforslag refererer til foto-ID, analysejob og detektionens indeks i det gemte resultat.

`LocalMotor.jobs(roomID:)` giver foto-ID, filreference og optagelsesmetadata for hvert job. Behandl hver original én gang pr. foto-ID. `assetURL(for:)` slår originalen op. `observations(roomID:)` giver resultater og modelrevision. `building-part-boxes/1` indeholder `[Detection]` med normaliserede bokse fra øverste venstre hjørne i det orienterede foto. `nameplate-lines/1` indeholder `[RecognizedLine]` med tekst, sikkerhed og boks. En bekræftelse fra **Brug tekstforslag** gemmer foto-ID i `Part.plateConfirmationPhotoID`. Tomme resultater er også afsluttede observationer.

Et scanningsfoto har metadata med skemaet `arkit-keyframe/1`. Det indeholder AR-tidsstempel, sessions-ID (`epochID`), kamerastilling i meter, kameraintrinsics, sensorens opløsning og den EXIF-rotation, som allerede er anvendt på den gemte JPEG. Matricerne er kolonneordnede. ARKit bruger højrehåndskoordinater med lodret y-akse og kameraet vendt langs lokal negativ z. Sammenlign punkter inden for samme `epochID`.

`FrameEvidence.visibleImageRect` angiver søgerens udsnit i det orienterede foto, når optagelsen indeholder det. `Detection.lidarFrontEstimate` angiver en radiatorfronts afrundede `widthCM`, `heightCM` og `depthMethod`. Estimatet kræver en instansmaske med understøttede kanter, høj dybdekonfidens og en sammenhængende front set nogenlunde forfra. En dybdeflade gennem den registrerede væg eller videre ud i baggrunden kan ikke levere et frontmål. Hver billedkilde beholder sin måling ved genfund. Feltet følger med i eksportens delpas under den tilhørende detektion.

`Room.geometry` refererer til en lokal `spatial/<rum>/<epoch>/room.json` pr. scanning. Skemaet `roomplan-surfaces/1` indeholder den seneste geometriske scanning med flader, ID, forældre-ID, transform, mål i meter, polygon og konfidens. `FrameEvidence.geometryPath` peger på en separat kopi af de flader, som var kendt, da netop dette foto blev taget. `FrameEvidence.depthPath` peger på en valgfri dybdefil fra samme AR-billede. I `lidar-depth-mm/1` er dybdepixel lagret rækkevist i sensorretningen som Base64-kodede little-endian UInt16-millimeter. Nul angiver manglende eller utilstrækkeligt pålidelig dybde. `LocalMotor.spatialURL(for:)` åbner begge filtyper.

En detektion kan have `spatial.worldMeters`, `epochID`, `method`, `wallID` og `surfaceID`. Metoderne `scene-depth` og `smoothed-scene-depth` bruger samstemmende LiDAR-målinger ved boksens midte. Uden anvendelig dybde kan `Detection.viewRay` stadig angive kameraets position og boksens kalibrerede sigteretning. En eventuel `wallIntersectionMeters` angiver, hvor sigtelinjen rammer en registreret væg. `FrameEvidence.depthStatus` angiver datakilden eller årsagen til manglende dybdefil. `roomplan-surface` kræver en enkelt dør- eller vinduesflade af samme kategori, som stemmer med billedboksen. Uden brugbar måling bevares billedforslaget med sin boks. Geometriske katalogdele har `Part.geometry` med metoden `roomplan-center`. Et vidvinkelbillede og et geometrisk forslag kan dokumentere samme åbning.

### Genfund og kildeobservationer

Rumoversigten tæller fysiske dele. Åbn en del for at se de tilknyttede observationer, deres billedudsnit og de fulde fotos. **Vis registrering** åbner den enkelte kildes oplysninger. **Registrér som en anden del** skiller en observation ud. Hvis flere dele passer til et fund, viser rumgennemgangen **Mulig dublet** med svarene **Samme**, **En anden** og **Ved ikke**. Et fejlagtigt fund kan afvises i delens menu. Svar og afvisninger kan fortrydes i rumgennemgangen.

I **Gennemgå rum** viser tælleren, hvor mange af de registrerede dele du har markeret. Tilknyt et vægfoto og tilføj et kontrolmål eller et nærfoto, når tjeklisten beder om det. En mærkeplade kan også afklares med **Kan ikke aflæses**. Vælg **Markér dokumenteret**, når punkterne er opfyldt. Status følger den gemte del. Hvis du fjerner dokumentation, vises det manglende punkt igen.

Åbn menuen **…** og vælg **Slet projekt**, **Slet rum** eller **Slet del**. På delkortet fjerner **Slet del** hele den fysiske del med alle tilknyttede observationer og deres nærfotos. **Slet observation** findes ved hver observation på en samlet del, i kilderegistreringens menu og ved et afvist forslag i rumgennemgangen. Et fælles vægfoto forbliver tilgængeligt i **Rumfotos**. **Slet foto** fjerner fotoet fra feltbogen sammen med urørte billedforslag og eventuel tekst bekræftet fra fotoet. Hvis du sletter det eneste vægfoto for en del, du har markeret som dokumenteret, bevares delen med status **Mangler foto**. Selvstændige felter og øvrige fotos bevares. Et medfølgende eksempelfoto kan fjernes fra én observation ad gangen. Hver sletning kræver en bekræftelse og slår igennem i den næste eksport.

Rust-motoren sammenholder målinger inden for ét rum og én scanning. En dør eller et vindue med sammenfaldende RoomPlan-flade-ID kan genfindes præcist. To detektioner på samme foto holdes adskilt. For målte punkter på samme væg er den automatiske tolerance 15 cm for radiatorer og 6 cm for andre kategorier. Uden målt dybde kan et radiatorpar vurderes ud fra to kalibrerede billeder, hvor begge bokscentres sigtelinjer rammer samme målte væg inden for dens omrids. Hjørnerne projiceres på væggen, og aftrykkene afgrænses til dens mål.

Grænserne for denne billedvurdering er heuristikker. Aftrykkene skal dække mindst 65 % af det mindste rektangel, og deres snit skal fylde mindst 34 % af deres samlede areal. Det tillader et delvist beskåret foto. Mindst 30 cm kamerabevægelse og 6–75 graders vinkel mellem sigtelinjerne giver to forskellige synspunkter. Linjernes nærmeste punkter skal ligge inden for 22 cm af hinanden og højst 70 cm langs sigtelinjerne fra den målte væg. Usikre overlap kan ende som åbne spørgsmål. Forskellige vægge, modstridende observationer og registrantens valg begrænser grupperingen. En ny scanning har sit eget koordinatsystem.

Ved genåbning kan appen genskabe manglende kalibrering fra fotoets oprindelige kameradata og gemte rumgeometri. De afsluttede analysejob beholder deres rå resultater frem til en udtrykkelig sletning. Ved sletning af en observation fjernes dens fund fra det delte vægfotos analyseresultat. Ved sletning af selve fotoet fjernes originalen og dens analyser. Katalogets `room.parts` indeholder én repræsentant pr. fysisk del. Brug `room.sources(for:)` til alle registreringer på en del, og `room.canonicalID(for:)` til at opløse oprindelige del-ID'er fra fotos og OCR-job. Afviste forslag findes i `room.allSources` og `room.identity.excludedIDs` og har ingen aktiv repræsentant. `room.identity.reviews` og `room.identity.decisions` bevarer de involverede kilde-ID'er. `room.differingFields(for:)` angiver modstridende oplysninger. Ved eksport skal hver kildes værdi, oprindelige ID, billedboks og proveniens følge med, også når en anden kilde har en anden værdi.

## Del et rum eller et projekt

Vælg **Del rumoversigt** fra rumgennemgangen eller **… → Del projektoversigt** fra projektet. Udfyld eventuelt registrantens navn, vælg **Klargør ZIP** og dernæst **Del fil**. iOS’ delingsark kan gemme ZIP-filen i Arkiver. Et tomt navnefelt vises som **Ikke angivet**. Ved en manglende kildefil viser appen filens navn og giver mulighed for at prøve igen.

Åbn `README.md` i ZIP-filens rod. Den angiver udvalget og antallet af rum og fysiske dele. `manifest.json` (`unbuilt-navigation/1`) peger på en oversigt og et fotoregister for hvert rum. I `del-id.json` fører både nuværende og tidligere ID’er til delens pas i `rum/<rum-id>/dele/`. Samme ID i forskellige rum giver flere træf med hvert sit rum-ID. Et afvist forslag står som `excluded`. Delpasset (`unbuilt-part-passport/1`) bevarer kildernes værdier, status, foto- og jobhenvisninger, modelrevisioner og åbne punkter. Eksempelbilleder er mærket særskilt. Alle stier i navigationens JSON-filer regnes fra arkivets rod. En `#`-henvisning i et referencefelt er en JSON Pointer. Markdown-links er relative til den åbne fil.

Åbn `oversigt.html` for at se fremdriften blandt de registrerede dele i hvert rum. Find del-ID’et for at se tjeklistens status og åbne originalfotoet. Markeringen gælder registrantens tjekliste. Hvert mål, billedforslag og felt om tilstand beholder sin egen kilde og status.

`dele.csv` har én række pr. fysisk del og **Dokumentationsstatus** som sidste kolonne. Tekstfelter, der kan læses som formler i regneark, får præfikset `Tekst ·` i CSV. `dele.json` (`unbuilt-delivery/2`) og delpasset har samme status i `documentationStatus`. `dele.json` indeholder også de enkelte kilderegistreringer, modstridende værdier, åbne spørgsmål, afvisninger og OCR-forslag. `evidens.json` (`unbuilt-evidence/1`) bevarer det afgrænsede katalog med revisionsnummer, foto-ID’er, jobtilstande, modelrevisioner og oprindelige analyseresultater. `originals/` rummer de oprindelige filer, også fra billeder uden fund. `spatial/` rummer de refererede RoomPlan- og dybdedata. Eksempelbilleder ligger under `fotos/`.

Rust læser de valgte rum, fotos, job og observationer i én SQLite-transaktion og streamer de tilhørende filer til en midlertidig ZIP. Swift danner oversigterne fra samme udtræk. Motoren færdiggør arkivet, før delingsarket får adgang til det.

### DMS46 og den synlige overflade

Det lokale job `segment.visible-surface` bruger revisionen `apple-dms46-v1/coreml-1`. Resultatet `visible-surface/1` indeholder kilde-ID, foto-ID, originalsti, job-ID, modelrevision og op til tre materialeklasser med andele fra 0 til 1. `crop.x`, `crop.y` og `crop.side` er pixel i den orienterede billedramme med størrelsen `crop.imageWidth` × `crop.imageHeight` og nulpunkt øverst til venstre. Billedets længste side er højst 2048 pixel. Hvert kvadrat skaleres til 512 × 512 før analysen. Andelen angiver, hvor mange pixel modellen har mærket med klassen. Registranten vurderer forslaget. Bekræftelse og manuel angivelse gemmes på den oprindelige kilderegistrering, også når delen deles eller sammenlægges. HTML, CSV og JSON medtager kilde, status og en dansk tekst dannet med en fast skabelon. HTML viser det analyserede udsnit ved siden af dets fotoreference.

Modellen er publiceret sammen med *A Dense Material Segmentation Dataset for Indoor and Outdoor Scene Parsing* af Paul Upchurch og Ransen Niu, ECCV 2022. Apples vilkår for de prætrænede vægte følger med appen som `DMS46-LICENSE.txt`. Rækkefølgen af de 46 klasser følger `dms46` i udgiverens `inference.py` og de tilhørende ID’er i `taxonomy.json`. [Udgivelse, vægte og kilder](https://github.com/apple/ml-dms-dataset/tree/a379a63e9435e32134a465eb31ecb0aefebed985) · [Medfølgende licens](UNBUILT/Models/DMS46-LICENSE.txt) · [Komponenternes vilkår](UNBUILT/Models/DMS46-ACKNOWLEDGMENTS.txt)

Genskab konverteringen i et Python 3.11-miljø med `torch==2.7.1` og `coremltools==9.0`. Core ML-modellen tager en Float16-tensor med RGB i kanalrækkefølge og formen `[1,3,512,512]`. Hver kanal skaleres til 0–1 og normaliseres med middelværdierne 0,485/0,456/0,406 og standardafvigelserne 0,229/0,224/0,225. Resultatet er en Int32-maske med klasseindeks og formen `[1,1,512,512]`.

```sh
curl -fLO https://docs-assets.developer.apple.com/ml-research/datasets/dms/dms46_v1.zip
unzip dms46_v1.zip DMS46_v1.pt
echo '4261c0d88922c48116c4f5c4d5a04f6be25077d5b6840b2ff7f0aa068b5d9421  DMS46_v1.pt' | shasum -a 256 -c -
python - <<'PYTHON'
import coremltools as ct
import torch

source = torch.jit.load("DMS46_v1.pt", map_location="cpu").eval()
model = ct.convert(source, inputs=[ct.TensorType(name="normalized_rgb", shape=(1, 3, 512, 512))],
                   minimum_deployment_target=ct.target.iOS17)
model.save("DMS46.mlpackage")
PYTHON
```

Xcode kompilerer pakken under `UNBUILT/Models/`. Den afgrænsede test `UNBUILTTests/SurfaceAnalysisTests/testSurfaceEvidenceConfirmationAndExport` bruger et medfølgende foto og et separat katalog på simulator eller iPhone.

### Model, kilder og eksport

UNBUILT søger lokalt efter 84 synlige typer bygningsdele og inventar. Modellen bruger ét engelsk udtryk pr. klasse. Samme udtryk gemmes som `modelLabel` i delens pas, mens appen bruger det danske navn ved søgning og registrering. Det fulde katalog viser begge navne i modellens indeksrækkefølge. Eksemplerne omfatter vinduesrammer, beslag, bjælker, gulvfliser, sanitet, ventilation, el, hvidevarer, inventar og tagrender. Modellen giver billedforslag. En registrant vurderer delens type og tilstand. [Alle 84 typer](UNBUILT/Models/BuildingParts.tsv) · [Afprøvning, fejl og testfotos](ModelSources/validering.md)

**BuildingParts.mlpackage** er en klassebundet eksport af YOLOE-26s-seg. Xcode kompilerer den til `.mlmodelc`. Appen skalerer originalen med bevaret billedforhold og grå kanter til RGB på 640 × 640 pixel. Den læser xyxy-bokse i tensoren `[1, 300, 38]` fra score 0,45. Når ét modelforslag har flere klasser med nøjagtig samme boks, vinder den højeste score. I søgeren kombinerer appen de sidste 32 værdier i op til 12 rækker med prototypemaskerne i `[1, 32, 160, 160]`. Positive værdier inden for boksen danner omridset. Alle gyldige bokse tæller med i søgerens fund, når de er synlige efter beskæring. På det gemte foto analyseres hele billedet. Simulatoren bruger CPU. På iPhone må Core ML bruge CPU og Neural Engine.

**PhotoParts.mlpackage** leverer den supplerende genkendelse i begge søgere efter ca. 0,3 sekunders stabilt sigte. Resultatet genbruges, mens aktuelle kamerabilleder fortsat matcher motiv og udsnit. I RoomPlan sammenligner appen også kamerastillingen. Samme model undersøger det gemte rumfoto fra kamera, fotoimport eller RoomPlan. Det er en FP16-eksport af YOLOv8m-OIV7, trænet på Open Images. Begge modeller bruger samme skalering til 640 × 640. Ved livevisning kan de behandle forskellige billeder fra det stabile sigte. Fotomodellen udfører klassevis non-maximum suppression ved IoU 0,45 og score 0,40. Appen bruger den højest scorende klasse for hver boks. 30 engelske klasse-ID’er svarer til 29 typer i feltbogen, fordi både *Cupboard* og *Cabinetry* giver *Skab*. Øvrige klasser filtreres fra. Et ekstra forslag udelades, hvis en boks allerede dækker samme område med IoU ≥ 0,45 for samme type eller ≥ 0,75 for en anden type. For to forslag til samme dørgreb, lyskontakt eller stikkontakt regnes greb/kontakt og bagplade også som én del, når mindst 90 % af den lille boks dækkes, og den er mindst en fjerdedel så stor som den anden. Bord og skrivebord regnes som ét møbel ved IoU ≥ 0,60. To forslag til samme stol kan dække henholdsvis ryglænet og hele stolen. De flettes, når mindst 90 % af den lille boks ligger i den store, den smalle boks er mindst 80 % så bred som den anden, og overkanterne ligger højst en fjerdedel af den lille boks’ højde fra hinanden. Separate stole kan registreres hver for sig, ligesom en dør og dens greb. YOLOE-boksene kommer først med deres oprindelige række-ID og eventuelle radiatormål. Feltbog og pas viser kilden til hvert supplerende forslag. [Modelkilde og klassetilknytning](ModelSources/export_photo_parts.py)

Åbn **Projekter → Offlineklargøring** for at vælge **Hurtige masker · YOLOE**, **Ekstra fund · YOLOv8** og **Mirage** hver for sig under **Modeller i søgeren**. YOLOE og YOLOv8 er slået til fra start. Under **Markér typer** kan du bruge **Vælg typer** til at søge i det danske typekatalog og vælge enkelte typer. Vælg **Alle typer** for at nulstille typevalget. Appen husker valgene for begge søgere. Søgerne viser forslag, når mindst én model og én type er valgt. Gemte rumfotos analyseres med den fulde billedpakke.

Mirage er slået fra fra start. Hold kameraet stille, når du bruger Mirage. Mirages midlertidige forslag får mærket **· Mirage** på boksen og i **Alle fund**. Det er YOLOE og YOLOv8, der kan føje livefund til RoomPlans tjekliste.

Appen leverer Cactus WebAssembly 4.2.2 og Mirage-vægtene i appbundtet. WebKit bruger en lokal side uden netværksadgang. Den behandler ét billede ad gangen med længste side på højst 640 px og genbruger den indlæste model. `mirage/4.2.2` i søgerkoden angiver kørselsmotorens version. iOS-målet er 17.0. [Cactus WebAssembly 4.2.2](https://huggingface.co/Cactus-Compute/cactus/tree/7a7cdaecce37d83bea9060a1b8be81daba02c00c/releases/4.2.2/wasm) · [Mirage-modelkort og vægte](https://huggingface.co/Cactus-Compute/mirage/tree/3d03cee88c0acbe4e71b94b567ab14e6e55f40c9) · [Apache 2.0-licens](UNBUILT/MirageRuntime/Cactus-LICENSE.txt)

| Aktiv | SHA-256 |
| --- | --- |
| `cactus.js` | `5c86183d227d5a4a82f7cc80079fff3d85543841c7086a357953218a4a7f0912` |
| `cactus.wasm` | `97e7cd983709da956bd9a9baf53ca452d4c82c78a128ca04ec5676310e554b39` |
| `mirage.cact` | `4249a0f7515272ff76b9414bec17d7e7daf84b15b66c7fb4f17fce1e66f9f237` |

Fotojobbets revision er `yoloe-26s+yolov8m-oiv7/2`. Begge modeller kontrolleres mod deres egne revisioner og katalogets SHA-256. Et færdigt job beholder modelrevision, observationer, ID og brugerens rettelser. Et ventende eller genoptaget job fra `yoloe-26s+yolov8m-oiv7/1`, `yoloe-26s-seg/1` eller `yoloe-26s-seg/2` får den nye revision atomisk, når analysen overtager jobbet. Det oprindelige ønske står i `requestedRevision`. Ved gentagelse af en optagelse med samme identitet genbruges dens oprindelige job.

Ultralytics angiver AGPL-3.0 i modellernes metadata. MobileCLIP2-B indgår ved eksport til fastlæggelse af klasseindlejringer. Apple angiver Apple Machine Learning Research Model License for de vægte. Kilderne har egne licenser. En udgivelse af appen med vægtene kræver afklaring af distributionsrettigheder. [Ultralytics' modelaktiver](https://github.com/ultralytics/assets/releases/tag/v8.4.0) · [Ultralytics' licens](https://www.ultralytics.com/license) · [CLIP-tokenizerens kilde og licens](https://github.com/ultralytics/CLIP/tree/7ffa84b3bfa40c42ecc1c77147a855e69cb2dd40) · [Apples modelkort](https://huggingface.co/apple/MobileCLIP2-B) · [Apples modellicens](https://github.com/apple/ml-mobileclip/blob/main/LICENSE_MODELS).

Åbn først `scripts/local-build shell` fra repo-roden på en Mac med Python 3.11, og kør eksporten her. Brug de viste SHA-256-værdier til at kontrollere kilderne inden indlæsning. Den benyttede modelkonfiguration vælger `mobileclip2_b.ts`. Det ældre hjælpeaktiv `mobileclip_blt.ts` fra samme release har SHA-256 `a67804d1b0f07b8b9a20c1761ec0847f34660f5fa338ec70e8f3fce68ed95e54`.

```sh
repo_dir="$(pwd)"
export_dir="$(mktemp -d "${TMPDIR%/}/export.XXXXXX")"
cd "$export_dir"
python3.11 -m venv .venv
. .venv/bin/activate
python -m pip install ultralytics==8.4.123 torch==2.7.1 torchvision==0.22.1 coremltools==9.0 numpy==2.2.6 ftfy==6.3.1 regex==2026.11.30 Pillow==13.0.0
python -m pip install --no-deps git+https://github.com/ultralytics/CLIP.git@7ffa84b3bfa40c42ecc1c77147a855e69cb2dd40
curl -fLO https://github.com/ultralytics/assets/releases/download/v8.4.0/yoloe-26s-seg.pt
curl -fLO https://github.com/ultralytics/assets/releases/download/v8.4.0/yolov8m-oiv7.pt
curl -fLO https://github.com/ultralytics/assets/releases/download/v8.4.0/mobileclip2_b.ts
shasum -a 256 -c <<'HASHES'
48f24206bc8680d60cbbfa296b0140da849669b9515058b72f5a945142df0654  yoloe-26s-seg.pt
21ffa3718c577ac23e708e4c0544c49a20682efa03914d5f816166b54e8fd3fe  yolov8m-oiv7.pt
35d7f213e4d75f38514e4656ad3cb91158bd33e3805d8ac349f23b186f66982f  mobileclip2_b.ts
HASHES
python "$repo_dir/ios/ModelSources/export_building_parts.py"
python "$repo_dir/ios/ModelSources/export_photo_parts.py"
shasum -a 256 {BuildingParts,PhotoParts}.mlpackage/Data/com.apple.CoreML/weights/weight.bin
```

Byggeressourcen ligger i `ios/UNBUILT/Models/BuildingParts.mlpackage`. En gentagen eksport på Apple Silicon med de angivne versioner gav samme vægtfil på 41.707.392 byte med SHA-256 `a90744c237601a0a5de6bb0a420859124417987b768bdbbc0f49f2de9e4ec274`. Fotomodellens vægtfil er 52.437.024 byte med SHA-256 `171b886decb25da5e8895fd72675fecdaa199cbf89ef056da0b6a428c7ef3471`. Pakke-ID og tidsstempel oprettes ved hver eksport.

## Test

`scripts/local-build test` kører Swift-test af Rust-broen, migration, billedanalyse og feltbesøgets brugerflade. På simulatoren opretter fotoimporttestene et vægfoto, et læsbart nærfoto og et billede uden fund i testtelefonens Fotos-bibliotek. De vælger billederne gennem iOS’ billedvælger, bekræfter et tekstforslag og genåbner originalerne efter genstart. UI-testene bruger et separat lokalt katalog og gendanner egne eksempler ved teststart.

Kør fotogennemgangen med Apples billedmodel på en tilsluttet, oplåst iPhone med iOS 27, Apple Intelligence og udviklersignering. Testen importerer køkkenfotoet fra testbundtet og gemmer modellens faktiske navne og placeringer som et XCTest-bilag. Hvis modellen er utilgængelig, angiver testen årsagen som en oversprunget test.

```sh
TEST_RUNNER_UNBUILT_DEVICE_PHOTO_REVIEW=1 scripts/local-build device-test "$PHONE_UDID" "$SIGNING_TEAM" \
  --only UNBUILTTests/PhotoPartReviewTests/testOnDeviceVisionFindsVisibleInventoryInKitchen
```

De to Christiansborg-tests afspiller det medfølgende foto som videobuffere gennem fotokameraets videodelegat og RoomPlan-søgerens billedbehandling. Hver søger viser ét **Dørgreb** før udløseren, taber det ved motivskift og genfinder det på turen tilbage. Fotokameratesten trykker derefter på **Tag foto** og kontrollerer grebet på den gemte original. XCTest-bilagene viser begge søgere og deres svartider. På en oplåst iPhone kan du køre samme replay med projektets lokale udviklersignering og telefonens destinations-ID. Testen bruger testfotoet som kamerakilde. [Foto og licens](ModelSources/validering.md#fotos-i-ios-testen)

```sh
scripts/local-build device-test "$PHONE_UDID" "$SIGNING_TEAM" \
  --only UNBUILTTests/PhotoViewfinderTests/testChristiansborgPhotoCameraBeforeShutter \
  --only UNBUILTTests/PhotoViewfinderTests/testChristiansborgTrackedRoomBeforeShutter
```

På simulatoren fører `UNBUILTTests/PhotoViewfinderTests` musiklokalet gennem fotokameraets videodelegat og den lokale YOLOE-model. Testen vedlægger et billede af søgeren før udløsning, kontrollerer maskerne ved motivskift og verificerer, at kun den gemte original skaber observationer.

`PhotoViewfinderTests/testMiragePhotoCameraAddsSourcedLiveProposal` slår Mirage til under afspilning i fotokameraet og sammenligner fund med og uden Mirage. `PhotoViewfinderTests/testMirageTrackedRoomShowsWindowAfterStableAim` fører et køkkenfoto med fast kamerastilling gennem samme søgerkode som RoomPlan. Begge vedlægger søgerbillede og svartid. `LivePartPreviewTests/testMirageSingleFlightDropsLateFramesAndPreservesOrdinaryProposals` kontrollerer dubletter, forsinkede svar og slukning.

Testen `UNBUILTTests/LivePartPreviewTests/testRealCameraBufferRendersDanishInstanceMasks` afspiller det medfølgende musiklokalefoto som en kamerabuffer på simulator eller iPhone. Den tester rigtige masker, danske navne og placeringen i en beskåret kameravisning og gemmer billedet som et XCTest-bilag.

`LivePartPreviewTests/testRadiatorReappearsAndKeepsItsCatalogueIDInOneRoomScan` bruger tre udsnit af musiklokalet med syntetisk rumgeometri og dybde. Testen gemmer et foto, når radiatoren kommer til syne første og anden gang. Mens kameraet vender væk, forsvinder forslaget, og antallet af gemte fotos forbliver ét. Efter genåbning peger de to radiatorfotos på samme del. XCTest-bilaget viser kameramaskerne og katalogets antal kilder ved hvert blik.

`LivePartPreviewTests/testRecordedRoomScanRevisit` kan gentage samme kontrol med private optagelser fra én scanning. Læg `first.jpg`, `away.jpg` og `back.jpg` med deres tilsvarende `FrameEvidence` som `first.json`, `away.json` og `back.json` samt scanningens `RoomGeometry` som `room.json` i testappens `Documents/UNBUILT-Revisit/`. Hvis et billede henviser til et dybdekort, skal dets `KeyframeDepth` ligge ved siden af som eksempelvis `first.depth.json`. XCTest-bilaget indeholder de tre optagelser med modellens billedforslag.

Kør den fysiske sensortest på en tilsluttet, oplåst LiDAR-iPhone med udviklersignering. Før kameraet langsomt langs en oplyst væg og rundt om et hjørne, så RoomPlan får flader til den færdige opmåling. Hold kortvarigt sigtet over en genkendelig bygningsdel, så billedforslagene kan vises. Indsæt telefonens destinations-ID og det lokale signeringsteam i miljøvariablerne.

```sh
scripts/local-build device-test "$PHONE_UDID" "$SIGNING_TEAM" \
  --only UNBUILTTests/SpatialCaptureDeviceTests/testLiveRoomFramePersistsAndRunsDetection
```

Testen venter på kamerasegmentering og målte flader og kontrollerer, at kataloget stadig har nul originalfotos og billedjob. Den skjuler billedforslagene, udløser ét foto og beder om at afslutte, mens fotoet gemmes. Efter genåbning kontrollerer den, at den færdige opmåling tilhører samme scanning, og at det ene AR-billede stadig har sin egen kopi af fladerne fra udløserøjeblikket, sin kamerastilling og ét gennemført YOLO-job. Testen rapporterer, om kameraet leverede et dybdekort. En hel rumopmåling med døre og vinduer kræver en tur rundt i rummet.
