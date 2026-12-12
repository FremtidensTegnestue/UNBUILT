import Foundation

// The catalogue works as a standalone file. All recorded data stays in escaped HTML.
extension ExportPackage {
    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    private static func href(_ path: String) -> String {
        guard !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return "#" }
        let allowed = CharacterSet.alphanumerics.union(.init(charactersIn: "-_./~"))
        return escape(path.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
    }
    private static func link(_ path: String, _ caption: String) -> String {
        "<a href=\"\(href(path))\" target=\"_blank\" rel=\"noopener\">\(escape(caption))</a>"
    }
    private static func list(_ title: String, _ values: [String]) -> String {
        guard !values.isEmpty else { return "" }
        return "<h4>\(escape(title))</h4><ul>" + values.map { "<li>\(escape($0))</li>" }.joined() + "</ul>"
    }
    private static func sourceDetails(_ p: Part, ocr: [OCR]) -> String {
        let type = p.typeStatus == .unknown ? "Ukendt" : p.kind + " · " + p.typeSource
        let plate = p.hasConfirmedPlate(in: ocr) ? "Mærkeplade · bekræftet tekstforslag" : "Mærkeplade · angivet af registrant"
        let fields = [("Navn", p.name), ("Væg", p.wall), ("Placering", p.position), ("Type", type),
                      ("Bredde", p.widthText + (p.width == nil ? "" : " · " + p.widthSource)), ("Tilstand", p.condition),
                      ("Synlig farve", p.visibleColor?.description ?? "Ukendt"),
                      ("Note", p.note), (plate, p.plateAnswer ?? ""),
                      ("Bekræftet billedforslag", p.photoConfirmation?.description ?? "")]
        return "<dl>" + fields.filter { !$0.1.isEmpty }.map { "<dt>\(escape($0.0))</dt><dd>\(escape($0.1))</dd>" }.joined() + "</dl>"
    }

    private static func preview(_ photo: Photo?, previews: Previews, cropped: Bool = false) -> String {
        guard let photo else { return "<span class=\"photo empty\">Intet foto</span>" }
        let path = (cropped ? previews.crops[photo] : nil) ?? previews.full[photo.path] ?? photo.path
        let supported = ["jpg", "jpeg", "png", "gif", "webp"].contains((path as NSString).pathExtension.lowercased())
        let content = supported ? "<img loading=\"lazy\" src=\"\(href(path))\" alt=\"\(escape(photo.caption))\">" : "Åbn originalfoto"
        return "<a class=\"photo\" href=\"\(href(photo.path))\" target=\"_blank\" rel=\"noopener\">\(content)</a>"
    }

    private static func evidence(_ record: Record, questions: [String], previews: Previews) -> String {
        var document = "<div class=\"doubts\">"
        if let assessment = record.identityAssessment { document += "<p>" + escape(assessment) + "</p>" }
        document += list("Åbne spørgsmål", questions)
        document += list("Forskelle mellem kilder", record.differingFields.map { field in
            field + ": " + record.sources.map { $0.id + " = " + sourceValue(field, $0) }.joined(separator: " / ")
        })
        document += list("Uafklarede felter", record.uncheckedFields) + "</div>"
        for source in record.sources {
            let title = "Kilderegistrering · " + escape(source.id)
            let details = sourceDetails(source, ocr: record.ocr)
            if record.sources.count > 1 {
                document += "<details><summary>\(title)</summary>\(details)</details>"
            } else {
                document += "<h4>\(title)</h4>" + details
            }
            if let ref = source.detection, let estimate = ref.detection.lidarFrontEstimate,
               let photo = record.photos.first(where: { $0.photoID == ref.photoID }) {
                document += "<p><strong>LiDAR-estimat · bredde × højde</strong><br>" + escape(estimate.dimensions)
                    + " · " + escape(source.id) + " · " + link(photo.path, ref.photoSource) + "</p>"
            }
        }
        for photo in record.photos {
            document += "<figure>\(preview(photo, previews: previews))<figcaption>\(escape(photo.caption))</figcaption></figure>"
        }
        for surface in record.surfaces ?? [] {
            document += "<h4>Synlig overflade · " + escape(surface.sourceID) + "</h4><p>" + escape(surface.summary) + "</p><small>" + escape(surface.status) + "</small>"
            for observation in surface.suggestions {
                let crop = observation.crop
                document += """
                <figure><svg role="img" aria-label="Analyseret udsnit" width="160" height="160" viewBox="\(crop.x) \(crop.y) \(crop.side) \(crop.side)">
                <image href="\(href(previews.full[observation.path] ?? observation.path))" width="\(crop.imageWidth)" height="\(crop.imageHeight)" /></svg>
                <figcaption>\(escape(surface.description(of: observation) + " · " + observation.revision))<br>
                \(link(observation.path, observation.photoID.uuidString)) · \(escape(crop.description))</figcaption></figure>
                """
            }
        }
        for ocr in record.ocr {
            document += list("Tekstforslag · OCR · " + ocr.sourceID, ocr.lines.map(\.text))
        }
        return document
    }

    private static func card(_ record: Record, room: ExportRoom, roomLabel: String, questions: [String], previews: Previews) -> String {
        let part = record.part
        let cover = record.photos.first { previews.crops[$0] != nil } ?? record.photos.first
        let width = record.resolvedWidth ?? ResolvedWidth(sources: record.sources)
        let measured = width.status == .measured ? width.value.map { String($0) } ?? "" : ""
        let facets = PartFacets(sources: record.sources)
        let terms = PartSearchTerms(sources: record.sources, room: roomLabel, facets: facets)
        let location = [roomLabel, part.wall, part.position].filter { !$0.isEmpty }.joined(separator: " · ")
        let controls = record.sources.filter { $0.widthState == .measured }.map { $0.id + " · " + $0.widthText + " · " + $0.widthSource }
        return """
        <article data-room-id="\(room.id.uuidString)" data-room="\(escape(room.name))" data-id="\(escape(part.id))"
          data-kind="\(escape(facets.kind.value))" data-color="\(escape(facets.color.value))" data-status="\(record.documentationStatus.rawValue)"
          data-width="\(width.status.rawValue)" data-cm="\(measured)" data-search="\(escape(terms.text))"
          data-keywords="\(escape(terms.keywords.joined(separator: " ")))">
          <div class="frame">
            \(preview(cover, previews: previews, cropped: true))
            <label class="choose"><input type="checkbox" aria-label="Vælg \(escape(facets.name)) · \(escape(part.id)) · \(escape(roomLabel))">Vælg</label>
          </div>
          <div class="summary">
            <div class="meta"><code>\(escape(part.id))</code><strong>\(escape(record.documentationLabel))</strong></div>
            <h3>\(escape(facets.name))</h3>
            <p class="location">\(escape(location))</p>
            <dl class="facts">
              <dt>Type</dt><dd>\(escape(facets.kind.detail))</dd>
              <dt>Bredde</dt><dd>\(escape(width.detail(includeSource: record.sources.count > 1)))</dd>
              <dt>Tilstand</dt><dd>\(escape(part.condition.isEmpty ? "Ikke vurderet" : part.condition))</dd>
              <dt>Farve</dt><dd>\(escape(facets.color.detail))</dd>
            </dl>
            \(terms.nameplates.map { "<p>Mærkeplade · <span class=\"plate\">" + escape($0.detail) + "</span></p>" }.joined())
          </div>
          <details class="record">
            <summary>Detaljer og kilder</summary>
            \(controls.count > 1 ? "<div class=\"controls\">" + list("Kontrolmål", controls) + "</div>" : "")
            \(evidence(record, questions: questions, previews: previews))
          </details>
        </article>
        """
    }

    private static func roomFiles(_ room: ExportRoom, label: String) -> String {
        let folder = "rum/" + room.id.uuidString.lowercased() + "/"
        let summary = "<span>\(escape(label))</span> · \(room.documentationProgress)"
        var document: String
        if let analysis = room.photoAnalysis, let warning = analysis.warning {
            let count = analysis.pending + analysis.running + analysis.retryable + (analysis.unreadableResults?.count ?? 0)
            let status = count == 1 ? "1 analyse med forbehold" : "\(count) analyser med forbehold"
            document = "<details open><summary>\(summary) · <strong>\(status)</strong></summary><p>\(escape(warning))</p>"
        } else {
            document = "<details><summary>\(summary)</summary>"
        }
        for issue in room.photoAnalysis?.unreadableResults ?? [] {
            document += "<p>\(escape(issue.message))"
            if let original = room.originals.first(where: { $0.id == issue.photoID }) {
                document += " " + link(original.assetPath, "Åbn originalfoto")
            }
            document += "</p>"
        }
        document += list("Åbne spørgsmål", room.openQuestions)
        document += list("Dubletvurdering", room.decisions.map { $0.pair.display + " · " + answer($0.answer) })
        if !room.excludedSources.isEmpty {
            document += "<h4>Afviste forslag</h4>"
            for source in room.excludedSources {
                document += "<details><summary>\(escape(source.id + " · " + source.name))</summary>" + sourceDetails(source, ocr: [])
                for photo in room.excludedPhotos where photo.observationID == source.id {
                    document += "<p>" + link(photo.path, photo.caption) + "</p>"
                }
                document += "</details>"
            }
        }
        let files = room.originals.map(\.assetPath) + room.spatialFiles
        if !files.isEmpty {
            document += "<details><summary>Alle rumfiler (\(files.count))</summary><ul>"
            document += files.map { "<li>" + link($0, $0) + "</li>" }.joined()
            document += "</ul></details>"
        }
        document += "<p>" + link(folder + "README.md", "Rumoversigt") + " · " + link(folder + "fotos.json", "Fotoregister (JSON)") + "</p>"
        return document + "</details>"
    }

    static func html(_ manifest: Manifest, rooms: [Room], previews: Previews) -> String {
        let roomCounts = Dictionary(grouping: manifest.rooms, by: \.name)
        var cards = "", files = "", flaggedFiles = "", roomOptions = ""
        for (index, pair) in zip(manifest.rooms, rooms).enumerated() {
            let (room, rawRoom) = pair
            let label = roomCounts[room.name]?.count == 1 ? room.name : "\(room.name) · rum \(index + 1)"
            let questions = questionsByPart(in: rawRoom)
            for record in room.parts {
                cards += card(record, room: room, roomLabel: label, questions: questions[record.part.id] ?? [], previews: previews)
            }
            let sources = roomFiles(room, label: label)
            if room.photoAnalysis?.warning != nil { flaggedFiles += sources }
            else { files += sources }
            roomOptions += "<option value=\"\(room.id.uuidString)\">\(escape(label))</option>"
        }
        let total = manifest.rooms.reduce(0) { $0 + $1.parts.count }
        let count = total == 1 ? "1 del" : "\(total) dele"
        let open = manifest.rooms.reduce(0) { $0 + $1.openQuestions.count }
        let label = open == 1 ? "1 åbent spørgsmål" : "\(open) åbne spørgsmål"
        let pending = open == 0 ? "" : " · <a href=\"#sources\">\(label)</a>"
        let author = manifest.registeredBy == "Ikke angivet" ? "" :
            "<span class=\"author\">Registreret af \(escape(manifest.registeredBy))</span>"
        let analysis = manifest.photoAnalysis?.warning.map {
            "<p class=\"analysis\"><strong>Ved aflevering</strong> · \(escape($0)) <a href=\"#analysis-rooms\">Se rum med forbehold og originalfotos</a></p>"
        } ?? ""
        if !flaggedFiles.isEmpty {
            files = "<h3 id=\"analysis-rooms\">Rum med forbehold</h3>" + flaggedFiles
                + (files.isEmpty ? "" : "<h3>Øvrige rum</h3>" + files)
        }
        return """
        <!doctype html>
        <html lang="da"><head>
        <meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(manifest.project)) · Materialekatalog · UNBUILT</title>
        <style>\(catalogueStyle)</style></head>
        <body data-project-id="\(manifest.projectID.uuidString)" data-revision="\(manifest.revision)">
        <header>
          <div class="brand"><b>UNBUILT</b> Materialekatalog <a href="#sources">Rum og kilder ↘</a></div>
          <div class="project"><h1>\(escape(manifest.project))</h1>
          <span>\(count) · \(manifest.rooms.count) rum\(pending)</span>\(author)</div>
          \(analysis)
        </header>
        <main>
        <form id="filters" role="search" autocomplete="off" hidden
          data-reserved="\(escape(PartSearchTerms.reserved.sorted().joined(separator: " ")))"
          data-id-pattern="\(escape(PartSearchTerms.idPattern))"
          data-prepositions="\(escape(PartSearchTerms.prepositions.sorted().joined(separator: " ")))">
          <label>Søg i dele<input type="search" id="query" placeholder="Navn, ID eller mærkeplade"></label>
          <label>Rum<select id="room"><option value="">Alle rum</option>\(roomOptions)</select></label>
          <label>Type<select id="kind"><option value="">Alle typer</option></select></label>
          <label>Farve<select id="color"><option value="">Alle farver</option></select></label>
          <label>Status<select id="status"><option value="">Alle statusser</option><option value="open">Åbne</option>
            <option value="documented">Dokumenteret</option></select></label>
          <label>Bredere end (cm)<input id="minimum" inputmode="decimal" placeholder="Kun kontrolmål" aria-describedby="error"></label>
        </form>
        <div id="bar" hidden>
          <output id="count" aria-live="polite"></output>
          <button id="uncertain" aria-pressed="false"></button>
          <button id="reset">Nulstil filtre</button>
          <div id="selection" hidden>
            <span id="selected" role="status"></span>
            <button id="compare" aria-haspopup="dialog">Sammenlign</button>
            <button id="download">Hent liste (JSON)</button>
            <button id="clear">Ryd valg</button>
          </div>
        </div>
        <p id="error" role="alert" hidden>Angiv en bredde i cm, fx 80,5.</p>
        <p id="empty" hidden>Ingen dele matcher filtrene. Prøv at nulstille dem.</p>
        \(total == 0 ? "<p>Ingen dele registreret.</p>" : "")
        <section id="parts" aria-label="Registrerede dele">\(cards)</section>
        </main>
        <footer id="sources">
          <h2>Rum og kilder</h2>
          \(files)
          <nav aria-label="Filer">
            \(link("README.md", "Læsevejledning")) \(link("dele.csv", "Dele (CSV)")) \(link("dele.json", "Dele (JSON)"))
            \(link("del-id.json", "ID-register (JSON)")) \(link("evidens.json", "Kildedata og analysejob (JSON)"))
          </nav>
          <small>UNBUILT by Fremtidens Tegnestue</small>
        </footer>
        <dialog id="comparison" aria-labelledby="heading">
          <div class="top"><h2 id="heading">Dit udvalg</h2><button id="close" autofocus>Luk</button></div>
          <div class="scroll" tabindex="0" role="region" aria-label="Sammenlign dele"><table></table></div>
        </dialog>
        <script>\(catalogueScript)</script>
        </body></html>
        """
    }

    private static let catalogueStyle = """
    :root {
      --paper:#f8f6f0; --ink:#27261f; --mute:#635e53; --line:#d6d1c5; --accent:#82451e;
      font: 100%/1.45 system-ui,sans-serif; color:var(--ink); background:var(--paper);
      accent-color:var(--accent); scroll-padding-top:7rem
    }
    * { box-sizing:border-box }
    [hidden] { display:none !important }
    body { max-width:90rem; margin:auto; padding:0 clamp(1rem,4vw,4rem); overflow-wrap:anywhere }
    h1,h2,h3 { font:normal 2rem/1.1 Georgia,serif; margin:0; letter-spacing:-.025em }
    h1 { font-size:clamp(2rem,4vw,3rem) }
    h3 { font-size:clamp(1.45rem,2.1vw,1.9rem); margin:.6rem 0 .3rem; text-wrap:balance }
    h4 { margin:1.2em 0 .35em }
    p,ul { margin:.4em 0 }
    ul { padding-left:1.2rem }
    a,summary,button { color:var(--accent); cursor:pointer; text-underline-offset:.2em }
    a:hover,summary:hover,button:hover { color:var(--ink); text-decoration:underline }
    :focus-visible { outline:3px solid #285e75; outline-offset:3px }
    .brand,.project,.meta,.top,nav,#bar,#selection { display:flex; gap:1rem; align-items:center; flex-wrap:wrap }
    .brand { border-bottom:1px solid; padding:1rem 0; font-size:.88rem }
    .brand b { font-size:1.1rem; letter-spacing:.12em }
    .brand a { margin-left:auto }
    .project { padding:1.35rem 0; align-items:baseline }
    .project span,.location,dt,figcaption,small { color:var(--mute); font-size:.9rem }
    .project .author { margin-left:auto }
    .analysis { margin:0 0 1.25rem; padding-left:.75rem; border-left:3px solid var(--accent) }
    #filters { display:grid; grid-template-columns:1.65fr repeat(3,1fr) 1.15fr 1fr; gap:.75rem }
    label { min-width:0; font-size:.825rem; font-weight:600 }
    select,input,button { color:inherit; font:inherit; padding:.52rem .6rem; border:1px solid #bab4a6; border-radius:.25rem; background:#fffefa }
    #filters :is(input,select) { display:block; margin-top:.32rem; width:100%; min-width:0; font:normal .95rem system-ui; height:2.65rem }
    #minimum[aria-invalid=true],#error { color:#9b3118; border-color:currentColor }
    #bar { position:sticky; top:0; z-index:2; background:var(--paper); padding:.55rem 0; font-size:.88rem; gap:.5rem }
    #count { font-weight:600; margin-right:.25rem }
    #bar button { padding:.45rem .6rem }
    #reset,#clear,#uncertain { color:var(--accent); background:none; border:0; text-decoration:underline }
    #uncertain[aria-pressed=true],#compare { color:white; background:var(--accent); border-color:var(--accent) }
    #selection { margin-left:auto; gap:.5rem }
    #parts { display:grid; grid-template-columns:repeat(2,minmax(0,1fr)); gap:1.75rem 2rem; align-items:start }
    article { display:grid; grid-template-columns:36% minmax(0,1fr); column-gap:1.1rem; border-bottom:1px solid var(--line) }
    .frame { position:relative; min-height:14rem }
    .photo { display:grid; place-items:center; background:#e9e5db; font-size:.9rem }
    .frame .photo { position:absolute; inset:0 }
    .empty { color:var(--mute); background:linear-gradient(to top right,transparent 49.8%,#dcd6c8 50%,transparent 50.2%),#efebe2 }
    img { display:block; width:100%; height:100%; object-fit:contain; min-height:0; min-width:0 }
    .choose { display:none; position:absolute; top:.6rem; left:.6rem; background:var(--paper); padding:.42rem .65rem; border-radius:.2rem; cursor:pointer }
    .interactive .choose { display:flex; gap:.45rem; align-items:center }
    .choose input { margin:0; width:1rem; height:1rem; cursor:pointer }
    .choose:has(:checked) { color:white; background:var(--accent) }
    .frame:has(:checked) { outline:3px solid var(--accent) }
    .meta { justify-content:space-between; font-size:.83rem; gap:.4rem }
    code { font:600 .94rem ui-monospace,monospace }
    .meta strong { font-weight:550; color:var(--accent) }
    [data-status=documented] .meta strong { color:#2f644c }
    .location { margin:0 0 .9rem }
    dl { display:grid; grid-template-columns:minmax(4rem,24%) 1fr; gap:.35rem .65rem; font-size:.925rem }
    .facts { margin:0 }
    dd { margin:0; white-space:pre-wrap }
    .facts dd:nth-of-type(2) { font-weight:600 }
    .record { grid-column:1/-1; font-size:.925rem; padding:.2rem 0 }
    summary { font-weight:550; padding:.65rem 0 }
    .record>summary { display:flex; justify-content:space-between; align-items:center }
    .record>summary::-webkit-details-marker { display:none }
    .record>summary:after { content:"+"; font-size:1.25rem }
    .record[open]>summary:after { content:"−" }
    details[open] { padding-bottom:1rem }
    details details { border-top:1px solid var(--line); margin-top:.75rem }
    figure { display:inline-block; max-width:100%; margin:1rem .75rem 0 0; vertical-align:top; width:11rem }
    figure .photo { min-height:4rem }
    figure img { height:auto }
    figcaption { margin-top:.4rem }
    footer { margin:2.5rem 0; font-size:.92rem }
    footer h2 { font-size:1.6rem; margin-bottom:.75rem }
    footer>details { border-bottom:1px solid var(--line) }
    footer summary span { color:var(--ink) }
    nav { padding:1rem 0 }
    dialog { background:var(--paper); color:inherit; border:0; max-width:96vw; padding:0 1.25rem; font-size:.92rem }
    dialog::backdrop { background:#27261f99 }
    .top { justify-content:space-between; padding:1rem 0 }
    .scroll { overflow:auto; max-height:72vh; margin-bottom:1.25rem }
    table { text-align:left; border-spacing:0 }
    td,th { vertical-align:top; padding:.65rem; border-bottom:1px solid var(--line); min-width:16rem; max-width:20rem }
    th:first-child { position:sticky; left:0; min-width:6.25rem; background:var(--paper); color:var(--mute) }
    th .photo { height:10rem; margin-bottom:.7rem }
    td h4 { margin-top:.3rem }
    @media(max-width:66rem) {
      #filters { grid-template-columns:repeat(3,minmax(0,1fr)) }
      #parts { gap:1.25rem }
      article { grid-template-columns:minmax(0,1fr); row-gap:.8rem }
      .frame { min-height:0; height:15rem }
      .summary { min-height:14rem }
      .project { gap:.5rem }
      .project h1 { flex-basis:100% }
      #bar,#selection { gap:.25rem }
    }
    @media(max-width:43rem) {
      :root { scroll-padding-top:10rem }
      .brand,#bar,#selection { font-size:.8rem; gap:.3rem }
      .brand b { font-size:.95rem; letter-spacing:.06em }
      .project { padding:1rem 0; column-gap:1rem }
      .project .author,#selection { margin-left:0 }
      #filters { grid-template-columns:repeat(2,minmax(0,1fr)); gap:.55rem }
      #filters :is(input,select) { font-size:1rem }
      #bar button { padding:.5rem .3rem }
      #parts { grid-template-columns:minmax(0,1fr) }
      .summary { min-height:0 }
      dialog { padding:0 .6rem }
      td,th { min-width:13rem; padding:.45rem }
    }
    @media(max-height:32rem) { #bar { position:static } }
    """

    private static let catalogueScript = #"""
    (() => {
      const byId = id => document.getElementById(id);
      const lower = text => text.normalize().toLocaleLowerCase('da');
      const plates = node => [...node.querySelectorAll('.plate')].map(item => item.textContent);
      const cards = [...document.querySelectorAll('article')].map(node => ({
        node, data:node.dataset, check:node.querySelector('input'), text:lower(node.dataset.search),
        keywords:node.dataset.keywords.split(' ')
      }));
      if (!cards.length) return;
      const form = byId('filters'), minimum = byId('minimum'), uncertain = byId('uncertain');
      const reserved = new Set(form.dataset.reserved.split(' '));
      const prepositions = new Set(form.dataset.prepositions.split(' '));
      const idPattern = new RegExp(form.dataset.idPattern);
      const dialog = byId('comparison'), table = dialog.querySelector('table');
      uncertain.hidden = !cards.some(card => card.data.width !== 'measured');
      for (const key of ['kind','color']) {
        const choices = new Map();
        for (const {data} of cards) {
          if (!choices.has(lower(data[key]))) choices.set(lower(data[key]), data[key]);
        }
        [...choices.values()].sort((a,b) => a.localeCompare(b,'da')).forEach(value => byId(key).add(new Option(value,value)));
      }
      const statuses = new Map(cards.map(({node,data}) => [data.status, node.querySelector('.meta strong').textContent]));
      statuses.delete('documented');
      statuses.forEach((title,value) => byId('status').add(new Option(title,value)));

      // Selection belongs to the physical card, even when two rooms use the same local ID.
      const chosen = () => cards.filter(card => card.check.checked);
      function selection() {
        const items = chosen(), hidden = items.filter(card => card.node.hidden).length;
        byId('selection').hidden = !items.length;
        byId('selected').textContent = items.length + ' valgt' + (hidden ? ' · ' + hidden + ' skjult' : '');
        byId('compare').textContent = items.length === 1 ? 'Vis udvalg' : 'Sammenlign';
      }
      function filter() {
        const query = lower(byId('query').value);
        const threshold = query.match(/(?:^|\s)over\s*(\d+(?:[,.]\d+)?)(?:\s*cm)?(?=\s|$)/);
        const words = (threshold ? query.replace(threshold[0], ' ') : query).split(/\s+/).filter(Boolean);
        const status = byId('status').value, room = byId('room').value;
        const kind = byId('kind').value, color = byId('color').value;
        // Both limits apply. The uncertain view suspends them without losing either entry.
        const raw = minimum.value.trim();
        const limited = !minimum.disabled && (raw !== '' || threshold !== null);
        const limit = Math.max(Number(raw.replace(',','.')), Number((threshold?.[1] || '').replace(',','.')));
        const bad = limited && ((raw !== '' && !/^\d+(?:[,.]\d+)?$/.test(raw)) || !Number.isFinite(limit));
        byId('error').hidden = !bad;
        minimum.setAttribute('aria-invalid', String(bad));
        let shown = 0, unsure = 0;
        for (const {node,data,text,keywords} of cards) {
          const match = (!room || room === data.roomId) && (!kind || lower(kind) === lower(data.kind)) && (!color || lower(color) === lower(data.color))
            && (!status || (status === 'open' ? data.status !== 'documented' : status === data.status))
            && words.every((word, i) => idPattern.test(word) || (reserved.has(word) && !prepositions.has(words[i-1]))
              ? keywords.includes(word) : text.includes(word));
          const measured = data.width === 'measured';
          if (match && !measured) unsure++;
          const width = minimum.disabled ? !measured : !limited || (measured && Number(data.cm) > limit);
          node.hidden = bad || !match || !width;
          if (!node.hidden) shown++;
        }
        const count = shown + ' af ' + cards.length + (cards.length === 1 ? ' del' : ' dele');
        const range = limited && !bad ? ' · over ' + String(limit).replace('.',',') + ' cm' : '';
        byId('count').textContent = minimum.disabled ? 'Usikker bredde · ' + count : count + range;
        byId('empty').hidden = bad || shown !== 0;
        uncertain.setAttribute('aria-pressed', String(minimum.disabled));
        uncertain.textContent = minimum.disabled ? 'Tilbage til resultater' : 'Usikker bredde (' + unsure + ')';
        selection();
      }
      form.addEventListener('submit', event => event.preventDefault());
      form.addEventListener('input', filter);
      uncertain.onclick = () => { minimum.disabled = !minimum.disabled; filter(); };
      byId('reset').onclick = () => { form.reset(); minimum.disabled = false; filter(); };
      byId('parts').addEventListener('change', selection);
      byId('clear').onclick = () => {
        chosen().forEach(card => card.check.checked = false);
        selection();
        byId('query').focus();
      };

      function compare() {
        const items = chosen();
        table.replaceChildren();
        const row = (label, render, header = false) => {
          const tr = table.insertRow();
          const title = document.createElement('th');
          title.scope = 'row';
          title.textContent = label;
          tr.append(title);
          for (const card of items) {
            const cell = document.createElement(header ? 'th' : 'td');
            if (header) cell.scope = 'col';
            cell.append(render(card.node,card));
            tr.append(cell);
          }
        };
        row('Del', (node,card) => {
          const title = document.createElement('div');
          title.append(node.querySelector('.photo').cloneNode(true), card.data.id + ' · ' + node.querySelector('h3').textContent);
          return title;
        }, true);
        row('Placering', node => node.querySelector('.location').textContent);
        items[0].node.querySelectorAll('.facts dt').forEach((label,index) => {
          row(label.textContent, node => node.querySelectorAll('.facts dd')[index].textContent);
        });
        if (items.some(card => card.node.querySelector('.plate'))) {
          row('Mærkeplade', node => plates(node).join(' · ') || 'Ikke angivet');
        }
        if (items.some(card => card.node.querySelector('.controls'))) {
          row('Kontrolmål', node => node.querySelector('.controls ul')?.cloneNode(true) || 'Se bredde');
        }
        row('Status', node => node.querySelector('.meta strong').textContent);
        row('Tvivl', node => node.querySelector('.doubts').cloneNode(true));
        row('Valg', (node,card) => {
          const remove = document.createElement('button');
          remove.textContent = 'Fjern fra udvalg';
          remove.onclick = () => {
            card.check.checked = false;
            selection();
            if (chosen().length) { compare(); byId('close').focus(); }
            else dialog.close();
          };
          return remove;
        });
      }
      byId('compare').onclick = () => { compare(); dialog.showModal(); };
      byId('close').onclick = () => dialog.close();
      byId('download').onclick = () => {
        const parts = chosen().map(({node,data}) => {
          const [type,width,condition,color] = [...node.querySelectorAll('.facts dd')].map(field => field.textContent);
          return {roomID:data.roomId, room:data.room, id:data.id, name:node.querySelector('h3').textContent,
                  location:node.querySelector('.location').textContent, type, width, widthStatus:data.width,
                  condition, color, nameplates:plates(node), documentationStatus:data.status};
        });
        const list = {projectID:document.body.dataset.projectId, project:document.querySelector('h1').textContent,
                      revision:document.body.dataset.revision, parts};
        const link = document.createElement('a');
        link.download = 'UNBUILT-udvalg.json';
        link.href = URL.createObjectURL(new Blob([JSON.stringify(list,null,2)], {type:'application/json'}));
        document.body.append(link);
        link.click();
        link.remove();
        setTimeout(() => URL.revokeObjectURL(link.href), 10000);
      };
      filter();
      form.hidden = byId('bar').hidden = false;
      document.body.classList.add('interactive');
    })();
    """#
}
