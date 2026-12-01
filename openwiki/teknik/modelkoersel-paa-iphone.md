---
type: workflow
title: Fra kamerabillede til materialepas på iPhone
description: Følg en dør fra lokal scan-session gennem billedanalyse til pas, og se hvordan modeller klargøres uden forbindelse i bygningen.
tags: [ios, roomplan, arkit, vision, inference, offline]
verified:
  - by: openwiki/0.7.3
    at: 2026-12-01T09:02:32.374Z
sources:
  - id: openwiki-source-53d02112684669d76984e806
    resource: repo://kilder/modelresearch.md
generated: { by: "codex", at: "2026-12-01T09:02:32.374Z" }
---

# Fra kamerabillede til materialepas på iPhone

En hvid fyldningsdør med glas og et messingfarvet greb kan give fire forskellige observationer. RoomPlan kan registrere dørens placering og åbningens mål. Et foto kan vise glasset og farven på grebet. En mærkeplade kan angive en produkttype. Registranten kan måle selve dørbladet. Hver oplysning skal bevare sin egen kilde gennem aflevering. Den foreslåede arbejdsgang kan afprøves på iPhone 16 Pro. [Teknisk rapport](../../kilder/modelresearch.md#fra-besigtigelse-til-et-materialepas-der-kan-efterprøves)

## Før besøget

Giv registranten mulighed for at forberede tre slags ressourcer. Apple administrerer systemmodellen og Visions særskilt downloadbare segmenteringsmodel. Appens egne Core ML-pakker kan downloades, kontrolleres og kompileres til en lokal `.mlmodelc`. En valgfri MLX-model kræver sit eget snapshot med vægte, processor og tokenizer. Når den samlede pakke kan indlæses, kan den erstatte den gamle. Gem version, filstørrelse, kontrolsum, klassekort og vilkår i et manifest. Så kan en observatør senere se præcis, hvad der gav et forslag. [Installationsforløb](../../kilder/modelresearch.md#fra-besigtigelse-til-et-materialepas-der-kan-efterprøves) · [Apple om Core ML på enheden](https://developer.apple.com/documentation/coreml/downloading-and-compiling-a-model-on-the-user-s-device)

Et modelbibliotek kan vise »klar«, når de valgte ressourcer findes på enheden. Ved manglende plads eller afbrudt download kan brugeren stadig tage fotos og registrere oplysninger manuelt. Kør en prøve i flytilstand efter genstart, også med en manglende valgfri pakke. Omtrent 1,75 GB for Qwens snapshot og 170 MB for DMS-vægtarkivet fortæller ikke, hvor meget hukommelse hele appen bruger under scanning. [Feltprøve og separate ressourcemål](../../kilder/modelresearch.md#sådan-afgøres-næste-modelvalg-på-iphone-16-pro)

## Under scanningen

1. **Placér døren.** Lad RoomPlan bruge samme AR-session gennem flere rum. Apples eksempel afslutter hvert rum uden at pause AR-sessionen og samler de færdige rum med `StructureBuilder`. Bevar rå observationer og rum for sig, hvis sammenlægningen fejler. Et USDZ-objekt kan være en forenklet boks eller et katalogsymbol. [RoomPlan og koordinatsystemet](../../kilder/modelresearch.md#roomplan-og-arkit-binder-billeder-til-mål)
2. **Gem et billede med placering.** Knyt tidspunkt, kameratransformation, intrinsics, billedorientering og tilhørende dybde til nøglefotoet. Kortlæg udsnit og maske tilbage til fotoet, og filtrér usikker dybde, inden 2D-punkter placeres i rummet. Et nyt foto af det samme greb skal kunne knyttes til det eksisterende objekt. Lad registranten afgøre et tvivlsomt match. [ARKit og dybde](https://developer.apple.com/documentation/arkit/ardepthdata) · [Forslaget til sammenknytning](../../kilder/modelresearch.md#roomplan-og-arkit-binder-billeder-til-mål)
3. **Isolér det synlige.** Lad brugeren trykke på glasset eller tegne en boks om grebet. Visions iterative segmentering af ét foto kan korrigeres med flere punkter. Ved iOS 27 skal modelressourcen være klargjort, og Vision-punktet skal udtrykkes i normaliserede billedkoordinater med nulpunkt nederst til venstre. Gem gerne det umarkerede foto sammen med masken. [Vision og markering](../../kilder/modelresearch.md#vision-aflæser-mærker-og-afgrænser-et-foto)
4. **Supplér en manuel observation.** En komponentmodel kan foreslå en radiator, og DMS46 kan foreslå metal på den valgte overflade. Udpegning og klassifikation løser forskellige opgaver. Brug kun videotracking under en aktiv registrering, hvis den sænker antal rettelser og dubletter. Et genfundet videospor skal stadig knyttes til bygningens permanente objekt-id. [Modeloversigt](modeller-og-licenser.md) · [EdgeTAM og video](../../kilder/modelresearch.md#edgetam-følger-et-udpeget-objekt-gennem-video)

## Efter scanningen

Aflæs mærkepladen på et skarpt nærfoto med Vision. Knyt den rå kode og eventuel tekst til udsnittet. Bed en lokal sprogmodel formulere en kort dansk observation ud fra foto og allerede afklarede felter. Kontroller Apples modeltilgængelighed og sprog, eller indlæs den valgte MLXVLM-pakke. Hold sproggenereringens gæt adskilt fra den ordrette aflæsning og det manuelle mål. Mangler beskrivelsen, skal passet kunne gemmes med de øvrige oplysninger. [Apples systemmodel](../../kilder/modelresearch.md#apple-foundation-models-skriver-forslag-til-passet) · [Qwen på MLX](../../kilder/modelresearch.md#qwen-giver-en-lokal-udskiftelig-billed--og-sprogmodel)

Aflevér et permanent objekt-id, rum, fotos, mål med metode og enhed, observeret overflade og status for hver oplysning. Et greb kan beskrives som »messingfarvet«, mens legering fortsat står som uafklaret. Lad en anden person genfinde døren fra den eksporterede ZIP og pege på evidensen for det mål, der skal bruges til genmontage. [Materialepas og eksport](../feltarbejde/materialepas-og-eksport.md) · [Afprøvning på målenheden](../udvikling/afproevning.md) · [Lokal arkitektur](lokal-arkitektur.md)
