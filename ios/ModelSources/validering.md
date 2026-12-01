# Afprøvning af 84 genbrugstyper

Feltbogen bruger YOLOE-26s-seg med faste tekstindlejringer til at foreslå synlige dele. Hver af de 84 rækker i kataloget har en klasse i de eksporterede vægte. Modellens score siger noget om sammenfaldet mellem billede og klasse. Et foto kan rumme brugbare dele, som modellen overser. Isolering bag beklædning, resterende levetid og installationsgodkendelser kræver anden dokumentation. [Hele kataloget](../UNBUILT/Models/BuildingParts.tsv) · [Eksport af modellen](../README.md#model-kilder-og-eksport)

## 52 genstande på 47 fotos

På 47 fotos fra Open Images' valideringssæt fandt den nye model **24 af 52** på forhånd udvalgte genstande med både korrekt klasse og placering. Den tidligere model fandt **6 af 52** på de samme fotos. Udvalget dækker 18 klasser med direkte sammenlignelige betegnelser. Tallene måler genfinding i denne stikprøve. Andre fund i billederne og de øvrige 66 klasser indgår ikke i opgørelsen. [Referencebokse og resultater pr. genstand](open-images-validation.csv)

| Fundet i stikprøven | Typer med det resultat |
| --- | --- |
| 3 af 3 | Vandhane, vaskemaskine, toilet og vask |
| 2 af 3 | Stol, gardin, mikrobølgeovn, spejl, køleskab og persienne |
| 0 af 3 | Badekar, loftventilator, bordplade, dørgreb, lyskontakt, ovn og trappe |
| 0 af 1 | Opvaskemaskine |

Open Images leverer referencebokse i normaliserede billedkoordinater. Udvalget brugte individuelle, fuldt synlige genstande på 2–80 % af billedarealet og højst én reference pr. klasse pr. foto. Rækker mærket `IsGroupOf`, `IsTruncated`, `IsOccluded`, `IsInside` eller `IsDepiction` blev frasorteret. Første kvalificerede række pr. klasse og foto blev beholdt. For hver klasse blev op til tre billeder valgt efter stigende SHA-256 af UTF-8-strengen `UNBUILT-OI-1` efterfulgt af billed-ID. Resultatfilen fastholder det præcise udvalg. Et fund kræver score ≥ 0,45 og overlap (intersection over union) ≥ 0,50 med referenceboksen for den samme klasse. Python-testen bruger Core ML på CPU med ét orienteret RGB-billede, bilineær skalering og samme grå kanter som i appen. [Open Images V7, valideringsdata](https://storage.googleapis.com/openimages/web/download_v7.html) · [Open Images, annotationslicens CC BY 4.0](https://storage.googleapis.com/openimages/web/factsfigures_v7.html)

Kør fra repo-roden med modelmiljøet beskrevet i iOS-vejledningen. Kommandoerne henter de 47 fotos til en midlertidig mappe. CSV-filen indeholder Google Open Images' billed-ID’er og referencebokse samt UNBUILTs klassesammenstilling og måleresultater.

```sh
photos="$(mktemp -d)"
cut -d, -f2 ios/ModelSources/open-images-validation.csv | tail -n +2 | sort -u |
  while read -r id; do
    curl -fsSL "https://open-images-dataset.s3.amazonaws.com/validation/$id.jpg" -o "$photos/$id.jpg" || exit 1
  done
python ios/ModelSources/evaluate_building_parts.py ios/UNBUILT/Models/BuildingParts.mlpackage "$photos"

baseline="$(mktemp -d)"
git archive 094db856 ios/UNBUILT/Models/BuildingParts.mlpackage | tar -x -C "$baseline"
python ios/ModelSources/evaluate_building_parts.py "$baseline/ios/UNBUILT/Models/BuildingParts.mlpackage" "$photos" --baseline
```

## Fotos i iOS-testen

`BuildingPartCatalogueTests/testRealPhotosReachPreviewFieldBookSearchAndExport` bruger de samme fem testfotos som videobuffere og som originaler i feltbogen. XCTest-bilaget *Lokale modelresultater på Wikimedia-fotos* angiver samtlige fund og scorer for hver indgang. Testen kontrollerer placering og masker på vandhane, ovn og flere separate urinaler samt de danske navne, del-ID’er, søgning og dokumentation i eksporten. Musiklokalets separate kameratest kontrollerer to radiatorer, dør, kameraskift og manuel udløsning. Genbesøgstesten bruger tre billedudsnit med kendte kamerastillinger og simuleret dybde til at kontrollere radiatorens identitet og mål på tværs af to gemte originaler.

På iOS 26.5-simulatoren gav de gemte originaler disse resultater ved scoregrænsen 0,45. Eksakt score og antal kan variere med billedskalering og enhed.

| Foto | Fund i gemt original | Sammenholdt med motivet |
| --- | --- | --- |
| Køkken | Vandhane 0,85, ovn 0,64, vask 0,57 | Alle tre ses på fotoet. Ovnens front blev også markeret i søgeren. |
| Toiletter | Fem urinaler 0,68–0,84 samt røgalarm 0,55 | Alle fem urinaler har hver sin boks. Røgalarmen kunne ikke bekræftes på billedet og kom kun med på den gemte original. |
| Tag | Tagsten 0,55 | Solpanelerne blev overset. Tagstensboksen dækker et større område med solpaneler. |
| Brandslukker | Ingen | Modellen overså slukkeren bag glas i det røde skab. |
| Træpalle | Bænk 0,68 og bræt 0,48 | Pallen består af brædder. Hele pallen blev fejlagtigt foreslået som bænk. |

I musiklokalets testfoto identificerede modellen fortsat døren og to adskilte radiatorer. Den foreslog også skrivebord ved klaveret. Et overblik over gemte forslag kan derfor indeholde flere forslag end de dele, en registrant vil bekræfte.

Testfotos findes i testmålet `UNBUILTTests/DetectorPhotos`. Hver prøve er vendt efter EXIF, nedskaleret til højst 960 pixel på længste led med Lanczos og gemt som RGB-JPEG med kvalitet 88 i Pillow 13.0.0. Følgende oplysninger identificerer originalerne og vilkårene for de nedskalerede fotos.

| Testfil | Original, ophavsmand og licens | SHA-256 for originalfilen |
| --- | --- | --- |
| kitchen.jpg | *Modern Kitchen*, Pbroks13, 2005. [Original](https://commons.wikimedia.org/w/index.php?oldid=1250632065) · [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) | `c7d0e197424d853c1b13fb55a7d91b7086877d5a922e6510c6d01123203828c7` |
| washroom.jpg | *Mens restroom with urinals in Ukraine*, Kiwiev, 2017. [Original](https://commons.wikimedia.org/w/index.php?oldid=1176046057) · [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) | `aed75013f8e0bdd36d13c5ef0b5c9e63250f91bca403990ceedd67a133537b3e` |
| solar-roof.jpg | *Solar panels on a roof*, Pujanak, 2007. Ophavsmanden har frigivet billedet til public domain. [Original og vilkår](https://commons.wikimedia.org/w/index.php?oldid=1266027261) | `0f2a9b3dbc6f1deb1841cfd6d6a3a74e2fec663606db7ad9fcb3f619a798742e` |
| extinguisher.jpg | *Fire Extinguisher*, David (Kcdtsg), 2009. Ophavsmanden har frigivet billedet til public domain. [Original og vilkår](https://commons.wikimedia.org/w/index.php?oldid=1256069639) | `df4f5ca1fe97bf0153848af4b1cdd2f010112b908c83491294312be625f57dc1` |
| pallet.jpg | *EPAL-Europalette*, Oliver Eltinger, 2013. [Original](https://commons.wikimedia.org/w/index.php?oldid=1220834001) · [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) | `20bd42306d297e0cec79a455859e17b563b2f407bd2d04faa3dc764f707ee3fb` |
