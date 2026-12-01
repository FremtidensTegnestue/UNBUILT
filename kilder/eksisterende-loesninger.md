**Ja – og det mest interessante projekt er faktisk dansk og hedder ReUseX.**

Jeg har fundet frem til, at projektet fra den artikel, du sendte fra 2024, er blevet videreudviklet helt frem til 2026. Der er også offentliggjort forskning og kildekode relateret til projektet.

## **1. ReUseX – LINK Arkitektur**

ReUseX er det projekt, der kommer tættest på vores idé. Det kombinerer:

- Mobil LiDAR-scanning.
- 3D-rekonstruktion af bygninger.
- AI-baseret segmentering.
- Identifikation af byggematerialer og bygningskomponenter.
- Kortlægning af genbrugspotentiale.

Projektet er udviklet i samarbejde med blandt andre LINK Arkitektur, Alexandra Instituttet, Aarhus School of Architecture, Trifork og Upcycling Forum.

Så sent som i juni 2026 afsluttede ConTech Lab et videreudviklingsprojekt baseret på ReUseX.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://linkarkitektur.github.io\&sz=32)

ReUseX+1



[ReUseX-projektets hjemmeside](https://linkarkitektur.github.io/reusex-page/vision-journey/?utm_source=chatgpt.com) · [ConTech Labs projektbeskrivelse](https://molio.dk/om-molio/en-del-af-molio/contech-lab/aktiviteter/pionerprojekter/ai-til-ressourcekortlaegning/ai-for-resource-mapping/?utm_source=chatgpt.com)

### **Det virkelig interessante: Kildekoden er offentlig!**

**pfmephisto / ReUseX**

Open source · C++ · GPL-3.0 eller nyere

Projektet indeholder allerede avanceret behandling af punktskyer, AI-segmentering og 3D-rekonstruktion til genbrug af byggematerialer.

&#x20;11 stjerner 2 forks

Se kildekoden på GitHub

De anvender faktisk flere af de teknologier, vi selv har diskuteret:

| Teknologi           | Anvendelse              |
| ------------------- | ----------------------- |
| YOLO11              | Objektgenkendelse       |
| SAM 3 / 3.1         | Segmentering            |
| RTAB-Map            | 3D-scanning             |
| OpenCV              | Billedbehandling        |
| ONNX Runtime        | AI-inferens             |
| TensorRT            | GPU-acceleration        |
| SQLite              | Lokal projektdatabase   |
| CSV og MaterialEPAS | Eksport og materialepas |

Kildekoden understøtter også automatisk ruminddeling, 3D-rekonstruktion, registrering af vinduer og adskillelse af individuelle objekter.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://github.com\&sz=32)

GitHub+1



**Den afgørende forskel er dog, at deres AI-motor primært er udviklet til desktop- og serverbehandling, ikke til fuldstændig lokal afvikling på en iPhone.**

## **2. Andre eksisterende løsninger**

Der er også en række kommercielle løsninger, som er værd at undersøge.

**Skop – Frankrig**

- Automatisk materialegenkendelse fra billeder.
- Offline-registrering.
- Materialekataloger med billeder.
- PDF- og Excel-eksport.
- Tilgængelig til iPhone og Android.

Jeg har dog ikke kunnet verificere, om selve AI-inferensen foregår offline, eller om det blot er registreringen, der fungerer offline.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://www.skop.app\&sz=32)

Skop+1



[Se Skop](https://www.skop.app/app-inventaire/?utm_source=chatgpt.com)

**Reround – Finland**

Lancerede den 6. oktober 2026 en ny AI-baseret platform, hvor man fotograferer bygningskomponenter, hvorefter AI identificerer dem og indsamler produktdata. Den understøtter også QR-koder, prisestimater og klimaberegninger. Kræver en kundeaftale.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://reround.fi\&sz=32)

Reround



[Se Reround](https://reround.fi/en/news/new-inventory-platform/?utm_source=chatgpt.com)

**Reusemate – Holland**

AI-baseret materialeregistrering, rapportgenerering, CO₂-beregning og markedsplads. Priser fra 450 euro pr. kvartal.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://reusemate.com\&sz=32)

Reusemate



[Se Reusemate](https://reusemate.com/en/?utm_source=chatgpt.com)

**Concular – Tyskland**

En etableret platform til digitalisering af byggematerialer, 3D-scanning, materialepas og genbrug.&#x20;

[image](https://www.google.com/s2/favicons?domain=https://circular-cities-and-regions.ec.europa.eu\&sz=32)

Circular Cities and Regions Initiative+1



[Se Concular](https://concular.de/?utm_source=chatgpt.com)

## **3. Open source-projekter, vi kan bygge videre på**

Jeg har også fundet nogle interessante projekter, som allerede har implementeret dele af den ønskede iPhone-app.

**House Scan**

MIT · Swift · iOS

LiDAR, RoomPlan, etager, rum, inventar, fotos, PDF, JSON og USDZ. Ingen brugerkonto og ingen netværkskode. Et særligt interessant fundament for vores app.\
[GitHub](https://github.com/rhodydan/house-scan?utm_source=chatgpt.com)&#x20;

[image](https://www.google.com/s2/favicons?domain=https://github.com\&sz=32)

GitHub



**RTAB-Map**

Open source · iOS og desktop

Avanceret LiDAR-scanning, punktskyer og SLAM. Har allerede en iPhone-app.\
[GitHub](https://github.com/introlab/rtabmap?utm_source=chatgpt.com) · [App Store](https://apps.apple.com/dk/app/rtab-map-3d-lidar-scanner/id1564774365?utm_source=chatgpt.com)&#x20;

[image](https://www.google.com/s2/favicons?domain=https://github.com\&sz=32)

GitHub



**iOS-RoomPlan**

MIT · SwiftUI

Scanning, organisering og administration af 3D-rum med lokal datalagring.\
[GitHub](https://github.com/Furtado-Lyle/iOS-RoomPlan?utm_source=chatgpt.com)&#x20;

[image](https://www.google.com/s2/favicons?domain=https://github.com\&sz=32)

GitHub



**Rasta**

Python

Genkendelse af 23 byggematerialer, plantegningsanalyse og generering af materialeteksturer.\
[GitHub](https://github.com/memorylost731/rasta?utm_source=chatgpt.com)&#x20;

[image](https://www.google.com/s2/favicons?domain=https://github.com\&sz=32)

GitHub



## **4. Sammenligning**

| Funktion                     | ReUseX                   | Skop        | House Scan | Vores idé |
| ---------------------------- | ------------------------ | ----------- | ---------- | --------- |
| LiDAR                        | Ja                       | ?           | Ja         | Ja        |
| 3D-modeller                  | Ja                       | ?           | Ja         | Ja        |
| AI-materialegenkendelse      | Delvist dokumenteret     | Ja          | Nej        | Ja        |
| Automatisk objektgenkendelse | Ja                       | Ja          | Begrænset  | Ja        |
| 100 % lokal AI               | Ikke dokumenteret på iOS | ?           | RoomPlan   | Ja        |
| Open source                  | AI-motor                 | Ikke fundet | Ja         | Ja        |
| Uden brugerkonto             | CLI                      | Nej         | Ja         | Ja        |
| Downloadbare AI-modeller     | Desktop                  | ?           | Nej        | Ja        |
| Åbne eksportformater         | Ja                       | Ja          | Ja         | Ja        |

*Spørgsmålstegn betyder, at jeg ikke har kunnet verificere funktionen. Vores idé er planlagte funktioner.*

## **5. Jeg ville ikke starte fra bunden**

Jeg ville undersøge muligheden for at kombinere disse fire projekter:

**House Scan**

iPhone-app og brugergrænseflade

**ReUseX**

Algoritmer, materialepas og bygningsanalyse

**EdgeTAM + YOLOE**

Lokal computer vision

**Qwen + Core ML**

Materialeforståelse og beskrivelser

# **ReMaterial**

Gratis, lokal open source-app

iPhone 16 Pro og nyere

Licenserne skal naturligvis afklares, før vi kombinerer kildekoden, især GPL og AGPL.

## **Konklusion**

Pr. 1. december 2026 har jeg **ikke fundet en færdig app, der kombinerer alle vores krav**:

- 100 % lokal AI på iPhone.
- Gratis og open source.
- Ingen brugerkonto eller abonnement.
- Automatisk LiDAR-baseret materialekortlægning.
- Downloadbare, moderne AI-modeller.
- Materialepas med billeder, mål og beskrivelser.
- Fri eksport til andre platforme.

Jeg har undersøgt dokumentationen og de offentlige repositories, men ikke installeret eller testet løsningerne.

Det interessante er, at vi ikke nødvendigvis behøver opfinde ny teknologi. Vi skal i højere grad integrere, mobiloptimere og tilgængeliggøre den eksisterende teknologi.

**Jeg ville især nærstudere ReUseX's kildekode.** Her ligger flere års dansk forsknings- og udviklingsarbejde allerede offentligt tilgængeligt, som potentielt kan spare os for en betydelig del af udviklingsarbejdet.