---
type: architecture
title: Fra rumscan til aflevering
description: Komponentdiagram, tre sekvensdiagrammer og byggerækkefølgen for den foreslåede offline iPhone-app.
tags: [architecture, sequence-diagram, on-device, scanning]
sources:
  - id: openwiki-source-ff719cf65cbe9ca0e5e0fc85
    resource: repo://diagrammer/appens-arkitektur.html
  - id: openwiki-source-23775c3de52f3ab95a13cb8b
    resource: repo://README.md
generated: { by: "codex", at: "2026-12-01T10:00:16.174Z" }
verified:
  - by: openwiki/0.7.3
    at: 2026-12-01T10:00:16.174Z
---

# Fra rumscan til aflevering

**UNBUILT by Fremtidens Tegnestue** · [Om tegnestuen](https://fremtidenstegnestue.dk/om)

I det foreslåede design gemmer telefonen først originalfoto og placering. Derefter kan analysekøen foreslå, hvilken bygningsdel billedet viser. Registranten afgør tvivlsspørgsmål og vælger, om projektet skal deles. Diagrammerne kan også åbnes offline med en tekstvisning på smalle skærme. [Åbn HTML-udgaven](../../diagrammer/appens-arkitektur.html)

## Komponenter på telefonen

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

## Kaldene under ét besøg

Læs hver sekvens oppefra og ned. En fuldt optrukket pil viser et kald. En stiplet pil med fyldt spids viser et svar. En stiplet pil med åben spids viser en hændelse, der kan behandles senere.

### A. Start rummet og gem beviserne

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

### B. Omsæt billeder til observationer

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

### C. Afklar tvivl og aflever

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

## Byggerækkefølge

1. **Aflever ét rum manuelt.** Byg SwiftUI, koordinator, lokalt lager og ZIP sammen. Opret to dele, tilføj fotos og ret et felt. Genåbn i flytilstand, og lad en kollega finde begge dele fra eksporten.
2. **Tilføj rumgeometri.** Forbind den fælles AR-session. Gem nøglefotos med placering og vægtilknytning. Afbryd turen og genoptag den på iPhone 16 Pro. Kontrollér sammenlægning og Fortryd med to ens radiatorer.
3. **Prøv én detektor.** Tilføj den vedvarende analysekø og ét modelvalg. Mål genfinding, fejlagtige sammenlægninger, rettetid, varme og hukommelse på telefonen. Sammenlign med den manuelle rumrunde.
4. **Udvid efter feltprøven.** Vælg ét behov til hvert forsøg, eksempelvis læsning af en mærkeplade, synligt materiale, beskrivelse eller fotosøgning. Behold et spor, hvis det sænker samlet arbejdstid for registrant og modtager ved samme dækningsgrad.

[Lokal arkitektur](lokal-arkitektur.md) · [Udviklingsfaser og afprøvning](../udvikling/afproevning.md)
