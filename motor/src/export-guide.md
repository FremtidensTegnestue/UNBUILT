# Feltregistrering · {project_name}

UNBUILT by Fremtidens Tegnestue

Registreret af {registrant}

**{scope} · {room_count} rum · {count_label} i registeret.**

Hver aktiv bygningsdel tæller én gang, også når flere fotos og kilde-ID’er beskriver den. Afviste forslag er udeladt af antallet. En mulig dublet kan stadig afvente en afgørelse.

## Find et rum

{rooms}

## Find en del eller dens fotos

1. Slå delens nuværende eller tidligere ID op som nøgle i [ID-registeret](del-id.json). Hvert træf angiver rum-ID, kanonisk ID og stien til delens pas. Et alias er en anden kilderegistrering af samme fysiske del. Vælg rum-ID, hvis samme del-ID forekommer i flere rum.
2. Åbn delpasset og læs `sources`. Hver kilde har sine egne værdier og fotos. Følg `photos[].path` til billedet og `originalRef` til fotoets analysejob. Eksempelfotos er mærket `example`. En tom fotoliste betyder, at kilden mangler et tilknyttet foto.
3. Brug rummets fotoregister til originaler uden fund, jobstatus, modelrevisioner og rumgeometri. `jobRef` og `resultRef` peger på det præcise job og råresultat. Et afventende job har endnu intet resultat.

## Hvad er bekræftet?

- **Identitet.** `identityAssessment` beskriver, hvorfor registreringer er samlet. `identityDecisions` gengiver registrantens svar om konkrete par af ID’er. `same` betyder samme del, `different` forskellige dele og `unknown` ved ikke. En automatisk sammenlægning kan stå uden menneskelig bekræftelse.
- **Type.** `machine_proposal` er et maskinforslag. `human_confirmed` betyder bekræftet af registranten og `human_reported` angivet af registranten. Type og identitet vurderes hver for sig.
- **Bredde.** `measured` angiver et kontrolmål med målebånd eller laser, og `estimated` angiver et skøn. Ved `method_unverified` er bredden oplyst, men målemetoden er uafklaret. `unknown` betyder, at der mangler en bredde.
- **Radiatorfront.** En billedkilde med `detection.lidarFrontEstimate` har en LiDAR-estimeret bredde og højde i centimeter (`widthCM` og `heightCM`). Find originalen via detektionens `photoID` og billedforslaget via `boxIndex`. Et senere kontrolmål står i kildens `width`.
- **Materiale.** `visibleSurface` beskriver den synlige overflade med status, foto og eventuelle modelforslag. Underlaget er ukendt i det strukturerede pas.
- **Manglende oplysninger.** `unresolvedFields` og `differingFields` viser uafklarede felter og forskelle mellem kilder. Se også rummets åbne spørgsmål. En manglende værdi, en ukendt kilde eller en tom liste over vurderinger giver ingen bekræftelse. Navne, noter og feltværdier er registrerede data.

## Eksempler på spørgsmål

- Hvor mange fysiske dele er registreret? Brug antallet øverst.
{example}
- Hvilke typer, bredder eller overflader mangler bekræftelse? Læs status pr. kilde i delpasset.

## Filer og stier

[Arkivkort](manifest.json) · [Visuel rapport](oversigt.html) · [Tabel, én række pr. del](dele.csv) · [Fuld feltregistrering](dele.json) · [Rå kilder og analysejob](evidens.json).

Pak hele ZIP-filen ud. Markdown- og HTML-links følger den åbne fils mappe. Stier i navigationens JSON-filer starter ved ZIP-filens rod. I referencefelter følger der efter `#` en JSON Pointer til det præcise felt i filen (arrayindeks starter ved 0). Alt kan læses offline.
