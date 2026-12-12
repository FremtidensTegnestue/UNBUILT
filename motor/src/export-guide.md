# Feltregistrering · {project_name}

UNBUILT by Fremtidens Tegnestue

Registreret af {registrant}

**{scope} · {room_count} rum · {count_label} i registeret.**

Hver aktiv bygningsdel tæller én gang, også når flere fotos og kilde-ID’er beskriver den. Afviste forslag er udeladt af antallet. En mulig dublet kan stadig afvente en afgørelse.

## Brug materialekataloget

Pak hele ZIP-filen ud, behold mapperne samlet og åbn [oversigt.html](oversigt.html) i en browser. Kataloget virker offline. Søgning og valg kræver JavaScript.

1. Søg fx efter et del-ID eller en kode fra en mærkeplade. Søgningen medtager registrantens indtastede og bekræftede pladetekst. Rå tekstforslag og svaret *Kan ikke aflæses* er udeladt.
2. Kombinér søgningen med **Rum**, **Type**, **Farve** og **Status**. Skriv fx `80` i **Bredere end (cm)** for at finde kontrolmål over 80 cm. Skriver du også »over 85 cm« i søgefeltet, gælder den højeste grænse. **Usikker bredde** viser de øvrige match uden entydigt kontrolmål. **Tilbage til resultater** genbruger grænsen.
3. Markér **Vælg** på flere dele og tryk **Sammenlign**. **Nulstil filtre** beholder dit udvalg, også dele der var skjult. **Hent liste (JSON)** gemmer alle valgte dele i `UNBUILT-udvalg.json` uden fotos. Brug **Ryd valg** for at begynde forfra.
4. Klik på et udsnit for at åbne hele fotoet. Under **Detaljer og kilder** kan du sammenholde kontrolmål, aflæse kilde-ID’er og se flere fotos. Ved **Modstridende kontrolmål** står den samlede bredde tom i tabellen. Tjek målene ved delen, før du bruger den.

Se **Rum og kilder** for åbne spørgsmål, afviste forslag og **Alle rumfiler**, også fotos uden fund. Under **Rum med forbehold** kan der mangle fund. Tjek originalen ved et ulæseligt analyseresultat. Bed om en ny aflevering, hvis du skal bruge resultater fra en igangværende analyse.

## Find et rum

{rooms}

## Find en del eller dens fotos

- Vælg **Åbn rumoversigt** ovenfor og **Åbn delpas** ved delen. [Arkivkortet](manifest.json) indeholder alle rum. I [dele.csv](dele.csv) identificerer **Projekt-ID**, **Rum-ID** og **Del-ID** tilsammen en række.
- Kender du ID’et, så slå det op i [ID-registeret](del-id.json) og vælg det rigtige `roomID`. `canonical` er det aktuelle ID og `alias` et andet kilde-ID for samme del. Begge henviser til `canonicalID` og delpasset i `passport`. `excluded` er et afvist forslag uden aktivt pas.
- Følg `sources[].photos[].path` i passet til fotoet. `example` angiver et eksempelfoto. For originaler fører `originalRef` til rummets `fotos.json` med analysejob, modelrevisioner og eventuelle rumdata. `jobRef` og `resultRef` peger på jobbet og det eventuelle råresultat i [evidens.json](evidens.json).

## Hvad er bekræftet?

Brug `resolvedType`, `resolvedColor` og `resolvedWidth` i delpasset eller [dele.json](dele.json) for delens samlede oplysninger. Følg `sourceID` til kilden i `sources`. Registrantens type og farve har forrang for billedforslag. Kontrolmål går forud for skøn. `conflicting` betyder, at kilderne er uenige, og at der mangler en fælles værdi. Se `differingFields` og delpassets `unresolvedFields`.

| Felt | Sådan læses værdierne |
| --- | --- |
| Type, farve og mærkeplade | `machine_proposal` er et forslag, `human_confirmed` et bekræftet forslag og `human_reported` registrantens egen angivelse. `provenance_unverified` angiver usikker oprindelse. `unknown` betyder ukendt. Rå tekstforslag ligger i `ocr`. |
| Bredde i cm | `measured` er målt med målebånd eller laser. `estimated` er et skøn, `method_unverified` mangler sikker målemetode og `invalid` er en ugyldig værdi. `detection.lidarFrontEstimate` angiver estimeret bredde og højde på en radiatorfront. |
| Identitet | `identityAssessment` beskriver sammenlægningen. I `identityDecisions` betyder `same` samme del, `different` forskellige dele og `unknown` ved ikke. Et automatisk genfund kan mangle menneskelig bekræftelse. |
| `documentationStatus` | `missing_photo`, `missing_control_width` og `missing_closeup` angiver, hvad der mangler. `conflicting_control_width` kræver afklaring. `ready_to_mark` afventer registrantens markering. `documented` betyder markeret på tjeklisten. Enkelte felter kan stadig være uafklarede. |

**Synlig overflade.** I `visibleSurface` viser `value` og `status` registrantens svar. `confirmedJobID` og `confirmedTaxonomyID` udpeger det valgte forslag blandt `suggestions`, når det kan genfindes. Tidligere billedforslag beholder deres modelrevision. `coverage` er andelen af udsnittets pixel i klassen, fra 0 til 1. Selv ved 1 kan modellen tage fejl. Underlaget er ukendt.

**Fotoanalyse.** I `dele.json` tæller `photoAnalysis` job for hele udvalget og pr. rum. `pending` venter, `running` kører, `retryable` er mislykket og `done` er afsluttet. `photoAnalysis.unreadableResults` er en delmængde af `done` med `roomID`, `photoID` og `jobID`. Det berørte resultat kunne ikke læses ved aflevering.

## Eksempler på spørgsmål

- Hvor mange fysiske dele er registreret? Brug antallet øverst.
{example}
- Hvilke mål skal efterprøves? Se **Usikker bredde** og de enkelte kilder.

## Filer og stier

Markdown- og HTML-links følger den åbne fils mappe. Stier i navigationens JSON-filer starter ved ZIP-filens rod. Efter `#` i et referencefelt følger en JSON Pointer til det præcise felt i filen. Listeindeks starter ved 0.
