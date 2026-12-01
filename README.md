<p align="center">
  <img src="ios/UNBUILT/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="144" alt="UNBUILT by Fremtidens Tegnestue">
</p>

# UNBUILT by Fremtidens Tegnestue

Du står i musiklokalet og måler radiatoren ved døren til 81 centimeter. Der er en lille bule i fronten. Under vinduet hænger en anden, næsten magen til. Du ved præcis, hvilken af dem du lige har målt. Det skal arkitekten, der sidder med tegningerne om en måned, også kunne se.

UNBUILT er en feltbog til iPhone. Mens du står foran en bygningsdel, samler du placering, fotos og mål under ét ID. Så kan arkitekten og bygherren udpege de døre, radiatorer og håndvaske, der er værd at bevare på stedet eller bruge igen et andet sted.

<p align="center">
  <a href="billeder/radiator-ved-doeren.webp"><img src="billeder/radiator-ved-doeren.webp" width="354" alt="Radiator ved døren, R-014. Appen viser vægfotoet og den målte bredde på 81 cm."></a><br>
  <em>R-014 på musiklokalets vestvæg. Skærmbillede fra appens prøvekatalog på en iPhone 17 Pro-simulator.</em>
</p>

## To fotos af den samme radiator

På en iPhone med LiDAR tegner RoomPlan vægge og åbninger op, mens du går. Swift-appen bruger en lokal Core ML-model til at lægge farve over de bygningsdele, den genkender i kamerabilledet. Ordet »Radiator« dukker op ved radiatoren. Drejer du dig mod døren, skifter forslagene med motivet. Undervejs gemmer appen vægfotos.

Kommer radiatoren med på to fotos fra forskellige vinkler i samme scanning, sammenholder Rust-motoren de to placeringer. Stemmer de overens, kan radiatoren tælle én gang i rumoversigten med begge fotos som dokumentation. Er der tvivl, kan du sammenligne billederne og vælge **Samme**, **En anden** eller **Ved ikke**. Feltbogen gemmer din afgørelse sammen med de oprindelige observationer på telefonen.

## Når kollegaen overtager

Efter besøget kan du aflevere et rum eller hele projektet som en ZIP-fil, også uden net. Dine egne feltfotos følger med som originalfiler. En kollega kan åbne arkivets `README.md`, vælge musiklokalet og følge R-014 fra rumoversigten til delens pas og videre til vægfotoet. Et AI-værktøj kan følge de samme spor gennem `manifest.json` og ID-registeret. Både dine rettelser og de spørgsmål, der stadig står åbne, følger med.

Når arkitekten senere leder efter en radiator til skolens nye øvelokale, kan hun gå direkte til vestvæggen ved døren og undersøge bulen, før R-014 kommer med på tegningen.

**Skal I bygge om?** Fortæl Thais, hvilken bygning I skal kortlægge, og hvad I håber at kunne bruge igen. [Tal med Fremtidens Tegnestue om jeres projekt](https://fremtidenstegnestue.dk/kontakt-os)

## Prøv selv i musiklokalet

1. På en Mac med Xcode skal du installere Rust via rustup og tilføje simulatorens Rust-mål. Åbn `ios/UNBUILT.xcodeproj`, vælg **UNBUILT** og en iPhone-simulator med iOS 17 eller nyere, og tryk **Run**. En fysisk iPhone med LiDAR giver også adgang til rumscanningen. [Byggevejledning til iOS](ios/README.md)
2. Vælg **Åbn projekter → Skovvang Skole → Genoptag rum → Gennemgå rum**. Åbn **Radiator ved døren** og aflæs bredden. Tryk på vægfotoet for at se, hvor R-014 hænger.
3. Luk fotoet, gå tilbage til rumgennemgangen og vælg **Del rumoversigt → Klargør ZIP → Del fil**. Gem filen, pak den ud, og find R-014 igen fra arkivets `README.md`. I prøvekatalogets aflevering er billederne mærket som eksempler.

Arkitekt Thais Espersen og AI- og systemudvikler Mikkel Freltoft Krogsholm står bag Fremtidens Tegnestue. [Mød tegnestuen](https://fremtidenstegnestue.dk/om)

[Projektwiki](openwiki/quickstart.md) · [Se motorens tilstandsdiagram](openwiki/teknik/arkitekturdiagram.md#motorens-tilstande)
