---
type: workflow
title: Materialepas og eksport
description: Indhold, dokumentationsstatus og mulige eksportformater for et registreret objekt.
tags: [material-passport, export, provenance]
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

# Materialepas og eksport

Et materialepas skal følge den enkelte komponent fra besigtigelsen til den person, der skal tage stilling til genbrug. En dør kan dermed findes igen, og modtageren kan se, hvilke oplysninger der stadig kræver en vurdering.

## Hvad kan modtageren læse?

Konceptnotens fiktive dør **M-0027** står i rum 03 i stueetagen, måler 204 × 83 cm og har synlige brugsspor. »Malet træ« er et forslag. Grebet er beskrevet som messingfarvet, hvilket alene siger noget om dets udseende. Passet afventer bekræftelse, genbrugspotentialet står åbent, og miljøscreening er ikke udført. [Det originale eksempel](../../kilder/koncept-og-arkitektur.md#L325-L385)

| Oplysning | Hvad bør følge den i passet? |
| --- | --- |
| Objekt-ID, komponent, etage og rum | Placering og et oversigtsfoto, så komponenten kan genfindes. |
| Mål, areal og antal | Enheder og grundlag for værdien, eksempelvis LiDAR eller manuel kontrol. |
| Materiale og synlig tilstand | Nærfoto, observationsgrundlag og eventuelle rettelser. |
| Forslag og vurdering | Hvilken model der foreslog værdien, og om brugeren har verificeret den. |
| Genbrugspotentiale og miljøscreening | Særskilt status for hver vurdering. Et ubesvaret felt skal kunne forblive åbent. |

## Hvad skal kunne afleveres?

Konceptet foreslår en projekt-ZIP med PDF-rapport til gennemlæsning, XLSX/CSV til oversigter, JSON til strukturerede pas og USDZ til rumgeometri. Originalfotos og plantegninger skal følge med. Et konkret eksportforsøg kan kontrollere, om dørens ID, placering, fotoreferencer og verificeringsstatus kan genfindes uden adgang til telefonen. IFC/BIM, EPD-opslag og CO₂-beregninger hører til senere udviklingsmuligheder. [Eksportskitsen](../../kilder/koncept-og-arkitektur.md#L407-L439)

Upcycling Forum beskriver blandt andet fotos, placering, mængde, tilstand og API. Før projektet kan love kompatibilitet, kræver det en feltspecifikation, aftalt adgang og en prøveimport. Den danske ressourcescreeningsapp på selektiv-nedrivning.dk er i noten foreslået som et sammenligningsgrundlag for ZIP med regneark og fotos. [Upcycling Forum](https://www.upcyclingforum.dk/platform) · [Konceptnotens referencer](../../kilder/koncept-og-arkitektur.md#L387-L399)

[Registrering i bygningen](registrering.md) · [Afprøvning](../udvikling/afproevning.md) · [Start her](../quickstart.md)
