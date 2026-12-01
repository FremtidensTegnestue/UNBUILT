# **Open source-app til intelligent materialekortlægning**

**Med en iPhone 16 Pro og nyere Pro-modeller er det efter min vurdering realistisk at bygge en gratis, offlinebaseret AI-app til ressourcekortlægning af bygninger.** Og det interessante er, at vi ikke behøver at træne alle modellerne selv.

Efter at have undersøgt de tilgængelige teknologier pr. 1. december 2026 ville jeg ikke bygge appen omkring én stor AI-model. Jeg ville kombinere flere specialiserede modeller, der hver især løser en opgave.

Det giver bedre muligheder for at optimere hastighed, præcision, batteriforbrug og hukommelsesforbrug.

## **1. Den tekniske arkitektur**

## **iPhone 16 Pro og nyere**

RGB-kamera · LiDAR · Apple Silicon

**RoomPlan / ARKit**

3D-model og dimensioner

**YOLOE-26**

Bygningskomponenter

**Materiale-AI**

Overflader og materialetyper

**EdgeTAM**

Segmentering og tracking

**Lokal multimodal sprogmodel**

Beskrivelser, observationer og materialeforslag

**Lokalt materialekatalog**

Fotos, dimensioner, placering, materialer og tilstand

PDF

Excel

JSON

3D

Al analyse foregår lokalt på telefonen

Ingen servere, intet abonnement, ingen API-nøgler og ingen løbende udgifter til AI-inferens.

## **2. De bedste modeller og teknologier til projektet**

Her er mit udvalg, hvor jeg har prioriteret praktisk anvendelighed på mobilen frem for blot de største og nyeste modeller.

| Model                        | Anvendelse                          | Prioritet |
| ---------------------------- | ----------------------------------- | --------- |
| Apple RoomPlan               | Rum, geometri og dimensioner        | Meget høj |
| Apple ARKit                  | LiDAR og 3D-positionering           | Meget høj |
| YOLOE-26s-seg                | Genkendelse af bygningskomponenter  | Meget høj |
| Apple DMS-46                 | Materialegenkendelse                | Meget høj |
| Meta EdgeTAM                 | Segmentering og objekttracking      | Høj       |
| Qwen3.5-2B 4-bit             | Billedforståelse og beskrivelser    | Meget høj |
| Apple Foundation Models 2026 | Billedanalyse og strukturerede data | Høj       |
| RF-DETR-Seg                  | Fremtidig specialtrænet model       | Høj       |
| Apple Vision                 | Tekst, produktmærker og stregkoder  | Høj       |

### **Apple RoomPlan og ARKit**

[RoomPlanの概要 - 拡張現実 - Apple Developer](https://images.openai.com/static-rsc-4/_I4w7ErWK1eAumZk2Kay0XQPPrRnLLJS0866u2WDTtj93EMOW3C55i5WLEQLS1TNSRC7eHF0FEaisSVNUfls6x2zoZtWUs0tcf6hY2SsWfJmJBkEQiMXSZ3PchrB_rOKaoe2zpJNdDfGCJHQJtR4ksw7GXHCNdDYw8o9UkkjPjo?purpose=inline)

Allerede indbygget i iOS.

Registrerer vægge, døre, vinduer, åbninger, møbler og rummets dimensioner. Understøtter sammenlægning af flere rum til én bygningsmodel og eksport til USDZ.

[Apple RoomPlan](https://developer.apple.com/augmented-reality/roomplan/?utm_source=chatgpt.com)

Det er vores geometriske fundament. Vi behøver ikke udvikle vores egen 3D-scanningsteknologi.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://developer.apple.com\&sz=32)

Apple Developer Documentation+2



### **YOLOE-26 – genkendelse af bygningskomponenter**

[YOLO-World:  A Demo to Real-Time, Zero-Shot Object Detection | DigitalOcean](https://images.openai.com/static-rsc-4/fy__PcGQ1RTqPvcaqm6Rap_ZQ6C5zN-tjpnAO6oHbBq7UyAFr5Rh59nebMoRmAAwXT0NWqamFml-T8QOFERsvdstUK8h081sV4Rg4TzSRxcb49JltJ2sZ_8FcIV-ODWsmu1ELMzEkpw0LbDLqGZ5O14-Q5n__dWuz7cm-Gew1t4?purpose=inline)

Open-vocabulary-modellen gør det muligt at definere en omfattende liste over objekter, vi gerne vil genkende, uden først at specialtræne modellen.

Den understøtter eksport til Core ML med forudberegnede klasse-embeddings.

[YOLOE på Ultralytics](https://docs.ultralytics.com/models/yoloe/?utm_source=chatgpt.com)

Vi kunne udvikle vores egne modelpakker til eksempelvis VVS, elinstallationer, køkkener, vinduer, døre og arkitektoniske detaljer.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://docs.ultralytics.com\&sz=32)

Ultralytics



### **Apple Dense Material Segmentation (DMS)**

[苹果公司 发布 Dense Material Segmentation dataset (DMS) 数据集, 应用在 材料分割、场景解析 领域](https://images.openai.com/static-rsc-4/n651p-bIHCrIwRkm5W0XAnLzE0OPGd-XGTylGqw4olMDZVGGtSBUxCx5vNom5z1UHSE6JOptL1RFubUWav4eE5J-zrSsycob_8fbA4IvZtJXptE94SF88WbvcHIT5_smr7r-opIpMG7s57nCRwvcyxHxBEVFM5Cv1V_RAvN3MZs?purpose=inline)

En specialiseret model, der identificerer materialer på pixelniveau frem for blot at genkende objekter.

- 46 materialeklasser.
- 44.000 træningsbilleder.
- 3 millioner annotationer.
- Modelvægte på 170 MB.

[GitHub og modelvægte](https://github.com/apple-aiml-research/ml-dms-dataset?utm_source=chatgpt.com)

Modellen er fra 2022 og dermed ikke den nyeste, men den er et interessant udgangspunkt, fordi den specifikt er trænet til materialer. Den skal konverteres og testes i Core ML.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://github.com\&sz=32)

apple-aiml-research/ml-dms-dataset · GitHub



### **Meta EdgeTAM**

[\[May 2025\] AI & Machine Learning Monthly Newsletter 💻🤖 | Zero To Mastery](https://images.openai.com/static-rsc-4/oo-jSh8Dc8LTa5NJ_9t-Oear2bDb4PBTMLwCARvfPzk0Tu6XtJ1hf6aVZ81cj7NvOWuRW-hXFU6VM_VIaViLg6TueRMWdLqNHWcU2QSxJU5Tkchow6w5VndQi-iGdaxm_WFnubfDy1RdVJuflGP3l6if-73JWRM8BBCKVObfLQM?purpose=inline)

En mobiloptimeret variant af SAM 2 til segmentering og tracking.

- Apache 2.0-licens.
- Officiel Core ML-eksport.
- Dokumenteret 16 FPS på iPhone 15 Pro Max.

[GitHub](https://github.com/facebookresearch/EdgeTAM?utm_source=chatgpt.com)

Den er særlig interessant, fordi brugeren kan trykke på eksempelvis en radiator, hvorefter appen kan følge og afgrænse den, mens kameraet bevæges. Den kan også hjælpe med at undgå dobbeltregistreringer, når den kombineres med 3D-positionering.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://github.com\&sz=32)

GitHub+1



### **Qwen3.5-2B – den lokale AI-assistent**

[@prithivMLmods on Hugging Face: "The Qwen3.5 Multimodal Understanding Demo, powered by Qwen3.5-2B, is now…"](https://images.openai.com/static-rsc-4/fb-7ucwybdeW5_JlcWqWe3JG7man6Hb0YAiMiDJRvP5wj9IYBbQxiwO5Ie2KVXMgny10RlB52L3W40JugLuJAcey7lWmLw7oKH0IudO2a5e9eW0KRnnTIQ_ExY175VEzetg-zfpi9N543AqMEGUxF8a573w97BA9trTBrtlo3gw?purpose=inline)

En lille multimodal sprogmodel fra 2026, der både kan analysere billeder og generere tekst.

- 2 milliarder parametre.
- 4-bit MLX-version.
- Download på cirka 1,75 GB.
- Apache 2.0-licens.

[Download færdigkvantiseret model](https://huggingface.co/mlx-community/Qwen3.5-2B-4bit?utm_source=chatgpt.com)

Den kan eksempelvis modtage et nærbillede af en dør sammen med de dimensioner, som LiDAR har registreret, og generere et forslag til en dansk beskrivelse. Der findes allerede iOS-projekter, der anvender modellen lokalt.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://huggingface.co\&sz=32)

Hugging Face+2



## **3. En vigtig nyhed fra Apple i 2026**

Med iOS 27 understøtter Apples **Foundation Models Framework også multimodale prompts med billeder**.

Det betyder, at vi potentielt kan bruge den indbyggede Apple Intelligence-model til en del af billedforståelsen, uden at brugeren behøver downloade en separat sprogmodel.

Den understøtter desuden strukturerede data, OCR og stregkodegenkendelse.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://developer.apple.com\&sz=32)

Apple Developer+2



Jeg ville derfor gøre sprogmodellen udskiftelig, så brugeren kan vælge mellem Apples systemmodel, Qwen og fremtidige open-weight-modeller.

## **4. Hvor meget skal brugeren downloade?**

Jeg ville bygge en modelmanager direkte ind i appen.

## **Modelbibliotek**

Offline

Forslag til appens modelmanager

**Bygningsgenkendelse – YOLOE**

Døre, vinduer, inventar og installationer

50 MB

**Materialegenkendelse – DMS**

Overflader og materialetyper

170 MB

**Segmentering – EdgeTAM**

Afgrænsning af objekter

25 MB

**Qwen3.5-2B 4-bit**

Avanceret billedforståelse og beskrivelser

1.75 GB

**Skadesgenkendelse**

Valgfri specialmodel til synlige skader

40 MB

**Facadegenkendelse**

Valgfri model til udendørs registrering

50 MB

Samlet modeldownload

# **2.00 GB**

&#x20;Offline efter installation

Interaktivt estimat. Qwen-størrelsen og de oprindelige DMS-vægte er dokumenteret; øvrige pakkestørrelser er foreløbige budgetter.

Apple understøtter allerede download, kompilering og installation af Core ML-modeller direkte på brugerens enhed. Det er altså en officiel funktionalitet, vi kan bygge videre på.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://developer.apple.com\&sz=32)

Apple Developer Documentation



## **5. Hvordan appen kunne se ud**

Arbejdstitel: **ReMaterial** – Open Source Building Scanner.

## **ReMaterial**

Aktivt projekt

**Ejendom 01 · Stueetagen**

Scanner

Objekter

# **14**

Materialetyper

# **6**

Gulvareal

# **18,4 m²**

Foto

Scan

Katalog

Eksport

Konceptskitse med fiktive registreringer, ikke en eksisterende app.

Brugeren går rundt i bygningen og scanner rummene. Appen foreslår automatisk materialer og bygningskomponenter. Ved usikkerhed bliver brugeren bedt om at tage et nærbillede eller bekræfte materialet.

## **6. Automatisk registrering af materialer**

Jeg ville begynde med følgende materialekategorier:

Træ

Beton

Tegl

Natursten

Glas

Stål

Aluminium

Kobber

Messing

Gips

Keramik

Plast

Linoleum

Vinyl

Tekstil

Isolering

Asfalt

Komposit

Dette er en foreslået taksonomi til appen, ikke en liste over kategorier, som én eksisterende model nødvendigvis kan identificere pålideligt.

Derudover ville jeg have en omfattende taksonomi for selve bygningskomponenterne, herunder radiatorer, blandingsbatterier, håndvaske, toiletter, køkkenelementer, lamper, stikkontakter, vinduesrammer, beslag, dørgreb og ventilation.

Appen skal skelne mellem, **hvad en ting er, og hvad den er lavet af.** Det er to forskellige AI-opgaver.

## **7. Automatisk genererede materialepas**

Hvert registreret objekt får et digitalt materialepas.

[Shaker Style Door, 4 Panel White Painted Pine | Norfolk Reclamation](https://images.openai.com/static-rsc-4/9lKFb3nm1siK-Mf39MIpO-DfZn--F1TCYpxxJjLcNIBH_vOKqN4fTcggjut_GXijF3ZtZvc7OXdSJLDBtRrrXlcaOR1_QCwaKiClu3dTSV432tBKucUGjZVNqpd9UhOVnzDCn8OQFVMVZFeFQv3WNu8rYuzYMY7ButIxax7rHF0?purpose=inline)

M-0027

## **Fyldningsdør**

Stueetage · Rum 03

Afventer bekræftelse

Ældre hvidmalet fyldningsdør med messingfarvet greb og synlige brugsspor.

Højde

**204 cm**

Bredde

**83 cm**

Antal

**1 stk.**

Areal

**1,69 m²**

Materialeforslag

**Malet træ**

Tilstand

**Synlige brugsspor**

Genbrugspotentiale

**Muligt – ikke vurderet**

Miljøscreening

**Ikke udført**

**Dokumentation**

[old door handle closeup on wooden door in beautiful apartment - interior](https://images.openai.com/static-rsc-4/eTfCyDxsJ7qARr_kpCu7_Dg1KPZGjmNNgau2AkzDQDwXKVn3cL6soBEWkUWvAUXpSlSca_gz6yMlWSGWcw3-1RMlu04zcRQhDEx_2SRha_UP-YrkY14rMGoi2WeVMsZAd2-6SKQXZz6f0gBeOgi2JMiyhEckUhR3EQoVXXFlvTGgpOB8uJ6DekvMsQiTa-ep?purpose=inline)

[Door hinged painted over](https://images.openai.com/static-rsc-4/zCXD5xWQ7MEHPeMiSPAdeOCoIb_ZZWxGOZImeLx5-iL7iHS4hVjbcPAMLj3vgeg2PhUwNJ4xVbYpB44GVAXCHM9J6Z6bu70Oi53xw-OlwF0_1mXsBw6MXcyR7KAnHf9pHoCDdSlqXIwj3Jpvy5yjciFD93piVWSdYx69uSS0-6DQUsfqU36XXTgHrYTzobxU?purpose=inline)

[detail close up of old wooden door with cracked white paint](https://images.openai.com/static-rsc-4/V75-MGUV8QV8dNeP2Yae-kqcTAUdKv-CNLcy4XNZ0l806gOAXzenbK2QPikxl_zOxQ4I7SN6fHp_xgwB0U-fJydoncpg2xqbrMuo8h--cMByRnSbf4pZQzB9Ttxd4vZowARH3-YTPfjcj9HxCvtdz86SzDcneVZW3p4TRpbI5Rpb9qnm55bJ4uiG5zO58grr?purpose=inline)

Eksempel på et materialepas med illustrative billeder og fiktive data.

AI'en kan foreslå en beskrivelse af tilstanden, mens LiDAR leverer mål. Alle oplysninger skal kunne rettes manuelt.

Jeg ville desuden gemme dokumentation for, hvilken AI-model der har leveret hver oplysning, og om brugeren har verificeret den.

## **8. Eksport til Upcycling Forum og andre platforme**

Jeg fandt faktisk en interessant udvikling siden den artikel, du sendte.

[Upcycling Forum](https://www.upcyclingforum.dk/platform?utm_source=chatgpt.com) har i dag en platform med materialepas, mobil registrering, markedsplads og API-integration. Det passer rigtig godt til denne idé. Jeg har dog ikke verificeret deres konkrete API-specifikation eller adgangsbetingelser.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://www.upcyclingforum.dk\&sz=32)

Upcycling Forum



Der findes også en gratis dansk ressourcescreening-app, udgivet 17. september 2026, på [selektiv-nedrivning.dk](https://selektiv-nedrivning.dk/?utm_source=chatgpt.com). Den understøtter ZIP-eksport med Excel, CSV og billeder. Den kunne være et interessant referencepunkt for kompatibilitet.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://selektiv-nedrivning.dk\&sz=32)

Fokus på cirkularitet i byggeaffaldsforvaltning



Jeg ville gøre eksporten platformsuafhængig fra begyndelsen.

**ReMaterial-Projekt.zip**

**Materialerapport.pdf**

Komplet rapport med fotos og beskrivelser

**Materialekatalog.xlsx**

Alle registreringer i regneark

**Materialekatalog.csv**

Import til eksterne platforme

**Materialepas.json**

Strukturerede maskinlæsbare data

**Bygningsmodel.usdz**

3D-model af bygningen

**Billeder/**

Originalbilleder og dokumentation

**Plantegninger/**

Rum og komponentplaceringer

IFC, BIM-integration, EPD-opslag og CO₂-beregninger kunne tilføjes senere.

## **9. Hvad kan din iPhone 16 Pro klare?**

Processor

# **A18 Pro**

Neural Engine

# **16 kerner**

Grafikprocessor

# **6 kerner**

3D-scanning

# **LiDAR**

[image](https://www.google.com/s2/favicons?domain=https://support.apple.com\&sz=32)

Apple-support (DK)

Der findes allerede dokumenterede eksempler på hurtig lokal computer vision på iPhone 16 Pro. Apple har eksempelvis målt deres FastViT-modeller til henholdsvis 0,52 og 2,78 millisekunder pr. inferens på netop denne telefon. Det er dog isolerede modelmålinger, ikke hastigheden for en komplet scannerapp.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://developer.apple.com\&sz=32)

Apple Developer



Jeg ville optimere appen ved at lade de små modeller arbejde under scanningen og først aktivere de større modeller, når et objekt skal undersøges nærmere eller en rapport skal genereres.

| Funktion             | Foreslået afvikling          |
| -------------------- | ---------------------------- |
| ARKit og LiDAR       | Kontinuerligt                |
| Objektgenkendelse    | Løbende under scanning       |
| Materialegenkendelse | Udvalgte kamerabilleder      |
| EdgeTAM              | Ved aktiv objekttracking     |
| Qwen                 | Ved registrering af objekter |
| Rapportgenerering    | Efter scanning               |

På den måde undgår vi at have alle modeller aktive i hukommelsen samtidig og reducerer risikoen for overophedning.

## **10. Softwarestack**

| Komponent           | Teknologi         |
| ------------------- | ----------------- |
| Programmeringssprog | Swift 6           |
| Brugergrænseflade   | SwiftUI           |
| Augmented reality   | RealityKit        |
| Scanning            | ARKit + RoomPlan  |
| Computer vision     | Core ML           |
| Multimodal AI       | MLX Swift         |
| Systemets AI        | Foundation Models |
| Modeldistribution   | Hugging Face      |
| Lokal database      | SwiftData         |
| PDF                 | PDFKit            |
| 3D-eksport          | USDZ              |
| Kildekode           | GitHub            |

[MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm?utm_source=chatgpt.com) understøtter allerede kvantiserede sprog- og billedmodeller, modeldownload og struktureret generering.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://github.com\&sz=32)

GitHub



Jeg ville vælge native Swift frem for Flutter eller React Native til den første version. Det giver os direkte adgang til Apples hardware og frameworks. Selve materialedatamodellen og eksportformatet kan holdes platformsuafhængige, så en Android-version kan udvikles senere.

## **11. Open source og licenser**

Det her er vigtigt, hvis vi vil give appen gratis væk til både privatpersoner, virksomheder og kommuner.

| Model                  | Licens                    |
| ---------------------- | ------------------------- |
| Qwen3.5-2B             | Apache 2.0                |
| EdgeTAM                | Apache 2.0                |
| RF-DETR-Seg            | Apache 2.0                |
| Ultralytics YOLOE      | AGPL-3.0 som udgangspunkt |
| Apple DMS-model        | Apples egen licens        |
| Apple DMS-træningsdata | CC BY-NC 4.0              |

[image](https://www.google.com/s2/favicons?domain=https://huggingface.co\&sz=32)

Hugging Face+5

Jeg ville helst udgive kerneprojektet under Apache 2.0 eller MIT. Derfor skal vi især undersøge YOLOE's AGPL-licens og dens kompatibilitet med App Store-distribution.

Et interessant alternativ er **RF-DETR-Seg**, der blev præsenteret ved ICLR 2026. Segmenteringsmodellerne har Apache 2.0-licens, men kræver specialtræning til vores formål, og den native Core ML-eksport er stadig eksperimentel.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://github.com\&sz=32)

GitHub



## **12. Udviklingsplan**

**1**

Fase 1

**Grundlæggende scanner**\
RoomPlan, fotos, rumregistrering, manuel materialeregistrering og eksport.

**2**

Fase 2

**Intelligent scanner**\
Materialegenkendelse, objektgenkendelse, EdgeTAM og lokal multimodal AI.

**3**

Fase 3

**Automatisk materialekortlægning**\
3D-forankring af registreringer, sammenlægning af observationer og automatisk mængdeberegning.

**4**

Fase 4

**Cirkulært byggeri**\
Materialepas, platformintegrationer, BIM, EPD-data og dokumenteret genbrugspotentiale.

**5**

Fase 5

**Egen open source AI-model**\
Specialtrænet materiale- og bygningsmodel baseret på frivilligt delte, fagligt verificerede data.

## **13. Det langsigtede potentiale**

Det mest værdifulde ved projektet kunne faktisk blive vores eget åbne datasæt over byggematerialer.

Når brugerne retter AI'ens forslag, kunne de frivilligt donere anonymiserede og udvalgte materialebilleder og korrekte kategoriseringer til projektet.

På sigt kunne vi udvikle modeller som:

- **ReMaterial-Detect** – bygningskomponenter.
- **ReMaterial-Seg** – byggematerialer.
- **ReMaterial-Condition** – synlige skader og slitage.
- **ReMaterial-VLM** – specialiseret multimodal AI til byggeri.

Alle sammen optimeret til lokal mobilafvikling og med offentligt tilgængelige modelvægte.

## **Min samlede vurdering**

Jeg ville prioritere følgende krav til projektet:

100 % lokal AI-behandling

Gratis app og offentlig kildekode

Ingen brugeroprettelse

Ingen obligatorisk cloudforbindelse

Downloadbare og udskiftelige AI-modeller

Ingen leverandørbinding

Dansk og engelsk brugergrænseflade

Åbne eksportformater

Brugeren ejer alle sine data

iPhone 16 Pro som minimumshardware

Den største udfordring er ikke længere at få AI til at køre på telefonen. Det er at sikre tilstrækkelig præcis materialegenkendelse, korrekt mængdeberegning og sammenkædning af observationer i 3D.

Et kamera kan eksempelvis ikke med sikkerhed afgøre, om der er asbest, PCB, bly eller skjulte konstruktioner bag en overflade. Appen skal være et screenings- og registreringsværktøj, ikke en erstatning for faglige undersøgelser.

Jeg har verificeret modellernes tilgængelighed og dokumentation, men jeg har ikke kørt dem fysisk på en iPhone 16 Pro eller sammenlignet deres præcision på danske bygninger. Modelvalget er derfor et kvalificeret udgangspunkt for en prototype, ikke et færdigt benchmarkresultat.

**Jeg synes, projektet er oplagt som et dansk open source-initiativ inden for AI og cirkulært byggeri.** Kombinationen af LiDAR, lokale AI-modeller og åbne materialepas kan give kommuner, håndværkere, arkitekter og almindelige mennesker et værktøj, som ikke kræver et dyrt softwareabonnement.