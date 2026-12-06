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

## Brugerrejser

**Registranten går sin første runde.** Ved døren vælger hun **Nyt rum med foto** i projektet. Appen gemmer rummet og åbner fotokameraet, når hun har givet adgang. Med LiDAR og hele radiatorfronten i udsnittet kan den almindelige søger vise et omtrentligt mål før **Tag foto**. Hun tager ét vægfoto og kan under **Rumfotos** se, hvad modellen fandt på det gemte billede, fx *Dør · Radiator (2)*. Uden kameraadgang kan hun vælge et foto fra Fotos eller Filer i samme rum. Vil hun måle rummet med LiDAR, begynder hun med **Start rum** og følger væggene. Efter **Afslut scanning** vælger hun **Tilføj del** for at få pumpen ved døren med. På pumpens delkort vælger hun **… → Tag nærfoto → Tjek ved udgangen**. I **Gennemgå rum** finder hun spørgsmålet ved pumpens navn og ID. Ét tryk åbner nærfoto og svaret **Kan ikke aflæses**. Hun kan også dele rumoversigten med spørgsmålet åbent.

**Registranten kommer tilbage.** Hun åbner det gemte rum, vælger **Fortsæt registrering i rummet** og tilføjer et nyt vægfoto. Hvis radiatoren nu optræder to gange, vælger hun **Gennemgå rum → Sammenlign to dele**. Hun vælger de to registreringer og sammenholder ID’er, placeringer og fotos. **Ved ikke** lader spørgsmålet stå åbent. Vælger hun **Samme** ved en fejl, giver **Fortryd** hende begge registreringer tilbage med deres fotos og ID’er.

**Modtageren leder efter en hvid dør over 80 cm.** Registranten tilføjer en dør med placering, vægfoto, synlig farve og en bredde på 81 cm. I projektets **Søg i dele** søger modtageren efter »hvide døre over 80 cm«. Har registranten kun indtastet tallet, står døren under **Ukendt eller ukontrolleret bredde** med teksten **81 cm · Målemetode ikke angivet**. Når registranten vælger målebånd eller laser, vises døren blandt målmatchene med rum, del-ID, bredde, målemetode og farvens kilde. Får modtageren kun ZIP-filen, pakker han den ud, åbner `oversigt.html` og ser, hvor mange af rummets registrerede dele der er markeret. Ved dørens del-ID ser han dens tjeklistestatus, det målte tal og farvens kilde. Han trykker på vægfotoet for at udpege døren.

Ved et sikkert genfund i samme sporede scanning viser **Tjekliste** status for den samme del. Ved tvivl står fundene hver for sig, indtil registranten kan sammenligne i **Gennemgå rum**. Hver scanning har sit eget koordinatsystem. En fælles rumplan og automatisk genkendelse på tværs af besøg samt flere kontrolmål ud over bredde er ønsker til senere. En feltprøve med en registrant og en modtager skal vise, om de kan genfinde den samme del, og hvor lang tid det tager.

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

Se den samlede [skærmoversigt](#skærmoversigt) for indhold, handlinger og navigation.

Byg forløbet i én venstrestillet kolonne med iOS-navigation fra projekt til rum til del. Brug **inset** fra sikker kant, **section** mellem arbejdsopgaver, **related** mellem foto og tekst og **label-gap** fra værdi til kilde. Placér primærhandlingen inden for tommelfingerens rækkevidde over det nederste sikre område. Ved stor tekst får knapper hver sin række. Lad lange handlingsgrupper rulle med indholdet, så alle svar stadig kan nås.

| Skærm | Fra top til bund |
| --- | --- |
| Projekt | Projektnavn, rumliste med navn og tilstand, derefter **Start rum** og **Nyt rum med foto**. Har projektet en igangværende tur, er **Genoptag rum** primær. |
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
| Kameraadgang afvist | Fortsæt i det gemte rum med **Vælg foto**, **Vælg billedfil** eller **Tilføj del**. **Åbn Indstillinger** giver adgang til telefonens kameratilladelse. Ved en systembegrænsning forklarer appen, hvorfor kameraet er utilgængeligt. |
| Offline eller manglende taleressource | Gem på telefonen. Brug faste svar og tastatur. Ved manglende billedforslag er **Tilføj del** tilgængelig. |
| Telefonen låses undervejs | **Genoptag rum** viser rumnavn og senest gemte antal. Den næste observation føjes til samme rum. |
| Lokal lagring fejler | Vis *Kunne ikke gemme foto* ved den berørte observation. Bevar det afventende foto, når et nyt gemmeforsøg er muligt. Markér først fotoet som gemt efter vellykket skrivning. |
| Eksport tager tid eller fejler | Vis *Samler rumoversigt* og blokér gentagne delinger under arbejdet. Ved fejl bevares rummet med **Prøv igen**. Lukning af delingsarket fører tilbage til rumoversigten. |

### Betjening og afsender

VoiceOver følger rumnavn, status, delrækker og handlinger i skærmens rækkefølge. Saml hver dels navn, placering og ID til en meningsfuld oplæsning. Annoncér gemt del, fejl og fortrydelse efter brugerens handling. Lad tælleren kunne læses på anmodning, så nye billedforslag ikke afbryder løbende. Giv alle dele en vej gennem listen, også når de kan udpeges på billedet.

På startsiden står **UNBUILT** med **by Fremtidens Tegnestue** lige under. Navnet står også under **Om**. Gentag navnet i den eksporterede rumoversigt og angiv registranten på en selvstændig linje med feltet **Registreret af**. Under scanning optager rummets navn denne plads.

## Do's and Don'ts

Hold kameraet fri til orientering. Saml tvivlsspørgsmål ved udgangen, og lad **Tilføj del** være synlig, når en radiator overses. Udelad dashboard, modelvælger og pynt fra registreringsforløbet. Vis altid hvilken fysisk del en ændring gælder.

**Feltprøve før implementeringen godkendes.** Gå en runde med to ens radiatorer ved hver sin væg. Tilføj en overset del med handsker, ret en fælles type og fortryd en forkert sammenlægning. Gentag i flytilstand efter skærmlås, med tale slået fra, i modlys og med stor tekst og VoiceOver. Lad en kollega finde begge radiatorer alene ud fra eksporten, udpege den ene bule og vise, hvilken oplysning der stadig er ukendt. Sammenhold samlet arbejds- og rettetid med den manuelle fotoliste ved samme antal korrekt afleverede dele. Denne prøve er planlagt. [Feltprøvens sammenligningsgrundlag](kilder/produktretning-december-2026.md)

## Skærmoversigt

**Feltbesøget** · Startside → Åbn projekter → Projekt → Scan rum → Rumgennemgang → afleveringsark → iOS-delingsark. **Forside** i projektlisten fører tilbage til startsiden. Et gemt rum kan åbnes direkte fra Projekt. Bygningsdel åbnes fra scanning, rumgennemgang eller et søgeresultat. Tilbage fører til det samme rum, den samme delrække eller den samme søgning.

### De fem primære skærme

| Skærm og formål | Indhold fra top til bund | Handling og vej videre |
| --- | --- | --- |
| **Projekter** · Vælg den lokale feltbog til besøget. | Overskrift, lokale projekter med navn, **Opret projekt**. | Tryk på et navn for at åbne Projekt. Første gang er **Opret projekt** primær og åbner det nye projekt efter navngivning. Projektlisten giver også adgang til **Offlineklargøring** og **Om**. |
| **Projekt** · Begynd ved døren, genoptag en tur eller genfind en del. | Projektnavn, **Søg i dele**, rum med navn og tilstand. | **Nyt rum med foto** gemmer et nyt rum og åbner det almindelige fotokamera ved kameraadgang. **Start rum** gemmer rummet og åbner scanneren, når telefonen understøtter LiDAR og kan bruge eller bede om adgang til kameraet. **Genoptag rum** åbner det gemte rum. Tryk på et gennemgået rum for at åbne Rumgennemgang. **Del projektoversigt** åbner afleveringsarket for alle rum. |
| **Scan rum** · Registrér rummet, mens registranten går. | Scanneren viser kameraet med RoomPlans konturer, billedforslag, antal gemte fotos og flader samt **Tjekliste** for de fundne dele. Efter scanning viser rummet navn, tæller, **Tilføj del** og **Gennemgå rum**. | **Tag billede** gemmer ét foto med kameraposition. **Vis kun mangler** filtrerer tjeklisten og statusmarkeringerne i søgeren. **Afslut scanning** gemmer de seneste flader og vender tilbage til samme rum. Her kan registranten vælge et foto, tilføje en overset del manuelt eller åbne de gemte fund med **Gennemgå rum**. |
| **Rumgennemgang** · Få antal og placering til at stemme, inden rummet afleveres. | Rumnavn, antal dokumenterede af de registrerede dele, delrækker med status, placering og ID, åbne spørgsmål og **Del rumoversigt**. | Besvar spørgsmål på stedet eller lad dem stå åbne. Tryk på en del for at se eller rette den. I et tomt rum er **Tilføj del** primær. **Del rumoversigt** åbner afleveringsarket for dette rum. Tilbage til Projekt viser rummets aktuelle tilstand. |
| **Bygningsdel** · Identificer én fysisk del og ret dens oplysninger. | Navn, rum, placering og del-ID, dokumentationsstatus, vægfoto og eventuelle nærfotos, derefter mål med enhed og målemetode, type, tilstand og note. Vis et LiDAR-estimat med dets foto og et eventuelt kontrolmål med dets egen metode. | **Markér dokumenteret** vises, når delens tjekliste er opfyldt. **Ret** åbner feltet på stedet. **Gem** fører tilbage til udgangspunktet. Ved **Tilføj del** er rum og kendt placering udfyldt, og **Gem** føjer den nye del til rummet. **Annuller** vender tilbage uden at oprette eller ændre delen. |

**Søgning i Projekt.** Når registranten søger, viser Projekt de fortolkede filtre og resultater med rum, placering og ID. For »hvide døre over 80 cm« vises typen **Dør** og grænsen **Kontrolleret bredde > 80 cm**. Af døre på 79, 80 og 81 cm opfylder kun den sidste breddekravet. Ukendt bredde vises særskilt, og et farvematch fra foto mærkes som forslag. Ved nul træffere kan filtrene rettes på stedet. Luk søgningen for at vende tilbage til rumlisten.

### Korte opgaver i den aktuelle sammenhæng

| Flade | Åbnes fra | Indhold, handling og retur |
| --- | --- | --- |
| **Navn** · tekstfelt i ark | **Opret projekt**, projektnavnet eller rumnavnet | Indtast eller ret navnet. **Gem** åbner det nye projekt eller vender tilbage til den navngivne post. Rummet får et foreløbigt navn ved start og kan omdøbes senere med tastatur eller indtaling. |
| **Nærfoto** · mærkeplade | Et åbent spørgsmål eller Bygningsdel | Del-ID’et viser, hvilken mærkeplade der arbejdes på. Vælg **Tjek ved udgangen**, før der er valgt et foto, eller tag et nærfoto og vælg **Brug foto** eller **Tag om**. **Kan ikke aflæses** gemmer et svar på delen. |
| **Fotovisning** · fuldskærm | Et vægfoto eller nærfoto i Rumgennemgang eller Bygningsdel | Åbn originalen med placering og ID. Zoom for at undersøge fx en mærkning, og luk tilbage til det valgte foto. |
| **Mulig dublet** · spørgsmål i listen | Rumgennemgang, ved de to fund | Sammenhold begge fotos, placeringer og ID’er. Vælg **Samme**, **En anden** eller **Ved ikke**. Bliv i listen med det opdaterede antal. **Fortryd** gendanner observationerne efter sammenlægning. |
| **Fælles type** · markering og kort ark | Vælg dele i Rumgennemgang | Vis valgt type, antal, ID’er og placeringer. Fravælg enkelte dele, og bekræft ændringen. Vend tilbage til samme liste med **Fortryd**. Fotos, placering og individuel tilstand følger fortsat hver del. |
| **Afleveringsark** · forhåndsvisning | **Del rumoversigt** eller **Del projektoversigt** | Vis hvilke rum der deles, antal dele og åbne punkter. **Klargør ZIP** samler en læsbar oversigt, CSV/JSON, delpas og originalfotos. Den gemte tjeklistestatus følger delens ID. Vis status og **Prøv igen** ved fejl. Når filen er klar, åbner **Del fil** iOS-delingsarket. Luk før deling for at vende tilbage til rummet eller projektet. |
| **iOS-delingsark** · systemark | **Del fil** i afleveringsarket | Gem ZIP-filen eller vælg en modtager. Efter deling eller annullering vender registranten tilbage til den oversigt, delingen begyndte fra. Modtageren kan følge placering, del-ID, fotos, rettelser og åbne spørgsmål i filerne uden appen. |
| **Offlineklargøring** · ark før besøget | Projekter | Vis hvilke lokale tale- og billedressourcer der er klar eller mangler. Vælg en tilgængelig modelpakke efter behov, hent ressourcer og se status. Prøv igen efter en afbrudt hentning eller luk til projektlisten. Manuelle fund, tastatur og faste svar er tilgængelige under besøget. Under **Modeller i søgeren** kan YOLOE, YOLOv8 og Mirage vælges hver for sig. **Markér typer** bruger det danske katalog. Begge søgere bruger de gemte valg. |
| **Om** · informationsark | Projekter | Vis **UNBUILT by Fremtidens Tegnestue** og link til tegnestuen. **Luk** vender tilbage til projektlisten. |

**Slet i feltbogen.** Åbn menuen **…** i projektet, rummet eller på delkortet, og vælg **Slet projekt**, **Slet rum** eller **Slet del**. Bekræftelsen viser navnet og hvilke oplysninger der følger med. **Annuller** fører tilbage til samme sted. Efter sletning åbnes den nærmeste visning, hvor registranten kan fortsætte.

På en samlet del sletter **Slet del** alle observationerne. Papirkurven ved en enkelt observation sletter kun denne observation og dens nærfotos. Rummets vægfotos bevares i begge tilfælde. Papirkurven i fotovisningen sletter selve fotoet og forslagene fra det. Registrantens selvstændige rettelser og andre observationer bevares. For et eksempelfoto fjernes tilknytningen til den valgte observation.

**Indtal note** udfylder det samme redigerbare felt som tastatur og faste svar. Registranten kan læse og rette teksten før gemning.

### Fra arkitektur til synligt resultat

| Kald i diagrammet | Det registranten oplever |
| --- | --- |
| 1–6 · Opret eller genåbn, optag og gem | Projekt og Scan rum holder turen i samme rum. Når registranten trykker **Tag billede**, gemmes foto og position lokalt, før billedet analyseres. |
| 7–13 · Analysér og knyt observation til del | Analysekøen arbejder i baggrunden og genoptager uafsluttet arbejde efter afbrydelse. Mulige dele bliver synlige i tælleren og i Rumgennemgang. Registranten kan fortsætte sin runde. |
| 14–18 · Gennemgå og gem valg | Rumgennemgang viser begge fund ved tvivl og gemmer registrantens valg med historik. |
| 19–23 · Byg og del fil | Afleveringsarket samler én gemt version med fotos. iOS-delingsarket giver adgang til den færdige lokale fil. |

[Arkitekturdiagrammets kald 1–23](openwiki/teknik/arkitekturdiagram.md) · [Produktretning og feltforløb](kilder/produktretning-december-2026.md)
