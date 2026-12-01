---
type: reference
title: Kilder og evidens
description: Vejviser til originalnoterne, den oprindelige artikel og direkte udvikler-, forsknings- og platformskilder.
tags: [references, evidence, research]
verified:
  - by: openwiki/0.7.3
    at: 2026-12-01T08:25:52.810Z
sources:
  - id: openwiki-source-01c266091cf87667b8bdccd9
    resource: repo://kilder/koncept-og-arkitektur.md
  - id: openwiki-source-a02a69ed61dd0b0f734c388a
    resource: repo://kilder/primaerkilder.md
generated: { by: "codex", at: "2026-12-01T08:25:52.810Z" }
---

# Kilder og evidens

## Oprindelse og læsenøgle

De to indsendte noter er bevaret ordret. Den første beskriver en ønsket app og et fiktivt materialepas. Den anden sammenligner eksisterende løsninger ud fra offentlig dokumentation. Brug noterne til at forstå visionen, og følg udgiverens kilde, når et konkret format, modelvalg eller licensvilkår skal efterprøves. Kildenoten er dateret 1. december 2026. [Koncept og arkitektur](../../kilder/koncept-og-arkitektur.md) · [Eksisterende løsninger](../../kilder/eksisterende-loesninger.md) · [Samlet kildenote](../../kilder/primaerkilder.md)

Udgangspunktet er en delt samtale og artiklen om de danske forsøg med AI til genanvendelse. Projektets senere resultater fremgår af ConTech Labs egen beskrivelse. Dokumentationen og kildekoden belyser forskellige versioner af ReUseX. [Delt samtale](https://chatgpt.com/share/6b0e84c1-d200-83eb-a782-1be65c49e544) · [Byggeri + Arkitektur](https://byggeri-arkitektur.dk/Nyt-vaerktoej-baseret-paa-AI-teknologi-viser-muligheder-for-genanvendelse) · [ConTech Lab](https://molio.dk/om-molio/en-del-af-molio/contech-lab/aktiviteter/pionerprojekter/ai-til-ressourcekortlaegning/ai-for-resource-mapping/)

## Hvilken primærkilde svarer på spørgsmålet?

| Spørgsmål | Kilde og rækkevidde |
| --- | --- |
| Hvilken geometri og hvilke formater stiller Apple til rådighed? | [RoomPlan](https://developer.apple.com/augmented-reality/roomplan/) beskriver rum, mål, USD og USDZ. |
| Hvilke muligheder findes for billedinput til Apples systemmodel? | [WWDC26](https://developer.apple.com/videos/play/wwdc2026/241/) viser lokal billedanalyse og Vision. Skeln mellem lokal behandling og Private Cloud Compute. |
| Hvordan kan en prototype foreslå komponenter eller materialer? | [Ultralytics YOLOE](https://docs.ultralytics.com/models/yoloe/) dokumenterer klasseprompts. [Apple DMS](https://github.com/apple-aiml-research/ml-dms-dataset) dokumenterer 46 materialeklasser og betingelser for data og vægte. |
| Hvilke modeller er relevante for tracking og beskrivelser? | [EdgeTAM](https://github.com/facebookresearch/EdgeTAM) angiver en isoleret mobilmåling. [MLX-modelkortet](https://huggingface.co/mlx-community/Qwen3.5-2B-4bit) beskriver den konkrete kvantiserede Qwen-variant. |
| Hvor findes eksempler på mobile rumscanninger? | [House Scan](https://github.com/rhodydan/house-scan) og [iOS-RoomPlan](https://github.com/Furtado-Lyle/iOS-RoomPlan) viser to iOS-tilgange. [RTAB-Map](https://github.com/introlab/rtabmap) er en selvstændig reference for lokalisering og kortlægning. |
| Hvad kan bruges til at sammenligne klassifikation og eksport? | [ReUseX](https://github.com/pfmephisto/ReUseX) beskriver semantiske punktskyer og eksport. [Rasta](https://github.com/memorylost731/rasta) beskriver separat fotoklassifikation. |
| Hvordan registrerer eller modtager andre aktører materialer? | [Upcycling Forum](https://www.upcyclingforum.dk/platform), [Skop](https://www.skop.app/app-inventaire/) og [Reround](https://reround.fi/en/news/new-inventory-platform/) viser registrering og genfinding. [Reusemate](https://reusemate.com/en/) og [Concular](https://concular.de/) viser rapportering og anvendelse før nedtagning. |

## Hvilken evidens mangler?

Der foreligger ingen måling af den samlede UNBUILT-arbejdsgang på en iPhone 16 Pro i noterne. Udgivernes dokumentation kan heller ikke afgøre, om en professionel modtager kan genfinde og genbruge en registrering efter eksport. Hertil kræves en enhedstest i felten og en faktisk prøveaflevering. [Noternes afgrænsning](../../kilder/koncept-og-arkitektur.md#L612-L618) · [Forslag til afprøvninger](../udvikling/afproevning.md)

[Modelvalg](../teknik/modeller-og-licenser.md) · [Eksisterende løsninger](eksisterende-loesninger.md) · [Start her](../quickstart.md)
