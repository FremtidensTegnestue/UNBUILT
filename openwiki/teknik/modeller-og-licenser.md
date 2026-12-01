---
type: reference
title: Modeller og licenser
description: Modelkandidater til komponenter, overflader, tracking og danske beskrivelser samt åbne distributionsspørgsmål.
tags: [models, licensing, on-device]
sources:
  - id: openwiki-source-83b298251cc23fc4de9dfb17
    resource: repo://kilder/eksisterende-loesninger.md
  - id: openwiki-source-01c266091cf87667b8bdccd9
    resource: repo://kilder/koncept-og-arkitektur.md
  - id: openwiki-source-53d02112684669d76984e806
    resource: repo://kilder/modelresearch.md
  - id: openwiki-source-a02a69ed61dd0b0f734c388a
    resource: repo://kilder/primaerkilder.md
  - id: openwiki-source-21c275f24cef3be88c8805ae
    resource: repo://kilder/produktretning-december-2026.md
generated: { by: "codex", at: "2026-12-01T09:14:36.641Z" }
verified:
  - by: openwiki/0.7.3
    at: 2026-12-01T09:17:17.742Z
---

# Modeller og licenser

En brugbar registrering kræver svar på forskellige spørgsmål. Geometri fortæller, hvor døren er. En komponentmodel kan foreslå, hvad genstanden er. En materialemodel kan markere den synlige overflade. Ingen af de tre observationer afgør alene, om døren kan genbruges. Den første prototype kan aflevere et pas med rum, fotos og registrantens egne svar. [Samlet modelresearch med primærkilder](../../kilder/modelresearch.md) · [Forløbet på iPhone](modelkoersel-paa-iphone.md)

| Opgave | Kandidat | Første beslutning i UNBUILT |
| --- | --- | --- |
| Geometri og placering | Apple RoomPlan og ARKit | Brug rumscanning som udgangspunkt, og sammenlign de aftalte mål med kontrolmål. |
| Mærkeplader og stillbilledmasker | Apple Vision | Aflæs koder på nærfotos, og lad brugeren rette objektgrænsen med et tryk. |
| Nye komponentklasser uden egne træningsdata | YOLOE-26s-seg | Prøv en lille, navngivet ordliste til VVS før en større fagpakke. |
| Nye søgeord under besøget | SAM 3 i Apples Core AI-eksport | Find flere instanser på et gemt stillfoto. Mål genfinding og rettetid mod faste YOLOE-klasser. |
| Synlige materialer | DMS46 | Map de 46 klasser til de bredere materialeforslag, modellen kan underbygge. |
| Masker gennem video | EdgeTAM | Sammenlign tidsforbrug og dobbelttælling med at markere ét stillfoto. |
| Tekst fra foto og verificerede felter | Apple Foundation Models, Qwen3.5-2B-4bit eller Gemma 4 E2B | Sammenlign én dansk instruktion med en manuel beskrivelsesskabelon. |
| Specialtrænet komponentmodel | RF-DETR-Seg Nano og Small | Saml mærkede billeder pr. bygningsdel og afprøv på helt andre bygninger. |

## Rummets geometri og objektets afgrænsning

**RoomPlan og ARKit.** RoomPlan omsætter kamera og LiDAR til parametriske flader og objekter. Flere rum kan dele AR-session og samles i et `CapturedStructure` til USDZ. En separat 2D-maske kræver billedkoordinater, kameradata og pålidelig dybde for at kunne placeres i dette rum. I Apples undersøgelser var præcision og genfinding ca. 95 % for vægge/vinduer og 90 % for døre, vurderet ved 2D-overlap. Afvigelsen på dørbladets højde eller bredde i centimeter kræver kontrolmål. [RoomPlan-research og API-rute](../../kilder/modelresearch.md#roomplan-og-arkit-binder-billeder-til-mål) · [Apples målinger](https://machinelearning.apple.com/research/roomplan)

**Vision.** OCR og stregkoderegistrering kan bevare rå tekst eller kode knyttet til nærfotoet. På iOS 27 kan registranten også afgrænse en del i et stillbillede med punkt, boks eller streg og rette masken løbende. `GenerateIterativeSegmentationRequest` kræver en modelressource, som hentes før første brug. En korrekt maske kan stadig have ukendt materialetype. [Apple om billedanalyse](https://developer.apple.com/videos/play/wwdc2026/237/)

**EdgeTAM.** Metas model kan følge en udpeget instans gennem video. Forfatterne rapporterer 15,7 billeder/s (ca. 16) på iPhone 15 Pro Max og 72,3 J&F på SA-V val. Metas offentlige Core ML-script skriver billedencoder, promptencoder og maskedekoder. Det omfatter ikke videohukommelsen, og den undersøgte promptwrapper fører kun punktinput videre. En særskilt konvertering fra Jutsu Studio inkluderer hukommelse og propagator og måler ca. 49 ms pr. sporet billede på M4. På iPhone 16 Pro skal der stadig måles tabte spor, spidsbelastning og forveksling af ens dele under en rumscanning. [EdgeTAM og de to Core ML-veje](../../kilder/modelresearch.md#edgetam-følger-et-udpeget-objekt-gennem-video)

## Komponenter og overflader

**YOLOE-26s-seg.** På udviklingsmaskinen kan `yoloe-26s-seg.pt` bruge enten klassenavne eller eksempelbokse fra et referencefoto. Ved statisk Core ML-eksport bliver valget indbygget. Hver fagpakke kan levere instansmasker, bokse og score for sine egne klasser på telefonen. Et nyt søgeord kræver en ny eksport. Den separate promptfri variant bruger sit eget ordforråd. På LVIS minival ved 640 pixels angiver udgiveren 30,8/28,6 i detektions-mAP for tekst/visuel prompt under dens non-E2E-protokol. Test maskerne særskilt på danske installationer. [YOLOE-protokol og eksport](https://docs.ultralytics.com/models/yoloe/)

**SAM 3 på iPhone.** Apple viser tekststyret segmentering af et stillfoto gennem Swift-klassen `ImageSegmenter`. Standardeksporten til iOS bruger 336 × 336 pixels, billedencoder på fire bit, tekstencoder på seks bit og en detektor i FP16. Prøv en ny søgning efter radiatorer på et allerede gemt foto og optæl oversete små dele samt ekstra rettelser. Metas vægte kræver adgang og accept af særlige licensvilkår. Der er fortsat ingen feltmåling af den samlede scanner på iPhone 16 Pro. [Apples eksport og Swift-eksempel](https://github.com/apple/coreai-models/blob/c60dd01cae66c13d7b016037da606f4e14d26fb3/models/sam3/README.md) · [Metas vægte](https://huggingface.co/facebook/sam3)

**DMS46.** Apples vægtarkiv på 170 MB indeholder `DMS46_v1.pt`. Modellen giver en af 46 labelværdier pr. pixel på et RGB-foto. Originalkoden bruger længste side 512, ImageNet-normalisering og en bestemt liste af indekser i taksonomien. Bevar denne rækkefølge ved konvertering til Core ML. Datasættet omfatter ca. 44.000 billeder på tværs af træning, validering og test og tre millioner polygonannotationer. På DMS-test var pixelkorrektheden 72,9 %, den gennemsnitlige klassekorrekthed 58,5 % og mIoU 42,0 %. Modellen samler metal i én kategori og maling/puds/emalje i en anden. På en malet dør med metalgreb er træsort, underlag og legering separate åbne spørgsmål. [DMS46, taksonomi og målinger](../../kilder/modelresearch.md#dms46-foreslår-den-synlige-overflade)

**RF-DETR-Seg.** De prætrænede checkpoints følger COCO-klasser. Egne komponenter kræver typisk nye instansmasker og træning. Nano ved 312 × 312 giver 40,3 i COCO maske-AP og tager 3,4 ms, Small ved 384 × 384 giver 43,1 og tager 4,4 ms. Alle tider gælder NVIDIA T4 med TensorRT, FP16 og batch 1. Medium til 2XLarge øger både opløsning og rapporteret maske-AP. Den eksperimentelle iOS-rute eksporterer direkte til en Core ML-pakke med fast form. Sammenlign efterbehandlede bokse, klasser og masker mod PyTorch, især for små beslag med score tæt på en beslutningsgrænse. [Alle seks varianter](../../kilder/modelresearch.md#rf-detr-seg-lærer-faste-komponentklasser) · [Eksportkontrakt](https://rfdetr.roboflow.com/latest/exports/coreml/)

## Danske observationer

**Apple Foundation Models.** Den lokale systemmodel kan på iOS 27 modtage billede og tekst og give et struktureret udkast. Tjek `availability` og `supportsLocale` og behold en manuel beskrivelse, når modellen eller sproget er utilgængeligt. Vælg den lokale model eksplicit til offlinebrug. Private Cloud Compute bruger servere. OCR og stregkoder kan aflæses gennem Vision og gives til modellen som allerede identificerede data. [Apples modellag](https://developer.apple.com/videos/play/wwdc2026/241/) · [Dansk, enhed og systemversion](../../kilder/modelresearch.md#apple-foundation-models-skriver-forslag-til-passet)

**Qwen3.5-2B-4bit.** Brug snapshot af den billedkyndige MLX-variant og `MLXVLM` med den tilhørende billedprocessor. De ca. 1,75 GB dækker filer inklusive vægte og tokenizer. Den lokale proces skal desuden have plads til billeder, kontekst og beregninger. Qwens oprindelige 2B-model scorer 84,5/85,4 på OCRBench med/uden thinking. Den kvantiserede iPhone-variant skal bedømmes på konkrete danske felter. Mål tid til første svar, maksimal hukommelse og tid brugt på rettelser. En velformet datastruktur kan stadig indeholde fagligt forkerte udsagn. [Snapshot, Swift-vej og sammenligningsgrundlag](../../kilder/modelresearch.md#qwen-giver-en-lokal-udskiftelig-billed--og-sprogmodel)

**Gemma 4 E2B.** Googles iPhone-eksempel beskriver lokal inferens med LiteRT-LM og en fil på ca. 2,6 GB. Modelkortet angiver Apache-2.0. Sammenlign med Qwen, den lokale Apple-systemmodel og en fast regel om manglende mærkning. Giv dem det samme foto og mål, om et foreslået spørgsmål sparer et genbesøg. [Googles iPhone-demo](https://github.com/google-ai-edge/litert-samples/blob/5655af8f38bedd9c7915e2bde8d64de5b2b95f26/samples/platforms/ios/README.md) · [Modelkort](https://gemma.ai/models/gemma-4/model-card/)

## Referencer til andre udviklingsspor

ReUseX forbinder YOLO11, SAM 2/2.1 samt en SAM 3.1-rute gennem ONNX og TensorRT med behandling af punktskyer. Det giver et grundlag for sammenligning på arbejdsstationen. Apple FastViT er et muligt udgangspunkt til en klassifikator af udskårne objektfotos. Rasta er et Python-værktøj med billedmodel gennem Ollama eller en OpenCV-reserve for 23 materialekategorier. RTAB-Map, OpenCV, ONNX Runtime, TensorRT og SQLite er softwarekomponenter med hver sin rolle. Skades- og facadepakker samt ReMaterial-Detect, -Seg, -Condition og -VLM optræder som udviklingsidéer uden navngivne checkpointfiler i projektet. [Undersøgte referenceprojekter og facade-data](../../kilder/modelresearch.md#hvad-kan-genbruges-fra-de-øvrige-spor)

EmbeddingGemma 2 kan bruges til at rangere lignende fotos ved mulige dubletter. Modellerne WildDet3D og MAOAM giver forskningsreferencer for henholdsvis rumlig udpegning og brugerens valg af overflade. På produktsiden findes de konkrete feltforsøg og dokumentationen for, hvilke dele der kører på en server. [Teknologispor og feltprøve](../koncept/produktretning-december-2026.md)

## Hvilke vilkår følger med en pakke?

Noten foreslår MIT eller Apache-2.0 til egen kernekode. En beslutning om distribution kræver også kontrol af versioner og vilkår for biblioteker, vægte, træningsdata og originale billeder. Det gælder både den første app og modeller, der hentes bagefter. [Licensovervejelser](../../kilder/koncept-og-arkitektur.md#L511-L530)

- Apple DMS angiver CC BY-NC 4.0 for datasættet og særskilte vilkår for vægtene og de originale fotografier. Undersøg den ønskede brug og distribution for hver del. [DMS-repositoriet](https://github.com/apple-aiml-research/ml-dms-dataset)
- EdgeTAM angiver Apache-2.0 for kode og checkpoints. Qwen-modelkortet angiver Apache-2.0 for den valgte MLX-variant. RF-DETR angiver Apache-2.0 for segmenteringsvarianterne. [EdgeTAM](https://github.com/facebookresearch/EdgeTAM) · [Qwen](https://huggingface.co/mlx-community/Qwen3.5-2B-4bit) · [RF-DETR](https://github.com/roboflow/rf-detr)
- Ultralytics angiver AGPL-3.0 som udgangspunkt og tilbyder også en kommerciel licens. Noterne rejser særskilt spørgsmålet om App Store-distribution og om genbrug af ReUseX-kode under GPL. En distributionsbeslutning for den samlede app er åben. [Ultralytics’ betingelser](https://www.ultralytics.com/license) · [Noten om kombination af projekter](../../kilder/eksisterende-loesninger.md#L192-L218)

[Lokal arkitektur](lokal-arkitektur.md) · [Afprøvning](../udvikling/afproevning.md) · [Start her](../quickstart.md)
