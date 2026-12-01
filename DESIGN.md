---
version: alpha
name: UNBUILT by Fremtidens Tegnestue
description: En iPhone-feltbog til registrering og genfinding af eksisterende bygningsdele.
colors:
  paper: "#fafbf9"
  ink: "#20211e"
  secondary: "#555950"
  primary: "#806747"
  dark-paper: "#000000"
  dark-ink: "#ededeb"
  dark-primary: "#d6c2a5"
typography:
  title: {fontFamily: system-ui, fontSize: 28px, fontWeight: 700}
  heading: {fontFamily: system-ui, fontSize: 20px, fontWeight: 600}
  body: {fontFamily: system-ui, fontSize: 17px, fontWeight: 400}
  action: {fontFamily: system-ui, fontSize: 17px, fontWeight: 600}
  detail: {fontFamily: system-ui, fontSize: 15px, fontWeight: 400}
spacing:
  label-gap: 4px
  related: 8px
  inset: 16px
  section: 24px
rounded:
  photo: 2px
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
    textColor: "{colors.paper}"
    typography: "{typography.action}"
  record-dark:
    backgroundColor: "{colors.dark-paper}"
    textColor: "{colors.dark-ink}"
    typography: "{typography.body}"
  primary-action-dark:
    backgroundColor: "{colors.dark-primary}"
    textColor: "{colors.dark-paper}"
    typography: "{typography.action}"
  camera-tray:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.paper}"
    padding: "{spacing.inset}"
    typography: "{typography.body}"
---

# UNBUILT by Fremtidens Tegnestue

## Overview

Ved døren til et rum skal registranten kunne begynde med ét tryk. På vej ud skal vedkommende kunne skelne radiatoren ved døren fra den under vinduet. Lad vægfoto, placering og registrantens rettelser bære det visuelle udtryk. Giv næste fagperson det samme billede og samme del-ID i afleveringen. [Produktretning og feltprøve](kilder/produktretning-december-2026.md)

Tegnestuens websted bruger en næsten hvid grund, mørk skrift, brun linkfarve, tynde skillelinjer og let afrundede hjørner. Dets skriftrække er Arial, Helvetica, sans-serif. På Om-siden skelner tegnestuen mellem kilder og faglige vurderinger. På telefonen får det en konkret form ved hvert mål og materialeforslag. Systemskrift, trykflader, kamerabetjening og brugen af brun til primærknapper er designvalg for den planlagte app. [Forside](https://fremtidenstegnestue.dk/) · [Om tegnestuen](https://fremtidenstegnestue.dk/om) · [Webstedets typografi, farver og temaer](https://fremtidenstegnestue.dk/_astro/Footer.DkrpGiu_.css)

## Colors

Følg telefonens lyse eller mørke udseende på projekt-, rum- og detaljesider. Farverne for grund, skrift og handling stammer fra webstedets to temaer. I det lyse tema henter kildelinjen sin farve fra webstedets støttetone. I mørkt tema bruges samme skriftfarve til kilde og indhold. Tekstrollen og afstanden angiver forskellen.

| Funktion | Lyst tema, forgrund på baggrund | Mørkt tema, forgrund på baggrund |
| --- | --- | --- |
| Indhold og overskrifter | ink på paper · 15,59:1 | dark-ink på dark-paper · 17,91:1 |
| Placering, målemetode og kilde | secondary på paper · 6,90:1 | dark-ink på dark-paper · 17,91:1 |
| Teksthandling | primary på paper · 5,12:1 | dark-primary på dark-paper · 12,12:1 |
| Fyldt primærknap | paper på primary · 5,12:1 | dark-paper på dark-primary · 12,12:1 |

Over kameraet har bundpanelet altid en dækkende ink-flade med paper-tekst (15,59:1). Her får **Gennemgå rum** en paper-flade med ink-tekst. **Tilføj del** vises som en tekstknap i paper. Derved bevarer knapperne kontrasten foran både et lyst vindue og en mørk væg. Skriv status med ord, eksempelvis *Foreslået fra foto* eller *Bekræftet af registrant*.

## Typography

Brug iOS-systemskriften med Dynamic Type. Frontmatterens px-værdier er formatets notation. På iPhone angiver samme tal de valgte udgangsstørrelser i logiske pt ved standardtekststørrelse. Vælg semantiske tekststile og lad iOS styre skalering og linjeafstand.

| Rolle | iOS-tekststil | Eksempel |
| --- | --- | --- |
| title | title1, fed | Musiklokale |
| heading | title3, halvfed | 2 radiatorer |
| body | body | Radiator ved døren |
| action | headline | Gennemgå rum |
| detail | subheadline | Vestvæg · Del R-014 |

Brug sætningens almindelige store og små bogstaver. Skriv tal med enhed, fx **Bredde 81 cm**, og sæt **Målt med målebånd** lige under. Brug tabulære cifre i tælleren. Lad lange rumnavne, noter og knaptekster bryde over flere linjer. Rækken vokser med teksten.

## Layout

Byg forløbet i én venstrestillet kolonne med iOS-navigation fra projekt til rum til del. Brug **inset** fra sikker kant, **section** mellem arbejdsopgaver, **related** mellem foto og tekst og **label-gap** fra værdi til kilde. Placér primærhandlingen inden for tommelfingerens rækkevidde over det nederste sikre område. Ved stor tekst får knapper hver sin række. Lad lange handlingsgrupper rulle med indholdet, så alle svar stadig kan nås.

| Skærm | Fra top til bund |
| --- | --- |
| Projekt | Projektnavn, rumliste med navn og tilstand, derefter **Start rum**. Har projektet en igangværende tur, er **Genoptag rum** ved det pågældende rum primær. **Start rum** kan stadig vælges. |
| Scanning | Lille, dækkende navnefelt med rummets navn, frit kamerabillede, dækkende bundpanel med *2 mulige dele*, **Tilføj del** og **Gennemgå rum**. Rækkefølgen holder status og handlinger samlet, mens registranten går. |
| Rumgennemgang | Rumnavn og antal, åbne spørgsmål med tilhørende vægfotos, dernæst listen over identificerede dele. Åbn en del for mål, kilder og rettelser. **Del rumoversigt** afslutter forløbet. |
| Aflevering | Vis rum, antal dele og åbne punkter, før iOS-delingsarket åbner den lokale ZIP. Dens læsbare oversigt forbinder hver del med placering, originalfoto og stabilt ID. CSV og JSON bruger samme ID. |

## Elevation & Depth

Læg registreringerne direkte på grundfladen. En tynd systemskillelinje mellem rækker og mere luft før næste rum gør listerne læselige. Brug systemets ark til deling og korte valg. Et åbent ark modtager fokus og sender det tilbage til udløseren ved lukning. Kamerapanelet adskilles af sin dækkende flade. Undlad kortskygger, flydende tællere og dekorativ bevægelse. Ved Reducer bevægelse skifter visningen direkte, og status forbliver læsbar.

## Shapes

Lad dokumentationsfotos have tegnestuens **photo**-radius. Brug iOS-former til knapper, valgmarkeringer og tilbageknap. Symboler som plus og mikrofon kan ledsage **Tilføj del** og **Indtal note**. Giv feltkontroller mindst 44 × 44 pt trykflade og primærhandlingen mindst 52 pt højde. Bevar systemets synlige fokusmarkering samt tryk- og valgtilstande. Giv valgte dele både flueben og oplæselig valgstatus.

## Components

### Vægfoto og delrække

Brug registrantens stedfoto i naturlige farver. En miniature viser hele vægfotoet i en fast ramme med neutral grund ved siderne. Ved tryk åbnes originalen med zoom. Et nærfoto af en mærkeplade knyttes til samme del. Sæt fx **Radiator ved døren** over *Vestvæg · R-014* ved siden af miniaturen. Ved stor tekst flyttes billedet over teksten. Under en gennemgang af mulige dubletter vises begge stedfotos med hver sin placering og ID. Læg det væsentlige i billedteksten, så også en kollega kan genfinde delen.

### Rettelser ved døren

- Ved mulig dublet spørger appen fx **Samme som radiatoren ved døren?** Giv **Samme**, **En anden** og **Ved ikke** lige vægt. Efter en sammenlægning gendanner **Fortryd** begge observationer, ID-relationer og fotos. Bevar adgangen til handlingen i rumgennemgangen.
- Ved fælles type viser **Ret type for 2 dele** de markerede ID’er og placeringer. Begge kan fravælges. Vis antallet før bekræftelse og giv **Fortryd** bagefter. Hver radiator beholder sit ID, sin placering, sine fotos og sin egen tilstand, også bulen på R-014.
- Vis kilde og verificering ved det enkelte felt. Eksempelvis står *Foreslået fra foto* under *Malet træ*. Kun et udtrykkeligt svar må give *Bekræftet af registrant*. En rettelse bevares ved ny analyse. **Ved ikke** lader spørgsmålet stå åbent i eksporten.
- **Indtal note**, indtastning og faste svar som **Kan ikke aflæses** fører til et synligt felt, som kan rettes. Bed om et nærfoto, når det kan afklare antal, placering eller en oplysning aftalt med modtageren.

### Når arbejdet skifter tilstand

| Situation | Besked og vej videre |
| --- | --- |
| Første projekt eller tomt rum | Vis **Opret projekt** eller **Start rum**. Efter en tom scanning står *Ingen dele registreret* ved **Tilføj del**. |
| Kameraadgang afvist | Forklar, at kameraet bruges til vægfotos. Tilbyd **Åbn Indstillinger** og adgang til det gemte rum. |
| Offline eller manglende taleressource | Gem på telefonen. Brug faste svar og tastatur. Ved manglende billedforslag er **Tilføj del** tilgængelig. |
| Telefonen låses undervejs | **Genoptag rum** viser rumnavn og senest gemte antal. Den næste observation føjes til samme rum. |
| Lokal lagring fejler | Vis *Kunne ikke gemme foto* ved den berørte observation. Bevar det afventende foto, når et nyt gemmeforsøg er muligt. Markér først fotoet som gemt efter vellykket skrivning. |
| Eksport tager tid eller fejler | Vis *Samler rumoversigt* og blokér gentagne delinger under arbejdet. Ved fejl bevares rummet med **Prøv igen**. Lukning af delingsarket fører tilbage til rumoversigten. |

### Betjening og afsender

VoiceOver følger rumnavn, status, delrækker og handlinger i skærmens rækkefølge. Saml hver dels navn, placering og ID til en meningsfuld oplæsning. Annoncér gemt del, fejl og fortrydelse efter brugerens handling. Lad tælleren kunne læses på anmodning, så nye billedforslag ikke afbryder løbende. Giv alle dele en vej gennem listen, også når de kan udpeges på billedet.

På **Om** står **UNBUILT by Fremtidens Tegnestue**. Gentag navnet i den eksporterede rumoversigt og angiv registranten på en selvstændig linje med feltet **Registreret af**. Under scanning optager rummets navn denne plads.

## Do's and Don'ts

Hold kameraet fri til orientering. Saml tvivlsspørgsmål ved udgangen, og lad **Tilføj del** være synlig, når en radiator overses. Udelad dashboard, modelvælger og pynt fra registreringsforløbet. Vis altid hvilken fysisk del en ændring gælder.

**Feltprøve før implementeringen godkendes.** Gå en runde med to ens radiatorer ved hver sin væg. Tilføj en overset del med handsker, ret en fælles type og fortryd en forkert sammenlægning. Gentag i flytilstand efter skærmlås, med tale slået fra, i modlys og med stor tekst og VoiceOver. Lad en kollega finde begge radiatorer alene ud fra eksporten, udpege den ene bule og vise, hvilken oplysning der stadig er ukendt. Sammenhold samlet arbejds- og rettetid med den manuelle fotoliste ved samme antal korrekt afleverede dele. Denne prøve er planlagt. [Feltprøvens sammenligningsgrundlag](kilder/produktretning-december-2026.md)
