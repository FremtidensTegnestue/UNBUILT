---
type: overview
title: UNBUILT by Fremtidens Tegnestue
description: Start her for at finde UNBUILTs produktidé, arbejdsgang, tekniske muligheder, kilder og åbne feltafprøvninger.
tags: [overview, material-mapping, circular-construction]
sources:
  - id: openwiki-source-01c266091cf87667b8bdccd9
    resource: repo://kilder/koncept-og-arkitektur.md
  - id: openwiki-source-53d02112684669d76984e806
    resource: repo://kilder/modelresearch.md
  - id: openwiki-source-a02a69ed61dd0b0f734c388a
    resource: repo://kilder/primaerkilder.md
  - id: openwiki-source-21c275f24cef3be88c8805ae
    resource: repo://kilder/produktretning-december-2026.md
  - id: openwiki-source-b649006d7b60d27cf9cb42f2
    resource: repo://mockups/index.html
  - id: openwiki-source-23775c3de52f3ab95a13cb8b
    resource: repo://README.md
generated: { by: "codex", at: "2026-12-01T11:19:03.255Z" }
verified:
  - by: openwiki/0.7.3
    at: 2026-12-01T11:19:03.255Z
---

<a id="start-her"></a>

# UNBUILT by Fremtidens Tegnestue

Fremtidens Tegnestue bygger UNBUILT. [Læs om tegnestuen](https://fremtidenstegnestue.dk/om).

UNBUILT er et forslag til en gratis, åben iPhone-app, der skal hjælpe med at finde bygningsdele til muligt genbrug. Målet for december 2026 er, at registranten går én tur gennem rummet, retter de få tvivlsspørgsmål ved døren og afleverer en oversigt, som en kollega kan bruge til at finde hver del. To ens radiatorer på forskellige vægge skal kunne genfindes hver for sig. [Produktretning og feltprøve](koncept/produktretning-december-2026.md)

Wikiens emne er konceptet, som kaldes **ReMaterial** i de to originalnoter. Lokalt feltarbejde uden konto og analyse på telefonen er produktmål. Noterne beskriver fiktive eksempelregistreringer og dokumentationsstudier. Der foreligger endnu ingen afprøvning af den samlede scanner på en iPhone 16 Pro. [Konceptskitse](../kilder/koncept-og-arkitektur.md#L243-L277) · [Afgrænsning](../kilder/koncept-og-arkitektur.md#L590-L620)

## Find dit spørgsmål

| Hvis du vil … | Læs |
| --- | --- |
| vælge hvilken hjælp på iPhone der først skal afprøves i marken | [Produktretning for december 2026](koncept/produktretning-december-2026.md) |
| forstå, hvem en registrering skal hjælpe, og hvor den faglige vurdering begynder | [Formål og målgruppe](koncept/formaal.md) |
| se feltbesøget i musiklokalet og åbne hver af de 15 skærme | [Skærmmockups](feltarbejde/skaermmockups.md) |
| følge en dør fra første rumscanning til brugerens kontrol | [Registrering i bygningen](feltarbejde/registrering.md) |
| finde felter i et materialepas eller indholdet af en projekt-ZIP | [Materialepas og eksport](feltarbejde/materialepas-og-eksport.md) |
| se, hvad der tænkes at køre på telefonen og hvornår | [Lokal arkitektur](teknik/lokal-arkitektur.md) |
| se arkitekturdiagrammet og følge kaldene fra rumscan til aflevering | [Komponenter, sekvensdiagrammer og byggerækkefølge](teknik/arkitekturdiagram.md) |
| undersøge kandidater til genkendelse, tracking og danske beskrivelser | [Modeller og licenser](teknik/modeller-og-licenser.md) |
| følge et objekt gennem ARKit, Vision, lokal modelkørsel og offline aflevering | [Fra kamerabillede til materialepas på iPhone](teknik/modelkoersel-paa-iphone.md) |
| kontrollere checkpoint, rettigheder, eksportbegrænsninger og benchmarktal for en bestemt kandidat | [Hele den tekniske modelresearch](../kilder/modelresearch.md) |
| vurdere overlap med ReUseX og genbrug af eksempelvis House Scan | [Eksisterende løsninger](landskab/eksisterende-loesninger.md) |
| se, hvad der først bør testes i et rigtigt rum | [Udviklingsfaser og afprøvning](udvikling/afproevning.md) |
| kontrollere et udsagn hos den oprindelige afsender | [Kilder og evidens](landskab/kildeoversigt.md) |

## Hvad ved vi allerede?

Apple dokumenterer rumscanning med mål og USDZ-eksport. Det danske ReUseX-forløb har arbejdet med klassifikation og metadata om bygningsdele. Det åbne spørgsmål for UNBUILT er, om telefonen kan kombinere geometri, pålidelige forslag om materialer og genfinding af objekter i én brugbar offline arbejdsgang. Den oprindelige prøve i ét rum omfatter manuel registrering, kontrolmål og en aflevering til en anden person. Decemberforsøget udvider den med to sammenlignelige rum og fælles tidsmåling for registrant og modtager. [Primærkilder](../kilder/primaerkilder.md) · [Feltforsøget](udvikling/afproevning.md)

Modelresearchen prioriterer et pas med rum, originalfoto, mærkeplade og registrantens rettelser. DMS46 og en lille YOLOE-ordliste er de første foreslåede forsøg med automatiske materialer og komponenter. Et valg om videotracking eller tungere sproggenerering kan derefter baseres på fejl og sparet tid i samme rum. [Modelvalg til lokal materialekortlægning](../kilder/modelresearch.md)
