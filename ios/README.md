# UNBUILT til iPhone

Åbn [UNBUILT.xcodeproj](UNBUILT.xcodeproj) i Xcode, vælg **UNBUILT** og en iPhone-simulator med iOS 17 eller nyere. Tryk **Run**. Projektet indeholder SwiftUI-kode, lokale JPEG-fotos og et XCUITest-target. Det indtjekkede Xcode-projekt er klar til at bygge. Hvis projektstrukturen ændres, kan projektet gendannes med `xcodegen generate` fra denne mappe.

## Prøv et feltbesøg

1. På startsiden **UNBUILT by Fremtidens Tegnestue** vælger du **Åbn projekter → Skovvang Skole → Genoptag rum → Gennemgå rum**. Åbn radiatoren ved døren for at rette oplysninger eller zoome ind på vægfotoet.
2. Brug **…** i rumgennemgangen til **Mulig dublet** eller **Ret fælles type**. Ændringer kan fortrydes i samme rum. **Tag nærfoto** åbner den simulerede mærkeplade.
3. Vælg **Del rumoversigt → Klargør ZIP → Del fil**. Den lokale ZIP indeholder en læsbar HTML-oversigt, CSV, JSON og tilknyttede JPEG-fotos. Den kan gemmes med iOS-delingsarket.
4. Vælg **Start rum** ved et projekt for at begynde i et tomt rum. Brug **Tilføj del**, eller vælg **Registrér eksempel** for at prøve den samme rundgang med to radiatorer. Tryk på rumnavnet i kameraet for at omdøbe rummet.
5. Under **Søg i dele** kan du prøve **radiator ved døren** eller **hvide døre over 80 cm**. Prøvedørene i Sløjd har bredder på 79, 80 og 81 cm samt én ukendt bredde.

Alle registreringer gemmes på enheden. Kamera, mærkeplade, forslag og offlineklargøring er simuleret med lokale eksempeldata. Skoleinteriøret på startsiden er et AI-genereret illustrationsfoto. Feltbogens dokumentationsbilleder er beskåret fra [skærmmockupperne](../mockups/skaerme). Tastaturet bruges til noter og kan anvende telefonens diktering. Den eneste eksterne destination er tegnestuens link under **Om**.

UI-testene kan køres med **Product → Test**. UI-testene bruger et separat lokalt datalager og gendanner egne eksempler ved teststart.
