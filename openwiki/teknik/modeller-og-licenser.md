---
type: reference
title: Modeller og licenser
description: Modelkandidater til komponenter, overflader, tracking og danske beskrivelser samt åbne distributionsspørgsmål.
tags: [models, licensing, on-device]
verified:
  - by: openwiki/0.7.3
    at: 2026-12-01T08:25:52.810Z
sources:
  - id: openwiki-source-83b298251cc23fc4de9dfb17
    resource: repo://kilder/eksisterende-loesninger.md
  - id: openwiki-source-01c266091cf87667b8bdccd9
    resource: repo://kilder/koncept-og-arkitektur.md
  - id: openwiki-source-a02a69ed61dd0b0f734c388a
    resource: repo://kilder/primaerkilder.md
generated: { by: "codex", at: "2026-12-01T08:25:52.810Z" }
---

# Modeller og licenser

Valget afhænger af, hvilket felt i materialepasset modellen skal hjælpe med. En model, der finder en dør i et billede, har stadig ikke fastslået, hvad der ligger under malingen, eller om døren kan genbruges.

| Opgave | Kandidat og dokumenteret udgangspunkt | Hvad bør afprøves? |
| --- | --- | --- |
| Komponenttype | YOLOE-26s-seg kan modtage klasseprompts. [Ultralytics](https://docs.ultralytics.com/models/yoloe/) | Genfinder samme liste eksempelvis radiatorer, dørgreb og håndvaske i flere bygninger? |
| Overflademateriale | Apple DMS skelner 46 materialeklasser. Udgivelsen omfatter cirka 44.000 billeder, tre millioner annotationer og et vægtarkiv på 170 MB. [Apple DMS](https://github.com/apple-aiml-research/ml-dms-dataset) | Kortlæg modellens klasser til feltkategorier, konvertér et konkret checkpoint og sammenlign malede og bare overflader. |
| Afgrænsning over tid | EdgeTAM følger et udpeget objekt gennem video. Forfatterne rapporterer 16 billeder/s på iPhone 15 Pro Max. [EdgeTAM](https://github.com/facebookresearch/EdgeTAM) | Test sporing sammen med rumscanning. Mål tabte spor, dubletter og samlet billedhastighed. |
| Beskrivelse på dansk | Qwen3.5-2B-4bit er en kvantiseret MLX-variant til billed-til-tekst. Apples lokale systemmodel er et andet spor. [Qwen-modelkort](https://huggingface.co/mlx-community/Qwen3.5-2B-4bit) · [Apple WWDC26](https://developer.apple.com/videos/play/wwdc2026/241/) | Giv samme dørfoto og mål til hver kandidat. Markér alle udsagn, som billedet og målingen ikke underbygger. |
| Specialtræning eller mærkning | RF-DETR-Seg er en kandidat til egne objektklasser. Apple Vision er foreslået til tekst, mærker og stregkoder. [RF-DETR](https://github.com/roboflow/rf-detr) · [Modeloversigten](../../kilder/koncept-og-arkitektur.md#L55-L65) | Afprøv eksport til målenheden for den valgte vægtfil. Sammenhold aflæste mærker med et nærfoto. |

## Hvilke vilkår følger med en pakke?

Noten foreslår MIT eller Apache-2.0 til egen kernekode. En beslutning om distribution kræver også kontrol af versioner og vilkår for biblioteker, vægte, træningsdata og originale billeder. Det gælder både den første app og modeller, der hentes bagefter. [Licensovervejelser](../../kilder/koncept-og-arkitektur.md#L511-L530)

- Apple DMS angiver CC BY-NC 4.0 for datasættet og særskilte vilkår for vægtene og de originale fotografier. Undersøg den ønskede brug og distribution for hver del. [DMS-repositoriet](https://github.com/apple-aiml-research/ml-dms-dataset)
- EdgeTAM angiver Apache-2.0 for kode og checkpoints. Qwen-modelkortet angiver Apache-2.0 for den valgte MLX-variant. RF-DETR angiver Apache-2.0 for segmenteringsvarianterne. [EdgeTAM](https://github.com/facebookresearch/EdgeTAM) · [Qwen](https://huggingface.co/mlx-community/Qwen3.5-2B-4bit) · [RF-DETR](https://github.com/roboflow/rf-detr)
- Ultralytics angiver AGPL-3.0 som udgangspunkt og tilbyder også en kommerciel licens. Noterne rejser særskilt spørgsmålet om App Store-distribution og om genbrug af ReUseX-kode under GPL. En distributionsbeslutning for den samlede app er åben. [Ultralytics’ betingelser](https://www.ultralytics.com/license) · [Noten om kombination af projekter](../../kilder/eksisterende-loesninger.md#L192-L218)

[Lokal arkitektur](lokal-arkitektur.md) · [Afprøvning](../udvikling/afproevning.md) · [Start her](../quickstart.md)
