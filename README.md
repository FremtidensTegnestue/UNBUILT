<p align="center">
  <img src="ios/UNBUILT/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="144" alt="UNBUILT by Fremtidens Tegnestue">
</p>

# UNBUILT by Fremtidens Tegnestue

Du står i musiklokalet og måler radiatoren ved døren til 81 centimeter. Der er en lille bule i fronten. Under vinduet hænger en anden, næsten magen til. Du ved præcis, hvilken af dem du lige har målt. Det skal arkitekten, der sidder med tegningerne om en måned, også kunne se.

UNBUILT er en feltbog til iPhone. Mens du står foran en bygningsdel, samler du placering, fotos og mål under ét ID. Så kan arkitekten og bygherren udpege de døre, radiatorer og håndvaske, der er værd at bevare på stedet eller bruge igen et andet sted.

## UNBUILT i felten

<p align="center">
  <a href="billeder/kameraforslag.webp"><img src="billeder/kameraforslag.webp" width="350" align="middle" alt="Kameraforhåndsvisning på et testfoto fra musiklokalet. Døren og begge radiatorer er markeret med hver sin maske og et navn."></a>
  <a href="billeder/radiator-ved-doeren.webp"><img src="billeder/radiator-ved-doeren.webp" width="300" align="middle" alt="Radiator ved døren, R-014. Appen viser vægfotoet og den målte bredde på 81 cm."></a>
</p>

**Kameraforhåndsvisningen** viser, hvordan YOLOE markerer døren og begge radiatorer på et testfoto fra musiklokalet. **I feltbogen** har radiatoren ved døren fået ID’et R-014. På dens kort står der, at bredden på 81 cm er målt med målebånd. Telefonskærmene er fra appen på en iPhone 17 Pro-simulator.

Kameraet og gemte rumfotos kan give forslag blandt 84 typer, fra dørgreb og vandhaner til inventar og solpaneler. Mens du sigter, vises de første forslag med danske navne. Holder du kameraet roligt et øjeblik, kan en ekstra lokal model markere flere dele med stiplede bokse. Begge modeller analyserer også den gemte original. På 356 testfotos steg antallet af genfundne referencegenstande fra 82 til 103 af 191. Falske forslag optrådte på 31 af 258 kontrollerede fraværende typer mod 23 før. En brandslukker bag glas blev stadig overset. [Alle genbrugstyper](ios/UNBUILT/Models/BuildingParts.tsv) · [Testfotos og resultater](ios/ModelSources/validering.md)

På en iPhone med LiDAR tegner RoomPlan vægge og åbninger op, mens du går. Appens lokale billedmodel lægger farve over de bygningsdele, den genkender i kamerabilledet. Drejer du dig mod døren, skifter forslagene med motivet. Tryk på **Tag billede**, når du vil gemme et vægfoto med kameraets placering. Du kan også afslutte opmålingen uden at tage fotos.

### Er det den samme radiator?

<p align="center">
  <a href="billeder/rumgennemgang.webp"><img src="billeder/rumgennemgang.webp" width="320" align="middle" alt="Rumgennemgangen viser to radiatorer i musiklokalet, en mulig dublet og spørgsmålet om mærkepladen."></a>
  <a href="billeder/mulig-dublet.webp"><img src="billeder/mulig-dublet.webp" width="320" align="middle" alt="To fotos ved siden af hinanden under Samme bygningsdel? Vælg Samme, En anden eller Ved ikke."></a>
</p>

**Rumgennemgangen** tæller to dele. R-014 hænger ved døren, R-015 under vinduet, og mærkepladen mangler stadig at blive aflæst. Åbner du **Mulig dublet**, kan du sammenligne de to vægfotos og svare **Samme**, **En anden** eller **Ved ikke**.

Kommer en radiator med på to fotos fra forskellige vinkler i samme scanning, sammenholder Rust-motoren de to placeringer. Stemmer de overens, kan radiatoren tælle én gang i rumoversigten med begge fotos som dokumentation. Feltbogen gemmer din afgørelse sammen med de oprindelige observationer på telefonen.

### Hvad kan du læse af fotoet?

<p align="center">
  <a href="billeder/overflade.webp"><img src="billeder/overflade.webp" width="320" align="middle" alt="DMS46 analyserer et markeret udsnit af vægfotoet for R-014 og viser forslag til den synlige overflade."></a>
  <a href="billeder/maerkeplade.webp"><img src="billeder/maerkeplade.webp" width="320" align="middle" alt="Et tekstforslag fra Apple Vision viser TYPE ZB 9137 og knappen Brug tekstforslag."></a>
</p>

**På R-014** kan du vælge et udsnit af radiatoren. Her klassificerer DMS46 over 99 % af udsnittets pixels som »Maling, puds eller emalje«. Du kan bekræfte forslaget eller selv angive overfladen.

**På en mærkeplade** kan Apple Vision læse en typebetegnelse. I en separat prøveregistrering læser appen »TYPE ZB 9137« fra et testbillede. Med **Brug tekstforslag** kan registranten føje teksten til delens kort.

### Når kollegaen overtager

<p align="center">
  <a href="billeder/aflevering.webp"><img src="billeder/aflevering.webp" width="320" align="middle" alt="Del rumoversigt viser Musiklokale, to dele, ét åbent spørgsmål og knappen Klargør ZIP."></a>
  <a href="billeder/offline-rapport.webp"><img src="billeder/offline-rapport.webp" width="320" align="middle" alt="Udsnit af den eksporterede HTML-rapport. R-014 står med mål, tilstand, uafklarede felter og et linket vægfoto."></a>
</p>

**Del rumoversigt** viser, hvad du afleverer. Her er der to dele og ét åbent spørgsmål. Med **Klargør ZIP** kan du aflevere et rum eller hele projektet, også uden net. Dine egne feltfotos følger med som originalfiler.

**Modtagerens rapport** åbner direkte i en browser. Udsnittet er fra `oversigt.html` i musiklokalets udpakkede prøvearkiv. Her kan kollegaen læse, at R-014 har en lille bule, og åbne vægfotoet.

Arkivets `README.md` viser vejen fra rumoversigten til hver enkelt dels pas. Et AI-værktøj kan følge de samme spor gennem `manifest.json` og ID-registeret. Både dine rettelser og de spørgsmål, der stadig står åbne, følger med.

Når arkitekten senere leder efter en radiator til skolens nye øvelokale, kan hun gå direkte til vestvæggen ved døren og undersøge bulen, før R-014 kommer med på tegningen.

**Skal I bygge om?** Fortæl Thais, hvilken bygning I skal kortlægge, og hvad I håber at kunne bruge igen. [Tal med Fremtidens Tegnestue om jeres projekt](https://fremtidenstegnestue.dk/kontakt-os)

## Prøv selv i musiklokalet

1. På en Mac med Xcode skal du installere Rust via rustup og tilføje simulatorens Rust-mål. Kør `scripts/local-build run` fra projektroden for at bygge og starte appen på projektets egen iPhone-simulator. En fysisk iPhone med LiDAR giver også adgang til rumscanningen. [Byggevejledning til iOS](ios/README.md)
2. Vælg **Åbn projekter → Skovvang Skole → Genoptag rum → Gennemgå rum**. Åbn **Radiator ved døren** og aflæs bredden. Tryk på vægfotoet for at se, hvor R-014 hænger.
3. Luk fotoet, gå tilbage til rumgennemgangen og vælg **Del rumoversigt → Klargør ZIP → Del fil**. Gem filen, pak den ud, og find R-014 igen fra arkivets `README.md`. I prøvekatalogets aflevering er billederne mærket som eksempler.

Arkitekt Thais Espersen og AI- og systemudvikler Mikkel Freltoft Krogsholm står bag Fremtidens Tegnestue. [Mød tegnestuen](https://fremtidenstegnestue.dk/om)

[Projektwiki](openwiki/quickstart.md) · [Se motorens tilstandsdiagram](openwiki/teknik/arkitekturdiagram.md#motorens-tilstande)
