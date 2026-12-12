---
version: alpha
name: UNBUILT by Fremtidens Tegnestue
description: En iPhone-feltbog til registrering og genfinding af eksisterende bygningsdele.
colors:
  paper: "#f8f6f0"
  ink: "#27261f"
  secondary: "#635e53"
  primary: "#82451e"
  button-text: "#fffcf7"
  search: "#ece8de"
  dark-paper: "#1b1a17"
  dark-ink: "#f8f6f0"
  dark-secondary: "#c8c3b9"
  dark-primary: "#edb38a"
  dark-button-text: "#241f19"
  dark-search: "#302e29"
  tray: "#262522"
  camera-text: "#ffffff"
typography:
  title: {fontFamily: Georgia, fontSize: 33px, fontWeight: 400}
  heading: {fontFamily: system-ui, fontSize: 20px, fontWeight: 600}
  body: {fontFamily: system-ui, fontSize: 17px, fontWeight: 400}
  action: {fontFamily: system-ui, fontSize: 19px, fontWeight: 600}
  detail: {fontFamily: system-ui, fontSize: 15px, fontWeight: 400}
spacing:
  label-gap: 4px
  related: 8px
  inset: 20px
  action-inset: 18px
  section: 24px
rounded:
  photo: 9px
components:
  record:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
  source:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.secondary}"
    typography: "{typography.detail}"
  primary-action:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.button-text}"
    typography: "{typography.action}"
  record-dark:
    backgroundColor: "{colors.dark-paper}"
    textColor: "{colors.dark-ink}"
    typography: "{typography.body}"
  primary-action-dark:
    backgroundColor: "{colors.dark-primary}"
    textColor: "{colors.dark-button-text}"
    typography: "{typography.action}"
  camera-tray:
    backgroundColor: "{colors.tray}"
    textColor: "{colors.camera-text}"
    padding: "{spacing.action-inset}"
    typography: "{typography.body}"
---

# UNBUILT by Fremtidens Tegnestue

## Overview

Feltbogen skal gøre det muligt at genfinde netop radiatoren ved døren, selv om der hænger en næsten magen til under vinduet. Vægfotoet viser sammenhængen, delkortet viser mål og tilstand, og del-ID’et forbinder dem med afleveringen. [Produktretning og feltprøve](kilder/produktretning-december-2026.md)

## Brugerrejser

**Ved døren** åbner registranten projektet og trykker **Nyt rum**. Hun tager flere vægfotos med **Tag foto** og afslutter med **Færdig**. Hun åbner det sidste foto og ser en pumpe uden markering. Hun trykker **Tilføj del**, skriver *Pumpe ved døren* og gemmer. Pumpen kan nu genfindes under **Dele på fotoet**.

**Ved næste besøg** åbner hun rummet med **Fortsæt i …** eller fra projektet. En ny observation af radiatoren kan sammenholdes med den gamle i **Gennemgå rum → Sammenlign to dele**. Hun kan forstørre begge fotos, kontrollere placering og mål og lade spørgsmålet stå åbent ved tvivl.

**Ved skrivebordet** søger modtageren efter »hvide døre over 80 cm« i det udpakkede materialekatalog. En bredde på 81 cm målt med laser opfylder kravet. En anslået bredde på 81 cm hører under **Usikker bredde**. Modtageren kan sammenligne dørene, åbne originalerne og hente sit udvalg som JSON.

## Colors

[Appens farver](ios/UNBUILT/FeltbogUI.swift) følger systemets udseende i projektlisten, gennemgangen og på delkortet. Rumregistrering, scanning og nærfoto har mørkt tema. Kilder og status er skrevet med ord, fx *Foreslået fra foto* og *Bekræftet af registrant*.

| Funktion | Lyst tema, forgrund på baggrund | Mørkt tema, forgrund på baggrund |
| --- | --- | --- |
| Indhold og overskrifter | ink på paper · 14,05:1 | dark-ink på dark-paper · 16,10:1 |
| Placering, målemetode og kilde | secondary på paper · 5,97:1 | dark-secondary på dark-paper · 9,91:1 |
| Teksthandling | primary på paper · 6,89:1 | dark-primary på dark-paper · 9,46:1 |
| Aktiv primærknap | button-text på primary · 7,28:1 | dark-button-text på dark-primary · 8,88:1 |

## Typography

Georgia markerer projekter, rum og dele. Knapper, felter og kilder bruger systemskriften. Størrelserne i filhovedet er angivet som px og svarer til udgangsstørrelser i pt på telefonen. Dynamic Type skalerer teksten.

| Rolle | Udgangspunkt på iPhone | Eksempel |
| --- | --- | --- |
| title | Georgia 33 pt i gennemgang og på delkort, 34 pt under registrering, 36 pt i projektet | Musiklokale |
| heading | title3, halvfed | Rumnavn på projektets liste |
| body | body | Et åbent spørgsmål |
| action | 19 pt, halvfed, skaleret med headline | Gennemgå rum |
| detail | subheadline | Vestvæg · R-014 |

Målemetoden står ved værdien, fx *81 cm · Målt med målebånd*. Tællere bruger tabulære cifre. Lange navne og knaptekster kan bryde over flere linjer.

## Layout

[Skærmoversigten](#skærmoversigt) følger vejen fra projekt til rum og del. På standardsiderne har indholdet 20 pt indryk og den nederste handlingsgruppe 18 pt. Ved stor skrift får flere knapper hver sin række. Sekundære handlinger i projekt og rum flytter op i det rullende indhold.

## Elevation & Depth

Skillelinjer adskiller rækker på en fælles grundflade. **Til afklaring** har en tonet baggrund. Korte valg, redigering og deling åbner i ark. Originalfotoet fylder skærmen med sort baggrund.

## Shapes

Primærknapper og delkortets foto har 9 pt hjørneradius. Primærknapper er mindst 52 pt høje. Kamerasymbol, plus og mappe adskiller optagelse, manuel registrering og filer. Ved rettelse af fælles type viser afkrydsning og antal, hvilke dele der ændres.

## Components

### Vægfoto og delrække

I rummet vises hele det seneste vægfoto. På en delrække og delkortet kan et udsnit vise det enkelte fund. Et tryk på delkortets foto åbner originalen. I et vægfoto åbnet fra rummet kan man trykke på en prik eller bruge listen **Dele på fotoet**. Listen medtager også manuelle registreringer. **Skjul markeringer** giver frit udsyn. Dobbelttryk eller knib for at zoome.

### Rettelser ved døren

- **Afvis forslag** ved en prik gælder kilden med det viste ID. Ved en sammenlagt del bliver de øvrige observationer stående. **Fortryd** findes under dellisten.
- **Samme bygningsdel?** viser de to fotos, ID’er, placeringer, mål og tilstande. **Samme** samler de to registreringer, hvis de kan forenes. **En anden** holder dem adskilt. **Ved ikke** lader spørgsmålet stå åbent. To detektioner på samme foto kan ikke sammenlægges.
- **Ret fælles type** bevarer ID, placering, fotos og tilstand pr. del. En bekræftet type erstatter det automatisk dannede navn i oversigten. Egne navne bevares.
- Et kontrolmål fra en tilknyttet kilde går forud for et skøn. Ved **Modstridende kontrolmål** står hver bredde med målemetode og kilde-ID. **Ret kontrolmål** åbner valget af den registrering, der skal rettes.

### Når arbejdet skifter tilstand

| Situation | Besked og vej videre |
| --- | --- |
| Første projekt eller tomt rum | **Opret projekt** starter fra forsiden. Ved *Ingen dele registreret* kan man vælge **Tilføj del** og nøjes med et navn. |
| Kameraadgang afvist | **Vælg foto**, **Vælg billedfil** og **Tilføj del** forbliver tilgængelige. **Åbn Indstillinger** fører til kameratilladelsen. En systembegrænsning får sin egen besked. |
| Fotoet kunne ikke gemmes | **Gem igen** bruger samme optagelse. Hvis fotoet stadig venter på at blive gemt, viser rummet **Prøv igen**. Det rum kan først afleveres, når gemningen er færdig. |
| Analysen mangler | **Rumfotos** viser ventende og mislykkede job ved den enkelte original. **Prøv analysen igen** gælder et mislykket job. Ved et ulæseligt resultat kan originalen stadig åbnes. |
| Mangler på tjeklisten | Delen kræver et vægfoto. Tjeklisten kan også kræve et kontrolmål eller nærfoto. **Kan ikke aflæses** opfylder kravet om nærfoto. Ved modstridende mål må registranten afklare konflikten før **Markér dokumenteret**. |
| Aflevering | **Samler oversigt …** vises under klargøring. Ved ændrede data eller fejl skal ZIP-filen klargøres igen. Ved uafsluttede, mislykkede eller ulæselige analyser vises **Del fil med forbehold**. |

### Betjening og afsender

VoiceOver kan læse billedforslag ved fokus, og rumscannerens tjekliste samler navn, placering og status i én oplæsning. Startsiden og **Indstillinger → Om** viser **UNBUILT by Fremtidens Tegnestue**. ZIP-filens læsevejledning anfører **Registreret af**.

## Do's and Don'ts

Hold modelvalg under **Indstillinger** og giv plads til motivet i søgeren. Vis kilde og usikkerhed ved hver oplysning. En markering som **Dokumenteret** gælder registrantens tjekliste. Der kan stadig være åbne spørgsmål og oversete dele.

## Skærmoversigt

### De fem primære skærme

| Skærm | Indhold og handlinger |
| --- | --- |
| **Startside** | **Projekter** og **Opret projekt** er tilgængelige med det samme. Eksempler står for sig. **Fortsæt i …** viser det senest besøgte rum under registrering. Genvejen forsvinder, når rummet kommer til gennemgang eller slettes. |
| **Projekt** | Projektnavn, **Søg i dele** og rum med status og fremdrift. **Nyt rum** gemmer rummet og åbner kameraet, når det er tilgængeligt. **Uden kamera** og **Scan med LiDAR** vises efter udstyr og tilladelser. |
| **Rumregistrering** | Rumnavn, seneste vægfoto, analyser, **Rumfotos** og antal registreringer. **Tilføj del**, **Gennemgå rum**, kamera og billedimport ligger i samme rum. |
| **Rumgennemgang** | Antal dokumenterede dele, **Rumfotos**, op til tre punkter under **Til afklaring** med mulighed for at vise alle, **Fortsæt registrering**, **Tilføj del** og dellisten. Herfra kan man vælge **Sammenlign to dele** eller **Del rumoversigt**. |
| **Bygningsdel** | Navn, ID, placering, foto, status, bredde og tilstand står først. Derefter følger eventuelle observationer, type, note, nærfotos, estimater, farve og overflade. **Ret** åbner registreringen. |

**Søg i dele** kombinerer tekst med rum, type, farve og en nedre grænse for kontrolmål. Listen viser uafklarede mål særskilt ved en breddegrænse. Registrantens gemte pladetekst er søgbar, også fra en tilknyttet kilde. Ubekræftede tekstforslag og *Kan ikke aflæses* er udeladt. **Nulstil** rydder valg og tekst.

### Korte opgaver i den aktuelle sammenhæng

| Flade | Åbnes fra | Valg |
| --- | --- | --- |
| **Fotokamera** | **Nyt rum** eller **Tag foto** | Kameraet bliver åbent mellem vægfotos. Antallet stiger efter gemning. **Færdig** vender tilbage til rummet. |
| **Rumscanning** | **Scan med LiDAR** i projektet eller **Scan rum med LiDAR** i rummet | **Tag billede** gemmer et foto med kameraposition. **Tjekliste** kan vise foreløbige fund. **Vis kun mangler** filtrerer listen og markeringerne. **Afslut scanning** opretter RoomPlans døre og vinduer ud fra slutmålingen. Ved afbrydelse bruges senest gemte foreløbige flader. |
| **Find flere dele** | Et gemt vægfoto | Apple Intelligence kan foreslå navn og placering på understøttede telefoner. Kun bekræftede ekstra forslag opretter dele. **Tilføj del** er også tilgængelig direkte på fotoet. |
| **Mærkeplade** | Et åbent spørgsmål eller **… → Tag nærfoto** | **Tjek ved udgangen** kan udskyde aflæsningen. **Brug foto** gemmer det valgte nærfoto. Sammenhold tekstforslaget med billedet. **Erstat svar** viser det eksisterende og det nye svar før ændring. |
| **Synlig overflade** | **Undersøg overflade** | Rammen og den forstørrede prøve viser det valgte udsnit. Procenten er den andel af udsnittet, modellen tilskriver materialet. Bekræft ét forslag, skriv din egen angivelse eller vælg **Angiv som ukendt**. |
| **Aflevering** | **Del rumoversigt** eller **… → Del projektoversigt** | Se rum, antal, åbne spørgsmål og eventuelle forbehold. **Klargør ZIP** samler katalog, CSV, JSON, delpas og originaler med metadata. **Del fil** åbner iOS’ delingsark. |
| **Offlineklargøring** | **Indstillinger** på startsiden | Den lokale billedpakke kontrolleres. **Modeller i søgeren** og **Markér typer** gælder begge søgere. Gemte rumfotos analyseres med den fulde billedpakke. |

Sletning i feltbogen kræver bekræftelse. **Slet del** omfatter alle delens observationer. **Slet observation** gælder den valgte kilde og dens nærfotos. Et fælles vægfoto bliver i rummet. **Slet foto** i fotovisningen fjerner selve originalen og dens urørte forslag. [Sletning og del-ID’er](ios/README.md#sletning-og-del-id)

### Fra arkitektur til synligt resultat

Registreringen gemmes på telefonen. En gemt original kan ses, mens analysen stadig er i kø. Appen genoptager afbrudte analyser ved genstart. Appen samler katalog, fotos og kildedata fra samme gemte version.

[Arkitekturdiagrammets kald 1–23](openwiki/teknik/arkitekturdiagram.md) · [Aflevering og filformater](ios/README.md#del-et-rum-eller-et-projekt)
