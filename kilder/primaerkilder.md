# Primærkilder til UNBUILT
Læst 1. december 2026. Beskrivelserne gengiver udgivernes dokumentation. Der er ikke gennemført feltforsøg, licensvurdering af en samlet app eller afprøvning af leverandørernes løsninger.
## Oprindelse
De to [konceptnoter](koncept-og-arkitektur.md) og [noter om eksisterende løsninger](eksisterende-loesninger.md) er bevaret i den indsendte ordlyd. Noternes afsæt er [den delte samtale](https://chatgpt.com/share/6b0e84c1-d200-83eb-a782-1be65c49e544) og [artiklen i Byggeri + Arkitektur](https://byggeri-arkitektur.dk/Nyt-vaerktoej-baseret-paa-AI-teknologi-viser-muligheder-for-genanvendelse).
## Rum og lokale modeller
- Apple beskriver RoomPlan som en Swift-API baseret på ARKit, kamera og LiDAR til rum, dimensioner og eksport af parametriske modeller i USD eller USDZ. [Apple RoomPlan](https://developer.apple.com/augmented-reality/roomplan/)
- Apple viser billedinput til den lokale systemmodel og brug af Vision-værktøjer i sit WWDC26-oplæg. Private Cloud Compute er en særskilt serverbaseret mulighed. [Apple, WWDC26](https://developer.apple.com/videos/play/wwdc2026/241/)
- Ultralytics viser YOLOE-26s-seg og prompts til brugerdefinerede klasser. [YOLOE](https://docs.ultralytics.com/models/yoloe/)
- Apples Dense Material Segmentation har 46 materialeklasser, omtrent 44.000 billeder, tre millioner annotationer og et vægtarkiv på 170 MB. Databetingelserne er CC BY-NC 4.0, og vægte og originale fotografier har særskilte vilkår. [Apple DMS](https://github.com/apple-aiml-research/ml-dms-dataset)
- EdgeTAM-forfatterne angiver 16 billeder pr. sekund på iPhone 15 Pro Max for deres model. Målingen omfatter ikke UNBUILTs øvrige arbejdsgang. [Meta EdgeTAM](https://github.com/facebookresearch/EdgeTAM)
- Modelkortet angiver billed-til-tekst, MLX-kvantisering til fire bit og Apache-2.0 for denne variant. [Qwen3.5-2B-4bit](https://huggingface.co/mlx-community/Qwen3.5-2B-4bit)
## Genbrug og feltløsninger
- House Scan beskriver en MIT-licenseret iPhone-app med LiDAR, uden konto og uden netværkskode. [House Scan](https://github.com/rhodydan/house-scan)
- ReUseX arbejder med semantiske 3D-punktskyer og eksport til CSV og MaterialEPAS. GPU-acceleration med CUDA/TensorRT er en mulighed blandt flere backends. Projektet dokumenterer ikke i sig selv lokal afvikling af hele kæden på iPhone. [ReUseX](https://github.com/pfmephisto/ReUseX)
- Upcycling Forum beskriver mobil registrering, fotos, QR, mængde, placering, tilstand, materialepas og API. Feltskema, adgang og en vellykket prøveimport fra UNBUILT er uafklarede. [Upcycling Forum](https://www.upcyclingforum.dk/platform)
- Skop beskriver billedgenkendelse samt offline indtastning med senere synkronisering. Hvor billedmodellen afvikles, fremgår ikke af beskrivelsen af offlinefunktionen. [Skop](https://www.skop.app/app-inventaire/)
- Reround viser en arbejdsgang fra foto og produktforslag til brugerkontrol og en fysisk QR-kode. [Reround](https://reround.fi/en/news/new-inventory-platform/)
- Reusemate beskriver upload af fotos og tegninger til materiale-, affalds- og CO₂-rapporter. [Reusemate](https://reusemate.com/en/)
- Concular beskriver kortlægning før nedtagning samt videre anvendelse og formidling af komponenter. [Concular](https://concular.de/)
- iOS-RoomPlan beskriver scanning til USDZ med RoomPlan, SwiftUI og lokal lagring via SwiftData. Projektet angiver MIT. [iOS-RoomPlan](https://github.com/Furtado-Lyle/iOS-RoomPlan)
- RTAB-Map udgiver et bibliotek og en selvstændig applikation til lokalisering og kortlægning. [RTAB-Map](https://github.com/introlab/rtabmap)
- Rasta beskriver plantegningsanalyse og identifikation af 23 materialer fra fotos med en separat analysebackend. [Rasta](https://github.com/memorylost731/rasta)
## ReUseX fra forsøg til videreudvikling
- Byggeri + Arkitektur beskrev 1. februar 2024 beregning af gulv-, væg- og loftsarealer. På det tidspunkt var materialeklassifikation en ambition. [Artiklen fra 2024](https://byggeri-arkitektur.dk/Nyt-vaerktoej-baseret-paa-AI-teknologi-viser-muligheder-for-genanvendelse)
- ConTech Lab beskriver et projekt fra oktober 2025 til juni 2026 med kravspecifikation, videreudvikling af ReUseX og en brugerflade til klassifikation og metadata som dimensioner, materiale og tilstand. Tale til registrering blev afprøvet. GitHub henviser ifølge projektbeskrivelsen til en tidligere version. [ConTech Lab](https://molio.dk/om-molio/en-del-af-molio/contech-lab/aktiviteter/pionerprojekter/ai-til-ressourcekortlaegning/ai-for-resource-mapping/)
