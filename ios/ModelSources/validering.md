# Afprøvning af 84 genbrugstyper

På gemte originalfotos kører YOLOE-26s-seg og YOLOv8m-OIV7 på telefonen. I fotokameraet og i RoomPlan leverer YOLOE den hurtige genkendelse med masker. Ved stabilt sigte kan YOLOv8m-OIV7 supplere med stiplede bokse. Modellerne foreslår synlige dele. Vi tæller et fund, når den foreslåede type er korrekt, og dens boks overlapper referenceboksen med en intersection over union (IoU) på mindst 0,50. [Katalog med 84 typer](../UNBUILT/Models/BuildingParts.tsv) · [Modeller og eksport](../README.md#model-kilder-og-eksport)

## 356 uafhængige testfotos

På Open Images' testsæt fandt den kombinerede fotoanalyse **103 af 191** udvalgte genstande (54 %) mod **82 af 191** (43 %) med YOLOE alene. Dørgreb gik fra 0 til 4 af 8, vinduer fra 0 til 3 af 8 og lyskontakter fra 0 til 1 af 5. På 258 foto/type-par, hvor Open Images' annotatorer havde verificeret, at typen var fraværende, forekom der mindst ét forkert forslag på **31 par (12 %)** mod **23 par (9 %)** før. De 31 par gav i alt 34 fejlagtige bokse mod 26 på de 23 par før. Samlet viste modellerne 922 forslag mod 772. En del af de ekstra forslag er ubedømte, så materialet giver ingen samlet præcision for kataloget. [Frosne referencer](open-images-test.csv)

Udvalget blev fastlagt før sammenligningen og er fra en anden split end udviklingsprøven. De 26 typer omfatter 25 med mindst én positiv reference og bænk, der alene har negative referencer. Hver positiv boks dækker 2–80 % af billedet, og alle fem synlighedsflag skal være nul (`IsGroupOf`, `IsTruncated`, `IsOccluded`, `IsInside`, `IsDepiction`). Første kvalificerede boks pr. klasse og foto indgår. Op til otte fotos pr. klasse vælges efter stigende SHA-256 af UTF-8-strengen `UNBUILT-OI-2` efterfulgt af billed-ID. Negative foto/type-par har menneskeligt verificeret `Confidence=0`. Udvalget bruger op til ti pr. type og prioriterer fotos med en boks fra en af de 26 typer, efterfulgt af samme hashorden. Målingen dækker billedsamlingen og de udvalgte typer. Feltkvalitet på danske byggepladser kræver billeder fra de konkrete bygninger. [Open Images' bokse og billedlabels](https://storage.googleapis.com/openimages/web/download_v7.html) · [Annotationslicens CC BY 4.0](https://storage.googleapis.com/openimages/web/factsfigures_v7.html)

## 52 genstande på 47 udviklingsfotos

Forslaget med korrekt type og boks steg fra **24 til 34 af 52**. Den ældre otteklassers model fandt 6 af 52. De ti ekstra genstande var to badekar, to loftventilatorer, to lyskontakter, en bordplade, et dørgreb, et køleskab og en trappe. Alle 24 tidligere fund blev bevaret. Tre ovne og den ene opvaskemaskine blev stadig overset. Udvalget bruger samme synlighedskrav med op til tre fotos pr. klasse og hashpræfikset `UNBUILT-OI-1` i Open Images' valideringssplit. Det indeholder 18 typer og har været brugt til at vælge model og scoregrænse. [Referencebokse og resultater pr. genstand](open-images-validation.csv)

Samme faste YOLOE-model på 0,45 indgår i begge sammenligninger. På udviklingsprøven gav en supplerende YOLOE-26m med samme tekstindlejringsmetode 28 af 52 ved score 0,55. Valget faldt på den specialtrænede Open Images-model ved 0,40. Dens klassevise NMS bruger IoU 0,45. Bokse fra de to modeller flettes efter reglerne i iOS-vejledningen. Forsøget bruger de leverede Core ML-pakker på CPU og orienterede RGB-billeder med bilineær skalering og grå kanter.

Åbn `scripts/local-build shell` fra repo-roden. Her kan man hente de to billedudvalg og gentage sammenligningen med Python-miljøet i iOS-vejledningen.

```sh
photos="$(mktemp -d "${TMPDIR%/}/photos.XXXXXX")"
for split in validation test; do
  mkdir "$photos/$split"
  refs="ios/ModelSources/open-images-$split.csv"
  cut -d, -f2 "$refs" | tail -n +2 | sort -u |
    while read -r id; do
      curl -fsSL "https://open-images-dataset.s3.amazonaws.com/$split/$id.jpg" -o "$photos/$split/$id.jpg" || exit 1
    done
  python ios/ModelSources/evaluate_building_parts.py ios/UNBUILT/Models/BuildingParts.mlpackage "$photos/$split" --references "$refs"
  python ios/ModelSources/evaluate_building_parts.py ios/UNBUILT/Models/BuildingParts.mlpackage "$photos/$split" --references "$refs" --supplement ios/UNBUILT/Models/PhotoParts.mlpackage
done

baseline="$(mktemp -d "${TMPDIR%/}/baseline.XXXXXX")"
git archive 094db856 ios/UNBUILT/Models/BuildingParts.mlpackage | tar -x -C "$baseline"
python ios/ModelSources/evaluate_building_parts.py "$baseline/ios/UNBUILT/Models/BuildingParts.mlpackage" "$photos/validation" --baseline
```

## Fotos i iOS-testen

`BuildingPartCatalogueTests/testRealPhotosReachPreviewFieldBookSearchAndExport` bruger de samme seks testfotos i den hurtige genkendelse som videobuffere og som originaler i feltbogen. XCTest-bilaget *Lokale modelresultater på Wikimedia-fotos* angiver samtlige fund og scorer for hver indgang. Testen kontrollerer placering og masker på vandhane, ovn og flere separate urinaler samt de danske navne, del-ID’er, søgning og dokumentation i eksporten. Musiklokalets separate kameratest kontrollerer to radiatorer, dør, kameraskift og manuel udløsning. Genbesøgstesten bruger tre billedudsnit med kendte kamerastillinger og simuleret dybde til at kontrollere radiatorens identitet og mål på tværs af to gemte originaler.

De to Christiansborg-replays i `PhotoViewfinderTests` bruger en 640 × 960-version af fotoet nedenfor og begge medfølgende Core ML-modeller. På en iPhone 17-simulator med iOS 26.5 viste fotokameraet ét **Dørgreb** efter 0,75 s og igen efter 0,62 s ved retur fra et andet motiv. Med fast kamerastilling i RoomPlan-replayet var tiderne 0,48 s og 0,61 s. De første hurtige forslag kom efter henholdsvis 0,46 s og 0,15 s. Begge søgere havde nul originalfiler og billedjob før udløsning. **Tag foto** gav én original med ét dørgreb. Tiderne gælder denne CPU-kørsel med videobuffere og simuleret kamerastilling. [Kør replayet fra Xcode](../README.md#test)

Se det stiplede forslag **Dørgreb** og den hurtige models fejlforslag **Akustikpanel** i søgerens to XCTest-bilag. Begge viser et beskåret foto med appens etiketter. [Fotokamera før udløser](../../billeder/live-doergreb-foto.webp) · [RoomPlan-søger ved fast kamerastilling](../../billeder/live-doergreb-rumscan.webp). Foto af Dietmar Rabich / Wikimedia Commons, *Kopenhagen (DK), Christiansborg -- 2017 -- 1485*. De to bearbejdede billeder deles under samme licens som originalen. [Originalfoto](https://commons.wikimedia.org/w/index.php?oldid=1271783014) · [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/)

På iOS-simulatoren gav de gemte originaler disse resultater med begge modeller. Eksakt score og antal kan variere med billedskalering og enhed.

| Foto | Fund i gemt original | Sammenholdt med motivet |
| --- | --- | --- |
| Køkken | Vandhane 0,85, ovn 0,64, vask 0,57, skab 0,54 og bordplade 0,45 | Alle fem ses på fotoet. Skabsboksen omfatter flere overskabe. Ovnens front blev også markeret i søgeren. |
| Toiletter | Fem urinaler 0,68–0,84 samt røgalarm 0,55 | Alle fem urinaler har hver sin boks. Røgalarmen kunne ikke bekræftes på billedet og indgik kun i den gemte originals resultat i sammenligningen med den hurtige genkendelse. |
| Tag | Tagsten 0,55 og tre vinduer 0,48–0,62 | Modellen fandt gavlvinduet og tagvinduet. Et mørkt felt på taget fik også vinduesetiket. Solpanelerne blev overset. |
| Brandslukker | Ingen | Modellen overså slukkeren bag glas i det røde skab. |
| Dørgreb, Christiansborg | Dørgreb 0,88 og dør 0,57 | Ét messinggreb på et langskilt bliver til én registrering. Søgerens hurtige genkendelse foreslog fejlagtigt akustikpanel på trædøren. Den supplerende genkendelse viste ét dørgreb. |
| Træpalle | Bænk 0,68 og bræt 0,48 | Pallen består af brædder. Hele pallen blev fejlagtigt foreslået som bænk. |

I musiklokalets testfoto identificerede modellen fortsat døren og to adskilte radiatorer. Den foreslog også skrivebord ved klaveret. Et overblik over gemte forslag kan derfor indeholde flere forslag end de dele, en registrant vil bekræfte.

Testfotos findes i testmålet `UNBUILTTests/DetectorPhotos`. Hver prøve er vendt efter EXIF, nedskaleret til højst 960 pixel på længste led med Lanczos og gemt som RGB-JPEG med kvalitet 88 i Pillow 13.0.0. Følgende oplysninger identificerer originalerne og vilkårene for de nedskalerede fotos.

| Testfil | Original, ophavsmand og licens | SHA-256 for originalfilen |
| --- | --- | --- |
| christiansborg.jpg | Dietmar Rabich / Wikimedia Commons / *Kopenhagen (DK), Christiansborg -- 2017 -- 1485*. [Original](https://commons.wikimedia.org/w/index.php?oldid=1271783014) · [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) | `5e5d3bcae486efd152d7342eeb75f439cf8d0419664833f21429889c0d4dfc96` |
| kitchen.jpg | *Modern Kitchen*, Pbroks13, 2005. [Original](https://commons.wikimedia.org/w/index.php?oldid=1250632065) · [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/) | `c7d0e197424d853c1b13fb55a7d91b7086877d5a922e6510c6d01123203828c7` |
| washroom.jpg | *Mens restroom with urinals in Ukraine*, Kiwiev, 2017. [Original](https://commons.wikimedia.org/w/index.php?oldid=1176046057) · [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) | `aed75013f8e0bdd36d13c5ef0b5c9e63250f91bca403990ceedd67a133537b3e` |
| solar-roof.jpg | *Solar panels on a roof*, Pujanak, 2007. Ophavsmanden har frigivet billedet til public domain. [Original og vilkår](https://commons.wikimedia.org/w/index.php?oldid=1266027261) | `0f2a9b3dbc6f1deb1841cfd6d6a3a74e2fec663606db7ad9fcb3f619a798742e` |
| extinguisher.jpg | *Fire Extinguisher*, David (Kcdtsg), 2009. Ophavsmanden har frigivet billedet til public domain. [Original og vilkår](https://commons.wikimedia.org/w/index.php?oldid=1256069639) | `df4f5ca1fe97bf0153848af4b1cdd2f010112b908c83491294312be625f57dc1` |
| pallet.jpg | *EPAL-Europalette*, Oliver Eltinger, 2013. [Original](https://commons.wikimedia.org/w/index.php?oldid=1220834001) · [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) | `20bd42306d297e0cec79a455859e17b563b2f407bd2d04faa3dc764f707ee3fb` |
