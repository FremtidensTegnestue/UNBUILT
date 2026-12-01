---
type: roadmap
title: Udviklingsfaser og afprøvning
description: Fem foreslåede udviklingsfaser og konkrete forsøg for feltkvalitet, offlinefunktion, modelvalg og eksport.
tags: [validation, roadmap, fieldwork]
verified:
  - by: openwiki/0.7.3
    at: 2026-12-01T09:02:32.374Z
sources:
  - id: openwiki-source-01c266091cf87667b8bdccd9
    resource: repo://kilder/koncept-og-arkitektur.md
  - id: openwiki-source-53d02112684669d76984e806
    resource: repo://kilder/modelresearch.md
generated: { by: "codex", at: "2026-12-01T09:02:32.374Z" }
---

# Udviklingsfaser og afprøvning

Den første beslutning er, om én person kan dokumentere ét rum og aflevere et brugbart katalog. Den prøve kan gennemføres med manuel klassifikation, når en grundscanner findes. Den giver et sammenligningsgrundlag for at vurdere, hvad automatisk genkendelse faktisk tilfører.

## Faser i konceptnoten

| Fase | Ønsket resultat | Spørgsmål før næste investering |
| --- | --- | --- |
| 1. Grundscanner | Rumscanning, fotos, manuel materialeregistrering og eksport. | Kan en anden person genfinde en dør ud fra det afleverede katalog? |
| 2. Intelligent scanner | Forslag til objekter og materialer, tracking og lokal billed-/sprogmodel. | Hvilke forslag sparer registreringstid, og hvilke skaber ekstra rettelser? |
| 3. Automatisk kortlægning | 3D-forankring, sammenlægning af observationer og mængder. | Tælles én dør én gang ved genscanning, og holdes to ens døre adskilt? |
| 4. Cirkulært byggeri | Udbyggede materialepas, eksterne platforme, BIM, EPD og dokumentation for genbrugspotentiale. | Hvilke felter og dokumenter accepterer en konkret modtager? |
| 5. Egen åben model | Frivilligt delte, udvalgte og fagligt verificerede feltdata til specialtræning. | Findes der tilstrækkelig dækning og brugbare rettigheder til billeder og labels? |

Faserne er forslag fra noten. Et simpelt pas kan bruges til prøver allerede i fase 1, mens faglig dokumentation og integration er del af det senere mål. Deling af billeder ligger uden for det lokale grundforløb og er tænkt som et frivilligt valg. [Udviklingsplan og dataidé](../../kilder/koncept-og-arkitektur.md#L538-L588)

## Et feltforsøg, der kan gentages

1. **Lav en reference før scanning.** Vælg et rum med eksempelvis to ens døre, en radiator og flere typer synlige overflader. Lad en fagperson tælle komponenterne, tage kontrolmål og markere ukendte materialer. Notér enhed, softwareversion, lys og modelversioner.
2. **Prøv grundforløbet uden forbindelse.** Hent valgte modelpakker før besøget. Afbryd forbindelsen, scan, registrér manuelt og med forslag, luk og genåbn projektet og eksportér. Notér hvert trin, der kræver netværk, og om rettelserne overlever genåbning.
3. **Vurdér hvert led for sig.** Sammenhold komponentfund og materialeforslag med referencen. Tæl oversete objekter, forkerte forslag og åbne felter. Besøg objekterne fra nye vinkler og tæl dubletter samt fejlagtige sammenlægninger. Sammenlign mål i samme enheder.
4. **Mål en sammenhængende tur.** Notér tid til brugbart katalog med og uden forslag, svartid ved objektvalg, maksimal hukommelse, batteriforbrug og eventuel opvarmning. Gentag over samme rute med samme modelpakker. Vurdér mod brugerens behov, før en grænse for accept fastlægges.
5. **Overdrag eksporten.** Giv en anden person rapporten, kataloget, fotos og rumdata. Bed vedkommende genfinde en komponent, udpege en ubekræftet værdi og kontrollere dens enhed. Afprøv en platformsimport særskilt, når modtagerens skema er tilgængeligt.

Forsøget er et forslag. På nuværende evidensgrundlag er præcision på danske bygninger, drift på den fysiske iPhone 16 Pro og sikker kobling af observationer i 3D åbne. [Notens vurdering](../../kilder/koncept-og-arkitektur.md#L612-L618)

## Sammenlign modeller på samme opgave

Fordel optagelser efter **bygning**, før du træner, vælger prompts eller justerer tærskler. Flere fotos af den samme dør hører til i samme gruppe. Lad fagpersonen markere »kan ikke ses«, når den fysiske dokumentation er utilstrækkelig. Aftal på forhånd, hvilken fejl modtageren kan acceptere for f.eks. et dørblads mål og hvor ofte et forslag må kræve en ekstra besigtigelse. [Forslag til feltgrundlag](../../kilder/modelresearch.md#sådan-afgøres-næste-modelvalg-på-iphone-16-pro)

| Sammenligning | Registrér både gevinst og fejl |
| --- | --- |
| YOLOE mod manuel optælling og senere RF-DETR | Præcision og genfinding pr. klasse, oversete små dele og antal forslag pr. korrekt fund. |
| DMS46 mod ekspertmærket synlig overflade | Maskeoverlap, forvekslede kategorier og andelen, hvor »uafklaret« er det fagligt rigtige svar. |
| Vision på stillfoto mod EdgeTAM gennem video | Sekunder og antal tryk til godkendt maske, identitetsskift ved skjul samt dobbelttællinger eller fejlagtige sammenlægninger på tværs af synsvinkler. |
| Apple og Qwen mod dansk skabelon | Eksakt match af koder, billedernes belæg for udsagnene, antal ubekræftede detaljer og tid til et godkendt pas. |
| Scanning alene mod scanning med modeller | Kold og varm start, median og 95-percentil for forsinkelsen, tabte kamerabilleder, maksimal hukommelse, batterifald og termisk tilstand på samme rute med samme iPhone 16 Pro. |

Kontrollér desuden første besøg uden model, afbrudt installation, fyldt lager og aflevering i flytilstand efter genstart. En tydelig forskel mellem den isolerede inferenstid og forsinkelsen fra kamerabillede til godkendt felt viser, hvor arbejdet kan forbedres. [Måleskema og eksportkontrol](../../kilder/modelresearch.md#sådan-afgøres-næste-modelvalg-på-iphone-16-pro) · [Modelkørsel på iPhone](../teknik/modelkoersel-paa-iphone.md)

[Registrering](../feltarbejde/registrering.md) · [Materialepas og eksport](../feltarbejde/materialepas-og-eksport.md) · [Start her](../quickstart.md)
