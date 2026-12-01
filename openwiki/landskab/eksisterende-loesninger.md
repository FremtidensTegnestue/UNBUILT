---
type: comparison
title: Eksisterende løsninger
description: Danske og internationale referencer for scanning, materialepas, feltregistrering og mulige kodegenbrug.
tags: [landscape, reuse, integration]
sources:
  - id: openwiki-source-83b298251cc23fc4de9dfb17
    resource: repo://kilder/eksisterende-loesninger.md
  - id: openwiki-source-a02a69ed61dd0b0f734c388a
    resource: repo://kilder/primaerkilder.md
  - id: openwiki-source-21c275f24cef3be88c8805ae
    resource: repo://kilder/produktretning-december-2026.md
generated: { by: "codex", at: "2026-12-01T09:14:36.641Z" }
verified:
  - by: openwiki/0.7.3
    at: 2026-12-01T09:14:36.641Z
---

# Eksisterende løsninger

## ReUseX er det nærmeste danske sammenligningsgrundlag

I februar 2024 beskrev Byggeri + Arkitektur et værktøj, der kunne beregne arealer af gulv, vægge og loft. Materialeklassifikation var på det tidspunkt en ambition. ConTech Labs forløb fra oktober 2025 til juni 2026 nåede længere med en kravspecifikation og en brugerflade til klassifikation og registrering af dimensioner, materiale og tilstand. Projektet afprøvede også indtastning med tale. ConTech Lab omtaler den offentlige kode som en tidligere version. [Artiklen fra 2024](https://byggeri-arkitektur.dk/Nyt-vaerktoej-baseret-paa-AI-teknologi-viser-muligheder-for-genanvendelse) · [ConTech Labs projektbeskrivelse](https://molio.dk/om-molio/en-del-af-molio/contech-lab/aktiviteter/pionerprojekter/ai-til-ressourcekortlaegning/ai-for-resource-mapping/)

Det offentlige ReUseX-repository er især relevant for semantiske 3D-punktskyer og eksport til CSV og MaterialEPAS. CUDA og TensorRT er mulige beregningsmiljøer. Det er fortsat uafklaret, om de relevante trin kan gennemføres lokalt på en iPhone. Et afgrænset første forsøg kunne sammenligne, hvordan ReUseX og et UNBUILT-eksempel repræsenterer én dør med placering, antal og materiale. Direkte kodegenbrug kræver desuden kontrol af licensen for den konkrete revision. [ReUseX](https://github.com/pfmephisto/ReUseX) · [Kildenoten](../../kilder/primaerkilder.md#L13-L15)

## Hvilke dele kan undersøges hver for sig?

| Reference | Dokumenteret udgangspunkt | Muligt forsøg for UNBUILT |
| --- | --- | --- |
| [House Scan](https://github.com/rhodydan/house-scan) | MIT-licenseret iPhone-scanning med LiDAR, uden konto og uden netværkskode. | Scan ét rum, eksportér det og undersøg, hvordan et materialepas kan knyttes til et objekt. |
| [iOS-RoomPlan](https://github.com/Furtado-Lyle/iOS-RoomPlan) | SwiftUI, RoomPlan, SwiftData og USDZ under MIT. | Vurdér arbejdsgangen for lagring og genåbning af en rumscanning. |
| [RTAB-Map](https://github.com/introlab/rtabmap) | Bibliotek og applikation til lokalisering og kortlægning. | Sammenlign genfinding af en komponent fra to kameravinkler. |
| [Rasta](https://github.com/memorylost731/rasta) | Plantegningsanalyse og fotoklassifikation af 23 materialer med en separat analysebackend. | Sammenlign taksonomien med de danske feltkategorier. |

## Andre måder at løse feltopgaven på

Skops registrant tager et foto, får et kategoriforslag og følger en kort række felter om bl.a. antal, tilstand og mål. Flere fotos kan knyttes til en placering. Skop annoncerer offline billedgenkendelse og efterfølgende synkronisering til Manage. Det præciserer den tidligere kildenote om feltarbejde uden forbindelse. Reround viser en brugerkontrolleret arbejdsgang fra foto til produktdata og en fysisk QR-kode. [Skops feltforløb](https://www.skop.app/app-inventaire/) · [Skop om offline billedgenkendelse](https://www.skop.app/bet-amo-reemploi) · [Reround](https://reround.fi/en/news/new-inventory-platform/)

Loopfront viser, hvilke felter en kortlægning kræver, og lader en anden person stå for verifikation. Brugeren kan vælge lokaliteter og generere en rapport med registreringer og fotos. I en sammenlignende prøve kan modtageren få samme opgave på tværs af produkterne, eksempelvis at finde to ens radiatorer på hver sin væg. [Loopfront om verifikation](https://knowledgebase.loopfront.com/knowledge/tek17-and-breeam-nor-surveys) · [Eksport med fotos](https://knowledgebase.loopfront.com/knowledge/loopfront-reuse-export) · [UNBUILTs foreslåede feltprøve](../koncept/produktretning-december-2026.md)

Reusemate beskriver upload af tegninger og fotos til blandt andet materiale- og CO₂-rapporter. Concular beskriver kortlægning før nedtagning og formidling af komponenter. Upcycling Forum er relevant på modtagersiden, fordi platformen dokumenterer materialepas, mobil registrering og API. En konkret integration skal efterprøves med dens felter og adgangsvilkår. [Reusemate](https://reusemate.com/en/) · [Concular](https://concular.de/) · [Upcycling Forum](https://www.upcyclingforum.dk/platform)

Landskabsnoten bygger på læsning af dokumentation. Dens forfatter fandt ingen færdig løsning med hele den ønskede kombination og havde ikke installeret eller testet produkterne. Derfor er lokal AI, kontoafhængighed og eksport spørgsmål til en sammenlignende afprøvning, når dokumentationen ikke giver svar. [Undersøgelsens afgrænsning](../../kilder/eksisterende-loesninger.md#L220-L234)

[Kilder og evidens](kildeoversigt.md) · [Afprøvning](../udvikling/afproevning.md) · [Start her](../quickstart.md)
