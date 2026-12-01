---
type: architecture
title: Lokal arkitektur
description: Dataflow fra kamera og LiDAR til lokalt katalog og eksport med en foreslået arbejdsdeling mellem modellerne.
tags: [architecture, on-device, scanning]
sources:
  - id: openwiki-source-01c266091cf87667b8bdccd9
    resource: repo://kilder/koncept-og-arkitektur.md
  - id: openwiki-source-a02a69ed61dd0b0f734c388a
    resource: repo://kilder/primaerkilder.md
  - id: openwiki-source-019ca813150174d8340a09ef
    resource: repo://kilder/swift-og-rust.md
generated: { by: "codex", at: "2026-12-01T11:32:39.070Z" }
verified:
  - by: openwiki/0.7.3
    at: 2026-12-01T11:32:39.070Z
---

# Lokal arkitektur

Følg et nøglefoto fra rumoptagelsen gennem analysekøen til den færdige ZIP. Komponentdiagrammet viser arbejdsdelingen, og de tre sekvensdiagrammer viser kaldene i rækkefølge. [Fra rumscan til aflevering](arkitekturdiagram.md)

## Fra rum til registrering

Det foreslåede design begynder med to datakilder på telefonen. Kameraet viser komponentens udseende, mens LiDAR og kamerabevægelsen bidrager til rummets geometri. Apples RoomPlan bygger på ARKit og kan repræsentere rum og dimensioner og eksportere i USD eller USDZ. At knytte en materialevurdering fra et nærfoto til samme fysiske dør i den færdige rumregistrering er en opgave for UNBUILT. [RoomPlan](https://developer.apple.com/augmented-reality/roomplan/) · [Foreslået arkitektur](../../kilder/koncept-og-arkitektur.md#L9-L49)

| Tidspunkt | Foreslået lokalt trin | Resultat i det videre forløb |
| --- | --- | --- |
| Under rumscanning | Kør ARKit/LiDAR løbende og udpeg komponentkandidater. | Rumgeometri, position og forslag som »dør«. |
| Ved valg af et objekt | Aktivér sporing for det valgte objekt, og analysér udvalgte billeder af dets overflader. | Sammenhørende observationer og materialeforslag til brugerens kontrol. |
| Ved registrering | Saml foto, mål og observationer. Kald eventuelt en lokal billed-/sprogmodel for en kort beskrivelse. | Redigerbart objekt med placering, billedgrundlag og sporbarhed. |
| Efter besigtigelsen | Læs de gemte objekter og saml rapport, datafiler og 3D-model. | Et projekt, der kan overdrages på brugerens initiativ. |

Denne fordeling er et forslag til at begrænse samtidige modelkørsler, varme og hukommelsesforbrug. Der foreligger ingen måling af den samlede scanner. [Forslag til afvikling](../../kilder/koncept-og-arkitektur.md#L463-L482)

## Den foreslåede iOS-stak

Noten foreslår Swift og SwiftUI til appen, RealityKit til 3D-visning, Core ML til billedmodeller og MLX Swift eller Apples Foundation Models til beskrivelser. SwiftData er kandidat til lokal lagring og PDFKit til rapportering. Materialedata og eksport tænkes platformsuafhængigt. Den konkrete persistensmodel og koblingen mellem kamerabilleder, rumgeometri og objekt-ID skal etableres i en prototype. [Softwareforslaget](../../kilder/koncept-og-arkitektur.md#L484-L509)

## Arbejdsdeling mellem Swift og Rust

I prototypeforslaget gemmer Swift originalfotoet fra den fælles ARKit- og RoomPlan-session. Rust registrerer foto-ID, filreference og kamerastilling, holder styr på analysekøen og knytter fund i 3D til stabile del-ID’er. Swift kan hente et job til Vision og Core ML og aflevere observationen. En egnet ONNX-detektor kan køres fra Rust med samme resultatformat. Rust fører historik over rettelser og samler afleveringspakken, som registranten deler fra iOS.

Den første prøve i flytilstand følger R-014 ved døren og R-015 under vinduet gennem en afbrydelse, en fælles typerettelse, fortrydelse og eksport. En efterfølgende måling på iPhone 16 Pro skal afgøre, hvilken modelkørsel der passer til feltarbejdet. [Læs forslaget og prøveforløbet](../../kilder/swift-og-rust.md)

## Hvad betyder offline i praksis?

Grundforløbet skal kunne bruges uden konto eller netforbindelse. Modelpakker kan kræve en første download. Konceptnotens samlede cirka 2 GB er et budget for et eksempeludvalg. Pakkestørrelse på disk og modellernes samtidige hukommelsesforbrug er forskellige målinger. Apples dokumentation skelner mellem den lokale systemmodel og Private Cloud Compute. Vælges Apple-sporet, skal prototypen bruge og teste den lokale vej. [Modelbibliotek](../../kilder/koncept-og-arkitektur.md#L181-L235) · [Apple om billedinput](https://developer.apple.com/videos/play/wwdc2026/241/)

[Modeller og licenser](modeller-og-licenser.md) · [Registrering i bygningen](../feltarbejde/registrering.md) · [Start her](../quickstart.md)
