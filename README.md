<p align="center">
  <img src="ios/UNBUILT/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="144" alt="UNBUILT by Fremtidens Tegnestue">
</p>

# UNBUILT by Fremtidens Tegnestue

UNBUILT er en feltbog til iPhone, hvor du uden konto eller net kan registrere og genfinde bygningsdele til bevaring og genbrug.

På vestvæggen i musiklokalet hænger en radiator med en lille bule. Den er 81 cm bred. Under vinduet hænger en anden, næsten magen til. Når du gemmer mål, tilstand og fotos under hver radiators del-ID, kan en kollega genfinde den rigtige radiator.

## Prøv selv i musiklokalet

1. Åbn **Skovvang Skole** under **Eksempler** på startsiden. Tryk på **Gennemgå rum** ved **Musiklokale**. Er rummet allerede til gennemgang, så tryk på rumnavnet.
2. Vælg **Mulig dublet** under **Til afklaring**. Sammenlign fotos, placeringer og kontrolmål. R-014 ved døren er 81 cm bred. R-015 under vinduet er 120 cm bred. Vælg **En anden** for at beholde begge. **Fortryd** findes under dellisten.
3. Åbn **Radiator ved døren** og tryk på fotoet for at se hele væggen. Luk fotoet, gå tilbage og vælg **Del rumoversigt → Klargør ZIP → Del fil**. Gem filen, pak den ud og søg efter `R-014` i `oversigt.html`. Eksempelfotos er mærket særskilt i delpasset.

[Byg og start appen på en Mac](ios/README.md#byg-appen-på-en-mac) · [Prøv med egne fotos](ios/README.md#prøv-med-dine-egne-fotos)

## UNBUILT i felten

Vælg **Opret projekt**, giv det et navn og tryk **Gem**. Vælg derefter **Nyt rum**. Med kameraadgang kan du tage flere vægfotos i træk. Tryk **Tag foto** for hvert motiv og **Færdig**, når du er klar til at gennemgå billederne. Originalerne gemmes på telefonen, mens analyserne kan fortsætte efter optagelsen.

Du kan også begynde **Uden kamera**. Er kameraet utilgængeligt, åbner **Nyt rum** selve rummet. Brug **Vælg foto**, mappeknappen eller **Tilføj del**. Kun delens navn er påkrævet. På startsiden kan du vælge **Fortsæt i …**, hvis det rum, du sidst arbejdede i, stadig er i gang.

*Skærmbillederne og den viste HTML-rapport nedenfor er fra en tidligere udgave. Knapper og placeringer kan afvige fra vejledningen.*

<p align="center">
  <a href="billeder/kameraforslag.webp"><img src="billeder/kameraforslag.webp" width="350" align="middle" alt="Kameraforhåndsvisning på et testfoto fra musiklokalet. Døren og begge radiatorer er markeret med hver sin maske og et navn."></a>
  <a href="billeder/radiator-ved-doeren.webp"><img src="billeder/radiator-ved-doeren.webp" width="300" align="middle" alt="Radiator ved døren, R-014. Appen viser vægfotoet og den målte bredde på 81 cm."></a>
</p>

Søgeren markerer mulige dele med danske navne. Hold kameraet roligt et øjeblik for at se supplerende forslag. På 356 testfotos fandt modellerne 103 af 191 udvalgte genstande. De gav også fejlforslag. Tjek derfor billederne, inden du forlader rummet. [De 84 typer](ios/UNBUILT/Models/BuildingParts.tsv) · [Testfotos og resultater](ios/ModelSources/validering.md)

Åbn det seneste vægfoto eller vælg et under **Rumfotos**. Tryk på en prik og vælg **Åbn delkort** eller **Afvis forslag**. **Dele på fotoet** viser også registreringer uden prik. Mangler en del, kan du tilføje den direkte på fotoet. **Find flere dele** kan give ekstra forslag på en iPhone med iOS 27 og Apple Intelligences lokale billedmodel.

Har din iPhone LiDAR, kan du begynde i projektet med **Scan med LiDAR**. RoomPlan tegner fladerne op undervejs. **Tag billede** gemmer et foto med kameraets placering. Ved normal afslutning kommer RoomPlans dør- og vinduesforslag fra slutmålingen. Afbrydes scanningen, kan de komme fra den senest gemte foreløbige opmåling.

### Er det den samme radiator?

<p align="center">
  <a href="billeder/rumgennemgang.webp"><img src="billeder/rumgennemgang.webp" width="320" align="middle" alt="Rumgennemgangen viser to radiatorer i musiklokalet, en mulig dublet og spørgsmålet om mærkepladen."></a>
  <a href="billeder/mulig-dublet.webp"><img src="billeder/mulig-dublet.webp" width="320" align="middle" alt="To fotos ved siden af hinanden under Samme bygningsdel? Vælg Samme, En anden eller Ved ikke."></a>
</p>

Et sikkert genfund i samme scanning kan samle to observationer under ét del-ID. I **Gennemgå rum** kan du selv vælge **Sammenlign to dele**. **Samme** samler registreringerne, når oplysningerne tillader det. **Ved ikke** lader spørgsmålet stå åbent. Ved **Modstridende kontrolmål** kan du se begge kilder og rette det relevante mål på delkortet.

### Hvad kan du læse af fotoet?

<p align="center">
  <a href="billeder/overflade.webp"><img src="billeder/overflade.webp" width="320" align="middle" alt="DMS46 analyserer et markeret udsnit af vægfotoet for R-014 og viser forslag til den synlige overflade."></a>
  <a href="billeder/maerkeplade.webp"><img src="billeder/maerkeplade.webp" width="320" align="middle" alt="Et tekstforslag fra Apple Vision viser TYPE ZB 9137 og knappen Brug tekstforslag."></a>
</p>

- Brug **Undersøg overflade**, flyt rammen og vælg **Analysér udsnit**. DMS46 viser, hvor stor en del af udsnittet modellen henfører til hver klasse. Selv ved 100 % kan forslaget være forkert. Bekræft ét forslag, skriv din egen angivelse eller vælg **Angiv som ukendt**.
- Vælg **… → Tag nærfoto** for at læse en mærkeplade. Sammenhold Apple Visions tekst med fotoet, før du bruger eller retter den. Projektets **Søg i dele** finder gemt pladetekst som `ZB 9137`. Ubekræftede tekstforslag indgår ikke i søgningen.

### Når kollegaen overtager

<p align="center">
  <a href="billeder/aflevering.webp"><img src="billeder/aflevering.webp" width="320" align="middle" alt="Del rumoversigt viser Musiklokale, to dele, ét åbent spørgsmål og knappen Klargør ZIP."></a>
  <a href="billeder/offline-rapport.webp"><img src="billeder/offline-rapport.webp" width="320" align="middle" alt="Udsnit af den eksporterede HTML-rapport. R-014 står med mål, tilstand, uafklarede felter og et linket vægfoto."></a>
</p>

Før deling viser appen åbne spørgsmål og eventuelle forbehold ved fotoanalyser. **Dokumenteret** betyder, at registranten har markeret delens tjekliste. Kontrollér stadig målemetode, tilstand og usikre forslag. Alle originalfotos og metadata i de valgte rum følger med, også ved afviste forslag og fotos uden fund.

Kollegaen kan åbne `oversigt.html` offline i den udpakkede mappe. Her kan man fx søge efter »hvide døre over 80 cm«, sammenligne udvalget og åbne originalerne. Kun kontrolmål med målebånd eller laser tæller som målmatch. Se **Usikker bredde** for de øvrige kandidater. Arkivets `README.md` viser vejen fra rum og del-ID til delpasset og de enkelte kilder.

[Aflevering og filformater](ios/README.md#del-et-rum-eller-et-projekt) · [Projektwiki](openwiki/quickstart.md) · [Motorens tilstandsdiagram](openwiki/teknik/arkitekturdiagram.md#motorens-tilstande)
