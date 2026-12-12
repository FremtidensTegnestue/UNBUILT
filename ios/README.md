# UNBUILT til iPhone

Den installerede app virker på iPhone fra iOS 17. Du kan bruge feltbogen, importere lokale fotos og klargøre ZIP uden konto eller net. Hent eventuelle iCloud-fotos til telefonen før besøget. LiDAR og Apple Intelligence er valgfrie. [Gå til feltvejledningen](#prøv-med-dine-egne-fotos)

## Byg appen på en Mac

Til udvikling skal du have Xcode og Rust med rustup. På Apple Silicon er Rust-målet `aarch64-apple-ios-sim` til simulatoren og `aarch64-apple-ios` til en fysisk iPhone. Installér de relevante mål i Mac’ens Rust-værktøjskæde.

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
```

På en Intel-Mac bruger simulatoren `x86_64-apple-ios`. Kør `scripts/local-build run` fra repo-roden med en installeret iOS-runtime, der understøtter iPhone 17. Xcode bygger Rust-motoren fra [motor/](../motor) med Cargo og linker mod platformens SQLite. `Cargo.lock` fastlægger afhængighederne. Første build kræver adgang til de Cargo-pakker, som ikke allerede er hentet. Ved ændringer af projektstrukturen kan projektet gendannes med `xcodegen generate` fra denne mappe.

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

Gem de ønskede resultater, og fjern egne afsluttede job i byggediskens `tmp` og overflødige testresultater i `worktrees/<checkout>/DerivedData/Logs/Runs`. De enkelte mapper er synlige på stien vist af `status`. Efter alle job er afsluttet kan du afmontere en disk med `hdiutil detach "/Volumes/UNBUILT-Build-$(id -u)"` og frigive tom plads på værtsdisken med `hdiutil compact "$HOME/Library/Application Support/UNBUILT/DiskBudget/Build.sparseimage"`. Samme fremgangsmåde gælder for `Simulator` efter `shutdown`. Næste kørsel monterer diskene igen.

## Lokalt katalog og fotojob

`FieldBook` bruger én `LocalMotor` for det åbne katalog. Appen læser eksisterende projekter og billedpakkevalg fra UserDefaults ved første initialisering og gemmer dem i en SQLite-transaktion. Originale indstillinger bevares. Senere starter går direkte til SQLite. Ændringer vises først i kataloget, når transaktionen er gennemført. Stier til fotos er relative til feltbogens mappe i Application Support. UI-test og SwiftUI-preview bruger egne lagre.

- Brug `captureOriginal` til nye originaler. Giv hvert foto et UUID ved optagelsen, behold originalens filendelse og UTType, og send de uændrede bytes sammen med eventuel dybde og rumgeometri fra optagelsen. Motoren gemmer først originalen, optagelsens rumdata og registreringen samlet i SQLite. Den publicerer filerne atomisk én ad gangen og registrerer foto og alle opgaver i én transaktion, når filerne er gemt. Ved næste åbning forsøger motoren at færdiggøre afbrudte optagelser. En blokeret fil bliver i `incoming`, mens andre fotos kan gemmes. `pendingCaptures()` viser de berørte foto- og rum-ID’er. `retryCaptures()` forsøger igen med de gemte bytes. Gentagelse med samme identitet, bytes og opgaver returnerer de eksisterende job. En konflikt giver en fejl.
- `MotorPayload(schema:value:)` gemmer versionsmærkede `Codable`-data. Optagelsen kan vedlægge kilde, kamerastilling, intrinsics og reference til rumgeometri. Hver opgave har eget navn og egen revision. Brug `enqueue(_:task:revision:input:)` til en yderligere analyse af en eksisterende original. Et versionsmærket input indgår i jobbets identitet, så to udsnit af samme foto kan undersøges hver for sig.
- Hent ét ventende job med `claim(task:)`. `assetURL(for: job.photo.assetPath)` finder originalen. Aflevér OCR-linjer, detektioner eller anden dokumentation med `complete(_:result:)`. Gemte resultater bevarer foto, rum, delreference, opgave og revision. Den første gennemførte aflevering vinder også ved gentagen levering. `fail(_:error:)` gemmer en fejl til visning, `retry(_:)` sætter jobbet tilbage i køen. Ved genstart sættes afbrudte, kørende job tilbage i køen. Hvert nyt forsøg får et nyt forsøgsnummer.
- `jobs(roomID:)` viser lokal status. `observations(roomID:)` genlæser afsluttede resultater med stabilt job-ID, også efter genstart. `PhotoObservation.analysis` adskiller læsbare resultater, ukendte skemaer og kendte skemaer med ulæseligt indhold. Fejlen knyttes til det berørte job og foto.

## Prøv med dine egne fotos

1. Åbn et projekt på startsiden eller vælg **Opret projekt**, skriv navnet og tryk **Gem**. Tryk **Nyt rum**. Rummet gemmes, før kameraet åbner. Tryk på rumnavnet for at omdøbe det.
2. Tag flere vægfotos med **Tag foto**. Tælleren stiger, når originalen er gemt. Du kan tage næste foto, mens det første analyseres. Tryk **Færdig** for at vende tilbage til rummet. **Annuller** lukker kameraet før første foto.
3. I rummet ser du hele det seneste vægfoto. Tryk på det eller åbn et tidligere billede under **Rumfotos**. Dobbelttryk eller knib for at zoome. Tryk på en prik og vælg **Åbn delkort**. **Dele på fotoet** viser også dele uden prik. Brug **Skjul markeringer** for at se billedet alene.
4. Afvis et forkert fund ved prikken med **Afvis forslag** og det viste kilde-ID. Afvisningen gælder kun den observation. I **Gennemgå rum** kan du fortryde under dellisten. Vælg **Tilføj del** på selve fotoet, hvis modellen overså noget. Skriv et navn og tryk **Gem**. Fotoet følger med.
5. Tryk **Fortsæt i …** på startsiden for at genoptage det senest besøgte rum med status **I gang**. Genvejen forsvinder, når rummet slettes eller kommer til gennemgang. Åbn i så fald et gemt rum fra projektet. Fra gennemgangen fører **Fortsæt registrering** tilbage til samme rum.

Vil du begynde manuelt, så vælg **Uden kamera** i projektet. Ved afvist adgang eller på simulatoren åbner **Nyt rum** registreringen direkte. Brug **Vælg foto** fra Fotos, mappeknappen **Vælg billedfil** fra Filer eller **Tilføj del** med navn alene. **Åbn Indstillinger** vises ved afvist kameratilladelse. En systembegrænsning kan også blokere adgangen.

**Gemning eller analyse?** Vælg **Gem igen** i kameraet ved skrivefejl. Hvis der står *Et foto er ikke gemt færdigt* i rummet, så brug **Prøv igen** dér. Under **Rumfotos** kan du følge køen og vælge **Prøv analysen igen** ved et mislykket job. Ved et ulæseligt resultat kan du åbne originalen og selv registrere det synlige. *Ingen fund* er et læsbart resultat uden registrerede dele.

**Eksempler.** På en ny installation ligger **Skovvang Skole** og **Stationshuset** under **Eksempler**. Et tomt rum uden fotos i et eksempelprojekt har også **Registrér eksempel**. Ældre projekter uden eksempelmarkering bliver i den almindelige projektliste, uanset navnet. Skoleinteriøret på startsiden er et AI-genereret illustrationsfoto. Eksemplernes dokumentationsbilleder stammer fra [skærmmockupperne](../mockups/skaerme).

### Find flere dele på et rumfoto

**Vis billedforslag** gælder begge søgere. Den hurtige model viser omrids og danske navne. Hold sigtet i ro for at se flere forslag med stiplede bokse. Der er plads til højst seks markeringer. Hvis der er flere fund, end der kan vises, kan du åbne **Alle fund** i fotokameraet. Listen fastholder motivets fund fra det øjeblik, du trykkede. Du kan skjule forslagene og stadig tage fotos. De gemte vægfotos analyseres med begge faste modeller, også når du har fravalgt en model eller type i søgeren.

På et gemt vægfoto kan **Find flere dele** give ekstra forslag med navn og placering. Det kræver iOS 27 og en tilgængelig lokal billedmodel fra Apple Intelligence. Efter den første billedanalyse kan du vælge **Bekræft** på et forslag, du genkender. Foto, model, oprindeligt forslag og bekræftelse følger med i delpasset. **Tilføj del manuelt** virker også, når modellen er utilgængelig.

### Tjek delens oplysninger

- **Bredde og tilstand.** Tryk på værdien på delkortet. Skriv bredden i cm og vælg målemetode. Ved ændring af tallet skal metoden vælges igen. Slå **Kræv kontrolmål** til, hvis målebånd eller laser er et krav på tjeklisten. Brug **Ret** til øvrige oplysninger.
- **Synlig farve.** På nye, gemte vægfotos kan appen foreslå hvid, creme eller brun på større, ensartede flader, fx en dør eller radiator. Lys og skygge kan påvirke farven. Ret eller ryd feltet for at tilsidesætte forslaget. Ældre fund uden en gemt farve får ikke automatisk et nyt farveforslag.
- **Mærkeplade.** Vælg **… → Tag nærfoto**, fyld billedet med teksten og vælg **Brug foto**. Sammenhold Apple Visions læsning med fotoet. Vælg **Brug tekstforslag** eller **Ret tekstforslag**. Finder appen ingen tekst, så vælg **Skriv tekst**. Du kan også vælge **Kan ikke aflæses**. Når du ændrer et gemt svar, viser appen begge svar før **Erstat svar**. Før optagelsen kan du vælge **Tjek ved udgangen** for at sætte en uafklaret plade under **Til afklaring**.
- **Synlig overflade.** Vælg **Undersøg overflade**, vælg foto og tryk for at flytte rammen. Kontrollér **Valgt udsnit** og vælg **Analysér udsnit**. På et fund med billedboks holder rammen sig inden for boksen. Bekræft ét af op til tre forslag, også små andele under **Flere forslag og detaljer**. Alternativt kan du skrive en angivelse eller vælge **Angiv som ukendt**. Selv uden foto kan du skrive materialet under **Ret**.

### Scan med LiDAR

Vælg **Scan med LiDAR** i projektet for at oprette et rum eller **Scan rum med LiDAR** i et igangværende rum. Følg en oplyst væg med tydelige detaljer og bevæg telefonen langsomt. RoomPlan tegner flader og åbninger undervejs. Ved stabil sporing kan **Tag billede** gemme et foto med kameraets placering. Opmålingen kan også gennemføres uden fotos.

**Afslut scanning** venter, til et eventuelt foto er gemt. RoomPlan opretter kun dør- og vinduesforslag fra den færdige opmåling ved normal afslutning. Ved afbrydelse, fejl eller timeout kan appen i stedet oprette foreløbige døre og vinduer ud fra de senest gemte flader, også ved genåbning efter et nedbrud. Flader med lav sikkerhed springes over. Kontrollér placering og bredde på stedet. Billedfund på gemte fotos behandles særskilt. Efter en afbrudt scanning kan du gå **Tilbage til rummet** eller vælge **Start scanning igen**, når knapperne vises. Hver scanning har sit eget koordinatsystem.

Med LiDAR kan begge søgere anslå radiatorfrontens bredde og højde i cm. Vis hele fronten nogenlunde forfra. Ved **Få hele radiatoren med** skal alle kanter ind i billedet. Du kan stadig tage et foto, hvis dybden er utilstrækkelig. **LiDAR-estimat** på delkortet åbner kilden. Fotoets estimat bevares, når du tilføjer et kontrolmål.

**Tjekliste** i scanneren kan også vise foreløbige fund. **Vis kun mangler** filtrerer listen og statusmarkeringerne i søgeren. Ved sikkert genfund i samme scanning følger status den gemte del. Afklar mulige dubletter i **Gennemgå rum**.

### Fotodata til rumregistrering og eksport

`FieldBook.ingest(_:photoID:projectID:roomID:partID:fileExtension:metadata:depthSidecar:geometrySidecar:)` tager originale billedbytes, en stabil optagelsesidentitet og eventuelt dybde og rumgeometri fra optagelsen. Både fotokameraet og scanneren kan fortsætte, når originalen og dens job er gemt. Fotoimport og nærfotos afventer deres analyse. `PhotoCaptureMetadata` rummer kilde, registreringstidspunkt, væg, placering og valgfri versionsmærket `spatial`-dokumentation. Angiv bygningsdelens ID ved mærkeplader. Ved appstart genlæses også gennemførte resultater. Nye detektioner refererer til foto-ID, analysejob og boksens indeks. Ældre billedforslag kan mangle job-ID eller modelrevision. Ved genindlæsning kan et forslag uden job-ID knyttes til en detektion med samme foto, indeks, klassebetegnelse og boks.

`LocalMotor.jobs(roomID:)` giver foto-ID, filreference og optagelsesmetadata for hvert job. Behandl hver original én gang pr. foto-ID. `assetURL(for:)` slår originalen op. `observations(roomID:)` giver resultater og modelrevision. `building-part-boxes/1` indeholder `[Detection]` med normaliserede bokse fra øverste venstre hjørne i det orienterede foto. `nameplate-lines/1` indeholder `[RecognizedLine]` med tekst, sikkerhed og boks. Et tekstforslag er kun bekræftet, når `Part.plateConfirmationPhotoID` peger på fotoet, og svaret svarer til de genkendte tekstlinjer. En rettet tekst tæller som registrantens angivelse. *Kan ikke aflæses* kan have en fotohenvisning uden at bekræfte teksten. Tomme resultater er også afsluttede observationer.

Et scanningsfoto har metadata med skemaet `arkit-keyframe/1`. Det indeholder AR-tidsstempel, sessions-ID (`epochID`), kamerastilling i meter, kameraintrinsics, sensorens opløsning og den EXIF-rotation, som allerede er anvendt på den gemte JPEG. Matricerne er kolonneordnede. ARKit bruger højrehåndskoordinater med lodret y-akse og kameraet vendt langs lokal negativ z. Sammenlign punkter inden for samme `epochID`.

`FrameEvidence.visibleImageRect` angiver søgerens udsnit i det orienterede foto, når optagelsen indeholder det. `Detection.lidarFrontEstimate` angiver en radiatorfronts afrundede `widthCM`, `heightCM` og `depthMethod`. Estimatet kræver en instansmaske med understøttede kanter, høj dybdekonfidens og en sammenhængende front set nogenlunde forfra. En dybdeflade gennem den registrerede væg eller videre ud i baggrunden kan ikke levere et frontmål. Hver billedkilde beholder sin måling ved genfund. Feltet følger med i eksportens delpas under den tilhørende detektion.

`Room.geometry` refererer til en lokal `spatial/<rum>/<epoch>/room.json` pr. scanning. Skemaet `roomplan-surfaces/1` indeholder den seneste geometriske scanning med flader, ID, forældre-ID, transform, mål i meter, polygon og konfidens. `FrameEvidence.geometryPath` peger på en separat kopi af de flader, som var kendt, da netop dette foto blev taget. `FrameEvidence.depthPath` peger på en valgfri dybdefil fra samme AR-billede. I `lidar-depth-mm/1` er dybdepixel lagret rækkevist i sensorretningen som Base64-kodede little-endian UInt16-millimeter. Nul angiver manglende eller utilstrækkeligt pålidelig dybde. `LocalMotor.spatialURL(for:)` åbner begge filtyper.

En detektion kan have `spatial.worldMeters`, `epochID`, `method`, `wallID` og `surfaceID`. Metoderne `scene-depth` og `smoothed-scene-depth` bruger samstemmende LiDAR-målinger ved boksens midte. Uden anvendelig dybde kan `Detection.viewRay` stadig angive kameraets position og boksens kalibrerede sigteretning. En eventuel `wallIntersectionMeters` angiver, hvor sigtelinjen rammer en registreret væg. `FrameEvidence.depthStatus` angiver datakilden eller årsagen til manglende dybdefil. `roomplan-surface` kræver en enkelt dør- eller vinduesflade af samme kategori, som stemmer med billedboksen. Uden brugbar måling bevares billedforslaget med sin boks. Geometriske katalogdele har `Part.geometry` med metoden `roomplan-center`. Et vidvinkelbillede og et geometrisk forslag kan dokumentere samme åbning.

### Genfund og kildeobservationer

I **Gennemgå rum** står **Til afklaring** før dellisten. Vælg **Mulig dublet** eller **Sammenlign to dele**. Sammenhold ID, placering, foto, mål, metode og tilstand. **Samme** samler en del med flere observationer. To detektioner på samme foto kan ikke samles. **En anden** holder dem adskilt og **Ved ikke** lader spørgsmålet stå åbent. På en samlet del kan **Vis registrering** åbne kilden og **Registrér som en anden del** skille den ud. Under **… → Ret fælles type** kan du ændre typen for flere valgte dele. **Fortryd** findes under dellisten.

Tælleren viser markerede dele blandt de aktive registreringer. Vælg **Tilknyt vægfoto** på en del uden foto. Er der ingen vægfotos, så vælg **Åbn rumregistrering** og tag eller importér et foto. Angiv et kontrolmål, hvis tjeklisten kræver det. Ved krav om mærkeplade kan du tilføje et nærfoto eller svare **Kan ikke aflæses**. Vælg **Markér dokumenteret**, når tjeklisten er opfyldt. Et nærfoto kan fx opfylde tjeklisten, selv om spørgsmålet om pladens tekst er åbent. Fjernes dokumentationen, kan markeringen bortfalde. Afviste forslag tæller ikke med.

Et kontrolmål gælder hele delen, også fra en anden observation. Ved modstridende kontrolmål skal du vælge **Ret kontrolmål** og derefter kilden. Kontrollér også, at det er samme del. Konflikten spærrer for markering, selv uden **Kræv kontrolmål**. Registrantens type og farve går forud for billedforslag. Modstridende værdier blandt de valgte kilder vises som **Flere typer** eller **Flere farver**. En bekræftet type erstatter et automatisk navn i oversigten. Egne navne og de oprindelige kilder bevares.

### Søg i dele

Kombinér fritekst med projektets **Rum**, **Type**, **Farve** og **Kontrolleret bredde over**. Søg fx efter »hvide døre over 80 cm«. Den højeste af grænserne i tekst og breddefelt gælder. Kun et entydigt kontrolmål over grænsen tæller som målmatch. Præcis 80 cm er derfor for lidt i eksemplet. Skøn, manglende metode, ugyldige, ukendte og modstridende mål står under **Ukendt eller ukontrolleret bredde**. **Nulstil** rydder både tekst og filtre.

Søg på navn, rum, væg, placering, note, overflade, kilde-ID eller den gemte mærkepladetekst. Koder som `V-1234` skal stå som selvstændige ord i pladeteksten. Søgningen medtager også tilknyttede kilder. Rå OCR-forslag og svaret *Kan ikke aflæses* udelades fra søgning i mærkeplader.

### Sletning og del-ID

Åbn menuen **…** og vælg **Slet projekt**, **Slet rum** eller **Slet del**. På delkortet fjerner **Slet del** hele den fysiske del med alle tilknyttede observationer og deres nærfotos. **Slet observation** findes ved hver observation på en samlet del, i kilderegistreringens menu og ved et afvist forslag i rumgennemgangen. Et fælles vægfoto forbliver tilgængeligt i **Rumfotos**. **Slet foto** fjerner fotoet fra feltbogen sammen med urørte billedforslag og eventuel tekst bekræftet fra fotoet. Hvis du sletter det eneste vægfoto for en del, du har markeret som dokumenteret, bevares delen med status **Mangler foto**. Selvstændige felter og øvrige fotos bevares. Et medfølgende eksempelfoto kan fjernes fra én observation ad gangen. Hver sletning kræver en bekræftelse og slår igennem i den næste eksport.

For serierne `M`, `F`, `G` og `R` gemmes det højeste slettede nummer pr. serie i `retiredPartNumbers`. Når et rum slettes, overtager projektet det højeste nummer i hver serie fra rummets tællere og kilder. Ældre slettede numre kan kun tages i betragtning, hvis der stadig findes en kilde eller en tæller. Ved sletning af hele projektet forsvinder dets tællere.

### Rumlig sammenligning

Rust-motoren sammenholder målinger inden for ét rum og én scanning. En dør eller et vindue med sammenfaldende RoomPlan-flade-ID kan genfindes præcist. To detektioner på samme foto holdes adskilt. For målte punkter på samme væg er den automatiske tolerance 15 cm for radiatorer og 6 cm for andre kategorier. Uden målt dybde kan et radiatorpar vurderes ud fra to kalibrerede billeder, hvor begge bokscentres sigtelinjer rammer samme målte væg inden for dens omrids. Hjørnerne projiceres på væggen, og aftrykkene afgrænses til dens mål.

Grænserne for denne billedvurdering er heuristikker. Aftrykkene skal dække mindst 65 % af det mindste rektangel, og deres snit skal fylde mindst 34 % af deres samlede areal. Det tillader et delvist beskåret foto. Mindst 30 cm kamerabevægelse og 6–75 graders vinkel mellem sigtelinjerne giver to forskellige synspunkter. Linjernes nærmeste punkter skal ligge inden for 22 cm af hinanden og højst 70 cm langs sigtelinjerne fra den målte væg. Usikre overlap kan ende som åbne spørgsmål. Forskellige vægge, modstridende observationer og registrantens valg begrænser grupperingen. En ny scanning har sit eget koordinatsystem.

Ved genåbning kan appen genskabe manglende kalibrering fra fotoets oprindelige kameradata og gemte rumgeometri. De afsluttede analysejob beholder deres rå resultater frem til en udtrykkelig sletning. Ved sletning af en observation fjernes dens fund fra det delte vægfotos analyseresultat. Ved sletning af selve fotoet fjernes originalen og dens analyser. Katalogets `room.parts` indeholder én repræsentant pr. fysisk del. Brug `room.sources(for:)` til alle registreringer på en del, og `room.canonicalID(for:)` til at opløse oprindelige del-ID'er fra fotos og OCR-job. Afviste forslag findes i `room.allSources` og `room.identity.excludedIDs` og har ingen aktiv repræsentant. `room.identity.reviews` og `room.identity.decisions` bevarer de involverede kilde-ID'er. `room.differingFields(for:)` angiver modstridende oplysninger. Eksporten bevarer kildernes oprindelige ID’er, værdier, billedbokse og oprindelse ved uenighed.

## Del et rum eller et projekt

Vælg **Del rumoversigt** fra gennemgangen eller **… → Del projektoversigt** fra projektet. Se rum, antal dele og åbne spørgsmål. Alle originalfotos og metadata i de valgte rum følger med, også ved afviste forslag eller fotos uden fund. Udfyld eventuelt **Registreret af**. Et tomt felt bliver til *Ikke angivet*.

- Vælg **Klargør ZIP → Del fil** for at åbne iOS’ delingsark. Hvis et foto mangler at blive gemt færdigt, skal du først prøve igen i det berørte rum. Andre rum kan afleveres enkeltvis.
- Er analyser i kø, i gang, mislykkede eller ulæselige, kan der mangle fund. Vent, ret problemet eller vælg **Del fil med forbehold**. Ændrer registreringen eller analysen sig inden deling, skal du vælge **Klargør ZIP igen**.

Pak hele arkivet ud og åbn `oversigt.html` i browseren. Kataloget har samme søgeord og kildevalg som appen samt statusfilter, **Usikker bredde**, **Sammenlign** og **Hent liste (JSON)**. Rummets kilder og forbehold ligger under **Rum og kilder**. [Vejledningen i ZIP-filen](../motor/src/export-guide.md) forklarer arbejdsgangen og statusværdierne.

| Fil | Indhold |
| --- | --- |
| `manifest.json` (`unbuilt-navigation/1`) | Projekt, omfang, revision og stier til hvert rums `README.md` og `fotos.json`. Stierne i navigationens JSON-filer starter ved arkivets rod. Efter `#` følger en JSON Pointer. |
| `del-id.json` | Opslag på aktuelt ID og alias. Vælg `roomID` ved flere træf. Et afvist forslag står som `excluded` uden delpas. |
| `rum/<rum-id>/dele/` (`unbuilt-part-passport/1`) | Ét pas pr. aktiv del med kildeværdier, åbne punkter, status, foto- og jobhenvisninger. |
| `dele.csv` | Én række pr. fysisk del med **Projekt-ID**, **Rum-ID**, **Del-ID**, **Dokumentationsstatus** og kilde-ID’er for bredde, type og farve. Mulige formler får præfikset `Tekst ·`. |
| `dele.json` (`unbuilt-delivery/2`) | Som i passet beskriver `documentationStatus` tjeklisten og `resolvedType`, `resolvedColor` og `resolvedWidth` de samlede værdier, metoder, statusser og kilder. Se `sources` for de enkelte observationer. Ved konflikt mangler en fælles værdi. |
| `evidens.json` (`unbuilt-evidence/1`) | Katalogudtræk, foto-ID’er, jobtilstande, modelrevisioner og oprindelige analyseresultater. |
| `originals/`, `spatial/` og `fotos/` | Originalfiler, rumgeometri og dybde samt eksempelfotos og korrekt orienterede JPEG-udsnit til HTML-kataloget. Klik på visningen for at åbne originalen. |

I delpasset har ældre typer med kilden *Billedforslag* stadig status `machine_proposal`. En ukendt oprindelse giver `provenance_unverified` for en oplyst type. `human_confirmed` kan også betyde, at registranten selv har rettet typen. Ved mærkeplader skelner `nameplate.status` mellem bekræftet tekst (`human_confirmed`) og registrantens eget svar (`human_reported`).

I `dele.json` findes `photoAnalysis` både for hele afleveringen og pr. rum. `photoAnalysis.unreadableResults` angiver berørte rum, fotos og job blandt de afsluttede analyser. Disse job tæller også som `done`. Råresultatet er bevaret i `evidens.json`.

Rust læser de valgte rum, fotos, job og observationer i én SQLite-transaktion og streamer filerne til en midlertidig ZIP. Swift danner oversigterne fra samme udtræk. Motoren færdiggør arkivet, før delingsarket får adgang til det.

### DMS46 og den synlige overflade

Det lokale job `segment.visible-surface` bruger `apple-dms46-v1/coreml-2`. Forhåndsvisning og analyse bruger samme kvadrat i det korrekt orienterede foto. `crop.x`, `crop.y` og `crop.side` er pixel i billedrammen `crop.imageWidth` × `crop.imageHeight` med nulpunkt øverst til venstre og højst 2048 pixel på længste led. Udsnittet skaleres til 512 × 512.

`visible-surface/1` bevarer kilde-ID, foto-ID, originalsti, job-ID, revision og op til tre klasser. `coverage` er den andel af udsnittets pixel, modellen tildeler klassen (0–1). Selv ved 100 % dækning kan modellen tage fejl. Analysen siger kun noget om det synlige lag. I delpassets `sources[].visibleSurface` og i `dele.json` under `surfaces` peger `confirmedJobID` og `confirmedTaxonomyID` på det valgte forslag, når det kan genfindes. De øvrige forslag er ubekræftede. HTML og CSV viser valget og dets fotokilde.

Afsluttede analyser fra `apple-dms46-v1/coreml-1` beholder deres revision. Du kan analysere samme udsnit igen med den aktuelle revision. Det tidligere resultat bevares, og registrantens svar ændres kun ved et nyt valg. Et ventende job fra første udgave får den nye revision, når analysen overtager det. `requestedRevision` bevarer den oprindelige bestilling.

Modellen er publiceret sammen med *A Dense Material Segmentation Dataset for Indoor and Outdoor Scene Parsing* af Paul Upchurch og Ransen Niu, ECCV 2022. Apples vilkår for de prætrænede vægte følger med appen som `DMS46-LICENSE.txt`. Rækkefølgen af de 46 klasser følger `dms46` i udgiverens `inference.py` og de tilhørende ID’er i `taxonomy.json`. [Udgivelse, vægte og kilder](https://github.com/apple/ml-dms-dataset/tree/a379a63e9435e32134a465eb31ecb0aefebed985) · [Medfølgende licens](UNBUILT/Models/DMS46-LICENSE.txt) · [Komponenternes vilkår](UNBUILT/Models/DMS46-ACKNOWLEDGMENTS.txt)

Til en ny konvertering skal du åbne `scripts/local-build shell` fra roden og oprette en arbejdsmappe med `mktemp -d "${TMPDIR%/}/job.XXXXXX"`. Kør nedenstående i mappen i et Python 3.11-miljø med `torch==2.7.1` og `coremltools==9.0`. Core ML-modellen tager en Float16-tensor med RGB i kanalrækkefølge og formen `[1,3,512,512]`. Hver kanal skaleres til 0–1 og normaliseres med middelværdierne 0,485/0,456/0,406 og standardafvigelserne 0,229/0,224/0,225. Resultatet er en Int32-maske med klasseindeks og formen `[1,1,512,512]`.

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

Åbn **Indstillinger → Offlineklargøring** på startsiden for at vælge **Hurtige masker · YOLOE**, **Ekstra fund · YOLOv8** og **Mirage** hver for sig under **Modeller i søgeren**. YOLOE og YOLOv8 er slået til fra start. Under **Markér typer** kan du bruge **Vælg typer** til at søge i det danske typekatalog og vælge enkelte typer. Vælg **Alle typer** for at nulstille typevalget. Appen husker valgene for begge søgere. Søgerne skal have mindst én model og én type valgt for at kunne vise forslag.

Mirage er som udgangspunkt slået fra. Hold kameraet stille, når du bruger Mirage. Mirages midlertidige forslag får mærket **· Mirage** på boksen og i fotokameraets **Alle fund**. Det er YOLOE og YOLOv8, der kan føje livefund til RoomPlans tjekliste.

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
export_dir="$(mktemp -d "${TMPDIR%/}/job.XXXXXX")"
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
