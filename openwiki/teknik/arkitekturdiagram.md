---
type: architecture
title: Fra rumscan til aflevering
description: Den lokale iPhone-motors tilstande fra rum og fotojob til fysisk bygningsdel og ZIP. Følg kald, fejl og arkivets spor tilbage til originalen.
tags: [architecture, state-machine, scanning, identity, export]
sources:
  - id: openwiki-source-ff719cf65cbe9ca0e5e0fc85
    resource: repo://diagrammer/appens-arkitektur.html
  - id: openwiki-source-f59a948ea61335c574ddb5c5
    resource: repo://ios/UNBUILT/Aflevering.swift
  - id: openwiki-source-a1742e940f6f5c342f44f66b
    resource: repo://ios/UNBUILT/ArchiveNavigation.swift
  - id: openwiki-source-7027ab9620ca1816a8ea5458
    resource: repo://ios/UNBUILT/Bygningsdel.swift
  - id: openwiki-source-9461736e61f914d3571f1143
    resource: repo://ios/UNBUILT/ExportPackage.swift
  - id: openwiki-source-bdc19c3338f30322d826f1de
    resource: repo://ios/UNBUILT/Feltbog.swift
  - id: openwiki-source-87c47907a8c1e2a4af79673a
    resource: repo://ios/UNBUILT/Fotografering.swift
  - id: openwiki-source-bad2e6d7faa73f6331404323
    resource: repo://ios/UNBUILT/LivePartPreview.swift
  - id: openwiki-source-834ae73631576b14cd622e27
    resource: repo://ios/UNBUILT/PartIdentity.swift
  - id: openwiki-source-5b8f96ebbea5f94fedc66190
    resource: repo://ios/UNBUILT/PhotoAnalysis.swift
  - id: openwiki-source-3fc05ced41bf9f7695ba9224
    resource: repo://ios/UNBUILT/Projekter.swift
  - id: openwiki-source-8109d02f457c044460d62a6f
    resource: repo://ios/UNBUILT/RoomScanner.swift
  - id: openwiki-source-935d3d59c129a8adb10574cc
    resource: repo://ios/UNBUILT/Rum.swift
  - id: openwiki-source-8bbe7bc06c6678502aae9675
    resource: repo://ios/UNBUILT/SurfaceAnalysis.swift
  - id: openwiki-source-621875cfc59624dbce4567a1
    resource: repo://ios/UNBUILT/SurfaceView.swift
  - id: openwiki-source-d729c644f26de836dc100d88
    resource: repo://ios/UNBUILT/UNBUILTApp.swift
  - id: openwiki-source-dcfcdf1d74d0bf4da5fd6357
    resource: repo://ios/UNBUILTTests/LivePartPreviewTests.swift
  - id: openwiki-source-df62d7aaaa7e32c74d9c6afe
    resource: repo://ios/UNBUILTTests/PhotoAnalysisTests.swift
  - id: openwiki-source-347bc0e0bc47338998d8f139
    resource: repo://motor/src/capture.rs
  - id: openwiki-source-a2c7e6d0af5eca8f26bef27e
    resource: repo://motor/src/export-guide.md
  - id: openwiki-source-121fe25f54c4c2c88591988c
    resource: repo://motor/src/export.rs
  - id: openwiki-source-25c50cc2971912983e69cc3e
    resource: repo://motor/src/identity.rs
  - id: openwiki-source-916743836a2f32bdfe335d69
    resource: repo://motor/src/store.rs
  - id: openwiki-source-23775c3de52f3ab95a13cb8b
    resource: repo://README.md
generated: { by: "codex", at: "2026-12-01T22:44:45.418Z" }
verified:
  - by: openwiki/0.7.3
    at: 2026-12-01T22:44:45.418Z
---

# Fra rumscan til aflevering

**UNBUILT by Fremtidens Tegnestue** · [Om tegnestuen](https://fremtidenstegnestue.dk/om)

## Motorens tilstande

Et rum kan være gennemgået, mens et fotojob venter og to fund stadig står som en mulig dublet. Appen gemmer rummets status, hvert fotojob og vurderingen af den fysiske del hver for sig. Pilene viser, hvilken handling eller hændelse der ændrer tilstanden. [Rum og katalog](../../ios/UNBUILT/Feltbog.swift#L76-L95) · [Fotojob](../../ios/UNBUILT/LocalMotor.swift#L41-L54) · [Delidentitet](../../ios/UNBUILT/PartIdentity.swift#L13-L30)

### Fra åbent projekt til delingsark

```mermaid
stateDiagram-v2
    state "Registrering i gang" as Aktiv
    state "Valgt rum eller projekt" as Omfang
    state "Pak fra én revision" as Pakning
    state "ZIP klar" as Klar
    [*] --> Projekt : Opret eller åbn projekt
    Projekt --> Aktiv : Start eller genoptag rum
    Projekt --> Gennemgang : Åbn gennemgået rum
    Aktiv --> Aktiv : Gem foto og opret job
    Aktiv --> Gennemgang : Gennemgå rum
    Gennemgang --> Aktiv : Fortsæt scanning
    Gennemgang --> Omfang : Del rumoversigt
    Projekt --> Omfang : Del projektoversigt
    Omfang --> Pakning : Klargør ZIP
    Pakning --> Fejl : Læsning eller skrivning fejler
    Fejl --> Pakning : Prøv igen
    Pakning --> Klar : ZIP færdigskrevet
    Klar --> Delingsark : Del fil
```

**I rummet.** »Start rum« opretter et rum-ID og sætter `ongoing` til sand. »Gennemgå rum« slår flaget fra. »Fortsæt scanning« åbner det samme rum igen. Registranten kan tage eller importere fotos og tilføje en del manuelt. Ved LiDAR-scanning bruger Swift samme ARKit-session til kameraet og RoomPlan. Hver ny scanning har sit eget koordinatsystem inden for rummet. [Projekt og genoptagelse](../../ios/UNBUILT/Projekter.swift#L73-L92) · [Rumgennemgang](../../ios/UNBUILT/Rum.swift#L125-L132) · [Scannerens session](../../ios/UNBUILT/RoomScanner.swift#L65-L91) · [Optagelsens koordinatsystem](../../ios/UNBUILT/RoomScanner.swift#L183-L201)

**Ved aflevering.** Fra rumgennemgangen vælger registranten ét rum, fra projektsiden alle projektets rum. »Klargør ZIP« kalder Swifts `ExportPackage.create`. Gennem `LocalMotor.beginExport` læser Rust én katalogrevision i en SQLite-transaktion og samler de valgte rums originaler, geometri, job og råresultater i en midlertidig fil. Swift bruger samme øjebliksbillede til delpas, registre, HTML og CSV. Rust gør ZIP-filen færdig og omdøber den. Ved fejl rydder Swift det midlertidige forsøg op og viser »Prøv igen«. Først når registranten vælger »Del fil«, får iOS’ delingsark den færdige fil. [Eksportkaldet](../../ios/UNBUILT/ExportPackage.swift#L79-L109) · [Rusts øjebliksbillede](../../motor/src/export.rs#L218-L273) · [Færdig ZIP](../../motor/src/export.rs#L314-L324) · [Deling og nyt forsøg](../../ios/UNBUILT/Aflevering.swift#L52-L83)

### Fra søger til gemt rumfoto

I fotokameraet og RoomPlan-søgeren kan registranten se forslag, mens kameraet er åbent. YOLOE viser hurtigt danske navne og masker. Efter ca. 0,3 sekunders stabilt sigte kan YOLOv8m-OIV7 undersøge et senere billede af samme motiv og tilføje en stiplet boks, fx **Dørgreb**. Ved motivskift forsvinder de gamle forslag. I RoomPlan indgår kameraets placering og retning også i kontrollen. [Søgerens stabilitetskontrol](../../ios/UNBUILT/LivePartPreview.swift#L51-L86) · [Kald til de to modeller](../../ios/UNBUILT/LivePartPreview.swift#L155-L212)

```mermaid
stateDiagram-v2
    state "Søger åben" as Soeger
    state "Original gemt med ét fotojob" as Gemt
    state "Begge modeller på samme billede" as Analyse
    state "Samlet resultat for originalen" as Fund
    [*] --> Soeger
    Soeger --> Soeger : YOLOE viser masker
    Soeger --> Soeger : Stabilt sigte giver supplerende bokse
    Soeger --> Soeger : Nyt motiv rydder forslagene
    Soeger --> [*] : Luk uden foto
    Soeger --> Gemt : Tryk på udløseren
    Gemt --> Analyse : Køen henter jobbet
    Analyse --> Fund : Flet modellernes bokse
    Fund --> [*]
```

Mens du sigter, er der ingen originalfiler eller fotojob fra søgeren. Tryk **Tag foto** i fotokameraet eller **Tag billede** i RoomPlan for at gemme. RoomPlan knytter det valgte kamerabillede til scanningens koordinatsystem. Herefter kører begge modeller på samme billede fra den gemte original. Import af et rumfoto går direkte til denne analyse. Diagrammet viser et gennemført job. Fejl og genoptagelse er vist nedenfor. [Fotokameraets udløser](../../ios/UNBUILT/Fotografering.swift#L473-L487) · [RoomPlans udløser](../../ios/UNBUILT/RoomScanner.swift#L410-L421) · [Den gemte original](../../ios/UNBUILT/PhotoAnalysis.swift#L210-L220) · [Se dørgrebet i begge søgere](modeller-og-licenser.md#dørgrebet-i-simulatoren)

### Fra originalfoto til fysisk del

Diagrammet følger ét fotojob i SQLite og viser ved siden af, hvordan rumkataloget vurderer, om to kilder beskriver samme del. Forbindelsen er det gemte råresultat. Når et detektionsjob er `done`, kan `FieldBook` læse hver boks som en kilde. Et foto med nul bokse bliver også gemt. [Behandling af modellens svar](../../ios/UNBUILT/PhotoAnalysis.swift#L176-L206) · [Fra boks til kilde-ID](../../ios/UNBUILT/Feltbog.swift#L373-L410)

```mermaid
stateDiagram-v2
    state "Ét fotojob i SQLite" as Job {
        [*] --> pending : Original registreret med opgave
        pending --> running : claim
        running --> done : complete med råresultat
        running --> retryable : fail med fejltekst
        retryable --> pending : retry
        running --> pending : Databasen åbnes igen
    }
    state "To kilder i rumkataloget" as Identitet {
        state "Hver sin del" as Adskilt
        state "Mulig dublet" as Tvivl
        state "Én fysisk del" as Samlet
        [*] --> Vurdering
        Vurdering --> Adskilt : Intet match
        Vurdering --> Samlet : Entydigt rumligt match
        Vurdering --> Tvivl : Usikkert eller flere mulige
        Tvivl --> Samlet : Samme
        Tvivl --> Adskilt : En anden
        Tvivl --> Tvivl : Ved ikke
    }
```

**Foto og analyse.** Kamera, billedvælger og LiDAR-nøglefoto leverer billedet til `FieldBook.ingest`. Via Swift-broen `LocalMotor` gemmer Rust først de oprindelige bytes og registreringen i SQLite. Derefter skriver Rust originalfilen atomisk og registrerer foto og job sammen. Afbrydes overdragelsen, færdiggøres den fra de gemte bytes ved næste åbning. Jobbet identificeres af foto-ID, opgave, revision og eventuelt input, eksempelvis et udsnit. [Optagelsens indgang](../../ios/UNBUILT/Feltbog.swift#L315-L349) · [Lagring og genoptagelse](../../motor/src/capture.rs#L90-L195) · [Jobbets identitet](../../motor/src/store.rs#L245-L263)

Swifts `PhotoAnalysis.drain` henter ét ventende job ad gangen. Opgaven bestemmer, hvad appen spørger om. [Modelkald](../../ios/UNBUILT/PhotoAnalysis.swift#L176-L195)

| Kilde | Swift kalder | Gemmer som råresultat |
| --- | --- | --- |
| Rumfoto | YOLOE-26s-seg og YOLOv8m-OIV7 via Core ML | Én liste med kategori, boks og modelkilde for hvert fund. Et tomt resultat er gyldigt. |
| Mærkeplade på en valgt del | Apple Vision OCR | Genkendte tekstlinjer. Registranten kan vælge »Brug tekstforslag«. |
| Udsnit valgt på et kildefoto | DMS46 via Core ML | Forslag til det synlige materiale. Registranten kan bekræfte, angive en anden overflade eller vælge »Angiv som ukendt«. |

Mærkepladens tekst og overfladens værdi kan således ændres i kataloget, mens analysens oprindelige svar følger kilden. [Mærkepladens tekstforslag](../../ios/UNBUILT/Bygningsdel.swift#L335-L349) · [DMS46-udsnittet](../../ios/UNBUILT/SurfaceAnalysis.swift#L212-L231) · [Valg af overflade](../../ios/UNBUILT/SurfaceView.swift#L43-L78)

**Ved analysefejl.** Rust ændrer `pending` til `running` og øger forsøgsnummeret, når Swift henter jobbet. Ved succes gemmer Rust råresultat og `done` i én transaktion. Ved fejl gemmes fejlteksten og `retryable`. Under »Rumfotos« kan registranten læse fejlen for et vægfoto og vælge »Prøv analysen igen«. Det sætter jobbet til `pending`. Ved næste åbning af databasen kommer efterladte `running`-job automatisk tilbage til `pending`, og appen starter køen igen. [Jobovergange](../../motor/src/store.rs#L357-L419) · [Fejlvisning og nyt forsøg](../../ios/UNBUILT/Bygningsdel.swift#L509-L531) · [Gendannelse](../../motor/src/store.rs#L134-L142) · [Appstart](../../ios/UNBUILT/UNBUILTApp.swift#L17-L24)

**Hvilke fund viser samme del?** `FieldBook` genlæser færdige detektioner ved opstart og efter analyse. En boks kan genfindes via foto-ID, job-ID og boksens indeks. `Room.reconcile` sender rummets aktive kilder, tidligere grupper og registrantens svar gennem `LocalMotor.match` til Rust. Motoren sammenligner fund af samme kategori i samme scanningskoordinater. En fælles RoomPlan-flade kan identificere fx et vindue. To nærliggende målte 3D-punkter på samme væg kan også give et stærkt match, når begge mangler flade-ID. Ved radiatorer kan motoren bruge to kalibrerede synsvinkler, når projektionerne overlapper på samme væg, og de to sigtelinjer passer til placeringen. To fund på samme foto holdes adskilt. Konkurrerende eller kun sandsynlige match kan blive til »Mulig dublet«. [Genlæsning](../../ios/UNBUILT/Feltbog.swift#L373-L410) · [Rusts sammenligning](../../motor/src/identity.rs#L106-L193) · [Konkurrerende match](../../motor/src/identity.rs#L255-L335)

**Registranten afgør tvivlen.** »Samme« knytter kilderne til én fysisk del. »En anden« holder dem adskilt. »Ved ikke« lader spørgsmålet stå åbent og blokerer automatisk sammenlægning af parret. Kilderne beholder deres ID, fotos og registrerede værdier, også når kataloget viser én del. »Fortryd« gendanner det forrige svar eller fjerner det første svar og lader motoren vurdere kilderne igen. [Svar og kildebevaring](../../ios/UNBUILT/PartIdentity.swift#L113-L170) · [Fortryd i rumgennemgangen](../../ios/UNBUILT/Rum.swift#L238-L251) · [Eksempel med genåbning og fortrydelse](../../ios/UNBUILTTests/PartIdentityTests.swift#L148-L181)

### Find originalen i det udpakkede arkiv

1. Åbn arkivets `README.md`. Kender du rummet, så følg dets link til `rum/<rum-id>/README.md` og vælg **Åbn delpas**. Kender du del-ID’et, så slå det op i `del-id.json`. Både det aktuelle ID og tidligere ID’er i samme gruppe fører til det samme delpas. Brug rum-ID’et til at vælge mellem flere træf.
2. Åbn delpassets `sources`, og vælg den kilde, du vil kontrollere. `photos[].path` er stien til billedet. For en original peger `originalRef` på dens post i rummets `fotos.json`. Fotoregisteret indeholder også originaler uden fund.
3. I fotoregisteret viser `jobs[]` opgave, status og modelrevision. Følg `jobRef` til jobposten i `evidens.json` og, for et afsluttet job, `resultRef` til råsvaret. Teksten efter `#` er en JSON Pointer fra filens rod. [Arkivets læsevejledning](../../motor/src/export-guide.md) · [Fotoregister og råreferencer](../../ios/UNBUILT/ArchiveNavigation.swift#L149-L185) · [Delpas og ID-opslag](../../ios/UNBUILT/ArchiveNavigation.swift#L189-L219)

## Tidligere arkitekturforslag

De følgende diagrammer gengiver det oprindelige arkitekturforslag med 23 nummererede kald. Det aktuelle kameraforløb er beskrevet i [Fra søger til gemt rumfoto](#fra-søger-til-gemt-rumfoto). Særligt trin 13 samlede match og jobafslutning i ét kald. Den implementerede motor gemmer råresultatet først og kan derefter gendanne katalogets tilknytninger ud fra det. HTML-udgaven af forslaget har tekstvisning på smalle skærme. [Åbn det nummererede forslag](../../diagrammer/appens-arkitektur.html) · [Motorens tilstande](#motorens-tilstande)

### Komponenter på telefonen

Pilene viser, hvem der kalder hvem. Feltkoordinatoren starter optagelse, analyse og eksport. Ved gennemgang læser og retter den projektet direkte i lageret.

```mermaid
flowchart LR
    UI["SwiftUI"] --> K["Feltkoordinator"]
    K --> R["Rumoptagelse"]
    K --> Q["Lokal analysekø"]
    K --> E["Eksport"]
    R --> P["Projektlager"]
    Q --> P
    E --> P
    K --> P
```

Rumoptagelsen bruger én fælles AR-session til RoomPlan og ARKit. Projektlageret samler originalfotos, geometri, observationer, objekt-ID’er, rettelser og jobstatus.

### Kaldene under ét besøg

Læs hver sekvens oppefra og ned. En fuldt optrukket pil viser et kald. En stiplet pil med fyldt spids viser et svar. En stiplet pil med åben spids viser en hændelse, der kan behandles senere.

#### A. Start rummet og gem beviserne

Rumoptagelsen melder først et nøglefoto klar, når både foto og placering er gemt. Under en rumrunde kan optagelsen fortsætte, mens analysen venter på ledig kapacitet.

```mermaid
sequenceDiagram
    participant K as Feltkoordinator
    participant R as Rumoptagelse
    participant P as Projektlager
    participant Q as Analysekø
    K->>P: 1. Opret eller genåbn projekt og rum
    K->>R: 2. Start fælles AR-session
    R->>P: 3. Gem nøglefoto, position og geometri
    P-->>R: 4. Foto og position er gemt
    R--)K: 5. Nøglefoto klar med ID
    K--)Q: 6. Planlæg analyse af det gemte foto
```

#### B. Omsæt billeder til observationer

Køen sammenholder hvert fund med objekter i nærheden. To ens radiatorer på forskellige vægge kan dermed få hvert sit objekt-ID. Ved afbrydelse kan køen finde gemte fotos uden job og genoptage uafsluttede job.

```mermaid
sequenceDiagram
    participant Q as Analysekø
    participant M as Modeladapter
    participant D as 3D-match
    participant P as Projektlager
    Q->>P: 7. Hent næste job, foto og rumgeometri
    Q->>M: 8. Analysér valgt foto eller udsnit
    M-->>Q: 9. Returnér fund og kilde
    Q->>D: 10. Foreslå objekt ud fra rum og placering
    D->>P: 11. Hent objekter i nærheden
    D-->>Q: 12. Match, ny del eller tvivl
    Q->>P: 13. Gem observation, tilknytning og afsluttet job samlet
```

#### C. Afklar tvivl og aflever

Registranten kan bekræfte en tilknytning, vælge en anden del eller lade spørgsmålet stå åbent. Eksporten samler en læsbar rumoversigt, CSV/JSON og originalfotos med stabile ID’er i en lokal ZIP.

```mermaid
sequenceDiagram
    participant UI as SwiftUI
    participant K as Feltkoordinator
    participant E as Eksport
    participant P as Projektlager
    UI->>K: 14. Åbn gennemgang
    K->>P: 15. Hent objekter, tvivl og fotos
    K-->>UI: 16. Vis de to fund ved tvivl
    UI->>K: 17. Vælg samme, anden eller ved ikke
    K->>P: 18. Gem brugerens valg med historik
    UI->>K: 19. Vælg eksport
    K->>E: 20. Byg lokal ZIP
    E->>P: 21. Læs én version med fotos
    E-->>K: 22. ZIP klar på telefonen
    K-->>UI: 23. Vis filen og mulighed for deling
```

### Byggerækkefølge

Forslaget prioriterede manuel aflevering af ét rum, derefter rumgeometri og så én detektor. Videre forsøg skulle afhænge af feltmålinger. [Den oprindelige byggerækkefølge](../../diagrammer/appens-arkitektur.html#byg)

[Lokal arkitektur](lokal-arkitektur.md) · [Udviklingsfaser og afprøvning](../udvikling/afproevning.md)
