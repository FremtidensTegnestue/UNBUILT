---
type: product-direction
title: Produktretning for december 2026
description: Den foreslåede rumgennemgang på iPhone, fem teknologispor og feltprøven, der skal vise, om to fagpersoner når hurtigere frem til en korrekt aflevering.
tags: [product-direction, fieldwork, accessibility, on-device, evaluation]
sources:
  - id: openwiki-source-9461736e61f914d3571f1143
    resource: repo://ios/UNBUILT/ExportPackage.swift
  - id: openwiki-source-3fc05ced41bf9f7695ba9224
    resource: repo://ios/UNBUILT/Projekter.swift
  - id: openwiki-source-21c275f24cef3be88c8805ae
    resource: repo://kilder/produktretning-december-2026.md
generated: { by: "codex", at: "2026-12-01T13:51:51.963Z" }
verified:
  - by: openwiki/0.7.3
    at: 2026-12-01T13:51:51.963Z
---

# Produktretning for december 2026

**1. december 2026.** En registrant går forbi to ens radiatorer, vender sig ved døren og ser den første igen. En god aflevering indeholder præcis to radiatorer. En kollega kan finde begge, se bulen på den ene og læse, at mærkepladen på den anden var malet over. Hvor meget arbejde kan telefonen spare de to personer tilsammen? Det er endnu et åbent produktspørgsmål. [Beslutningsnotat med primærkilder og feltprotokol](../../kilder/produktretning-december-2026.md)

**UNBUILT by Fremtidens Tegnestue** står på Om-siden og i den oversigt, kollegaen får med eksporten. Oversigten viser registrantens navn, hvis det er udfyldt, og ellers »Ikke angivet«. [Om-siden](../../ios/UNBUILT/Projekter.swift#L130-L140) · [Eksportens kreditering](../../ios/UNBUILT/ExportPackage.swift#L299-L307)

## Hvad møder registranten?

1. **Start rum.** En gratis app med åben kildekode skal kunne gemme lokalt uden konto. Gå rundt med kameraet. Undervejs samler appen mulige dele med rum og oversigtsfoto. En overset del kan tilføjes med et tryk.
2. **Gennemgå ved døren.** Når en ny observation kan være den første radiator igen, vises de to fotos sammen. Svar **Samme**, **En anden** eller **Ved ikke**. Fortryd skal kunne gendanne begge observationer. Bekræft en fælles type én gang for flere dele, og bevar deres individuelle ID, placering og slid.
3. **Udfyld det, som betyder noget for afleveringen.** En manglende mærkeplade kan begrunde et nærfoto. En tvivlsom overflade kan stå som ukendt. Brugeren kan tale dansk, trykke på et fast svar eller rette en fejl. Modelvalg og downloads foregår uden for rumgennemgangen.
4. **Del og genfind.** En lokal ZIP indeholder læsbar rumoversigt, CSV/JSON og fotos med objekt-ID. Ved søgning efter »hvide døre over 80 cm« skal kun døre med kontrolleret bredde over grænsen få status som målmatch. Et lokalt fotomatch kan rangere resultaterne. Døre med ukendt bredde vises særskilt. [Før og efter i bygningen](../../kilder/produktretning-december-2026.md#fra-kamerarulle-til-brugbar-aflevering) · [Materialepas og eksport](../feltarbejde/materialepas-og-eksport.md)

## Hvilken teknik kan spare en handling?

Start med RoomPlan/ARKit til geometri, Vision til mærkeplader og en fast dansk skabelon. Den lokale systemmodel på iOS 27 kan foreslå en observation fra et stillfoto. Mål værdien af en ændring ad gangen på iPhone 16 Pro. [Apples rumscanning](https://developer.apple.com/documentation/roomplan) · [Apples billedinput](https://developer.apple.com/ios/whats-new/)

| Spor | Hvilken forskel bør registranten mærke? | Hvad skal afprøves? |
| --- | --- | --- |
| Apples iOS-eksport af SAM 3 | Find flere radiatorer og søg efter endnu en komponenttype på samme rumfoto. | Sammenlign genfinding og rettetid med en foruddefineret YOLOE-ordliste. Afklar Metas vilkår for vægtene. |
| EmbeddingGemma 2, tekst og billede | Få vist fotoet fra første møde med en del. | Sammenlign med genfinding ud fra placering. Mål fejlagtige sammenlægninger af ens dele. |
| Gemma 4 E2B eller Qwen3.5-2B | Få ét spørgsmål om det, der mangler på fotoet. | Konkurrér med Apples lokale systemmodel og en fast regel. Mål undgåede rettelser og ubegrundede udsagn. |
| Ai2 WildDet3D | Udpeg den rigtige del med en rumlig boks. | Sammenlign betjeningen med et vægfoto. Ai2s offentliggjorte klient bruger en server til inferens. |
| MAOAM | Peg på grebet og vælg, om observationen gælder overfladen eller hele døren. | Brug SIGGRAPH-arbejdet som laboratoriereference for betjeningen. Sa2VA-udgavens referencekørsel bruger en A100 med 80 GB. Adobes licens gælder ikke-kommerciel forskning. |

De tre første spor har dokumenterede veje til lokal brug på Apple-enheder. De to sidste bidrager især med forslag til interaktion. Ingen af resultaterne fastslår hastighed, dansk feltkvalitet eller samlet energiforbrug i UNBUILT. [Udgivernes modeller, mobile eksempler og licenser](../../kilder/produktretning-december-2026.md#fem-teknologispor-der-ændrer-arbejdet) · [Modeller og licenser](../teknik/modeller-og-licenser.md)

## Hvornår er den bedre?

Skop starter med foto, kategori og guidede felter. Loopfront lader en anden person verificere en registrering og kan aflevere et udvalg af lokaliteter med fotos. Sammenlign den foreslåede runde med en manuel fotoliste og, ved adgang, Skops normale forløb med samme afleveringsopgave. En fordel over håndarbejde alene efterlader markedssammenligningen åben. [Konkurrenternes forløb](../../kilder/produktretning-december-2026.md#hvad-andre-lader-registranten-gøre)

Lad en fagperson fastlægge facit i to sammenlignelige rum og en anden genfinde delene fra den færdige eksport. Tæl tid i bygningen, efterarbejde, spørgsmål og genbesøg. Kræv mindst samme antal korrekt afleverede dele, før en tidsgevinst tæller. Gentag med handsker og støj, VoiceOver og stor tekst samt i flytilstand efter genstart med en manglende modelpakke. Registrér også de forløb, som ikke kunne afsluttes. [Feltprotokol og beslutningsregel](../../kilder/produktretning-december-2026.md#prøven-der-skal-bestemme-rækkefølgen)
