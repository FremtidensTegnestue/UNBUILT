import Foundation

/// Scoped and read together in Rust; the staging ZIP holds these files at the time of this snapshot.
struct ExportSnapshot: Decodable {
    struct Evidence: Decodable {
        let roomId: UUID
        let photos: [MotorPhoto]
        let files: [String]
        let jobs: [PhotoJob]
        let observations: [PhotoObservation]
    }
    let project: Project
    let revision: Int64
    let rooms: [Evidence]
}

struct ExportReports: Encodable {
    let html: String
    let csv: String
    let json: String
    let navigation: [ArchiveNavigation.File]
}

struct ExportFixture: Encodable {
    let name: String
    let source: String
}

enum ExportPackage {
    struct Photo: Codable, Hashable {
        let observationID: String
        let path: String
        let caption: String
        var photoID: UUID?
    }
    struct OCR: Codable {
        let jobID: Int64
        let sourceID: String
        let photoID: UUID
        let path: String
        let revision: String
        let lines: [RecognizedLine]
    }
    struct Record: Codable {
        let part: Part
        let resolvedWidth: ResolvedWidth?
        let mergedObservation: Part?
        let sources: [Part]
        let photos: [Photo]
        let ocr: [OCR]
        var surfaces: [SurfacePassport]?
        let differingFields: [String]
        let uncheckedFields: [String]
        let identityAssessment: String?
        let documentationStatus: PartDocumentationStatus

        var documentationLabel: String {
            documentationStatus == .readyToMark ? "Afventer markering" : documentationStatus.accessibilityLabel
        }
    }
    struct ExportRoom: Codable {
        let name: String
        let id: UUID
        let parts: [Record]
        let openQuestions: [String]
        let duplicateAnswer: DuplicateAnswer?
        let duplicateIDs: [String]
        let reviews: [PartPair]
        let decisions: [PartDecision]
        let excludedSources: [Part]
        let excludedPhotos: [Photo]
        let originals: [MotorPhoto]
        let spatialFiles: [String]

        var documentationProgress: String {
            let marked = parts.filter { $0.documentationStatus == .documented }.count
            return "\(marked) af \(parts.count) registrerede dele dokumenteret"
        }
    }
    struct Manifest: Codable {
        let schema: String
        let revision: Int64
        let title: String
        let project: String
        let projectID: UUID
        let registeredBy: String
        let rooms: [ExportRoom]
    }

    static func create(motor: LocalMotor, projectID: UUID, roomID: UUID?, registeredBy: String = "") throws -> URL {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            let staging = folder.appendingPathComponent("aflevering.partial")
            let snapshot = try motor.beginExport(projectID: projectID, roomID: roomID, staging: staging, registeredBy: registeredBy)
            var fixtures: [String: ExportFixture] = [:]
            let manifest = try manifest(from: snapshot, registeredBy: registeredBy, fixtures: &fixtures)
            let reports = try reports(manifest, snapshot: snapshot, roomID: roomID)
            let name = (roomID == nil ? snapshot.project.name : manifest.rooms.first?.name) ?? "Oversigt"
            let allowed = CharacterSet.alphanumerics.union(.init(charactersIn: "-_ "))
            let stem = String(name.components(separatedBy: allowed.inverted).joined(separator: "-").prefix(50))
                .trimmingCharacters(in: .whitespaces)
            let destination = folder.appendingPathComponent(stem.isEmpty ? "Oversigt" : stem).appendingPathExtension("zip")
            try motor.finishExport(staging: staging, destination: destination, reports: reports,
                                   fixtures: fixtures.values.sorted { $0.name < $1.name })
            return destination
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }

    static func reports(_ manifest: Manifest, snapshot: ExportSnapshot, roomID: UUID?) throws -> ExportReports {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let navigation = try ArchiveNavigation.files(manifest, snapshot: snapshot, roomID: roomID)
        return ExportReports(html: html(manifest), csv: csv(manifest, rooms: snapshot.project.rooms),
                             json: String(decoding: try encoder.encode(manifest), as: UTF8.self),
                             navigation: navigation)
    }

    static func manifest(from snapshot: ExportSnapshot, registeredBy: String,
                         fixtures: inout [String: ExportFixture]) throws -> Manifest {
        let rooms = try snapshot.project.rooms.map { room in
            guard let evidence = snapshot.rooms.first(where: { $0.roomId == room.id }) else {
                throw MotorError("Rummets dokumentation mangler.")
            }
            return try export(room, evidence: evidence, fixtures: &fixtures)
        }
        let author = registeredBy.trimmingCharacters(in: .whitespacesAndNewlines)
        return Manifest(schema: "unbuilt-delivery/2", revision: snapshot.revision,
                        title: "UNBUILT by Fremtidens Tegnestue", project: snapshot.project.name,
                        projectID: snapshot.project.id, registeredBy: author.isEmpty ? "Ikke angivet" : author, rooms: rooms)
    }

    private static func fixturePath(_ asset: String, fixtures: inout [String: ExportFixture]) throws -> String {
        guard !asset.isEmpty, asset.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }),
              let url = Bundle.main.url(forResource: asset, withExtension: "jpg") else {
            throw MotorError("Eksempelfotoet kunne ikke åbnes: " + asset)
        }
        let name = url.lastPathComponent
        fixtures[name] = ExportFixture(name: name, source: url.path)
        return "fotos/" + name
    }

    private static func export(_ room: Room, evidence: ExportSnapshot.Evidence,
                               fixtures: inout [String: ExportFixture]) throws -> ExportRoom {
        let documentation = room.documentation(in: PhotoJob.documentationPhotos(in: evidence.jobs))
        let originals = Dictionary(uniqueKeysWithValues: evidence.photos.map { ($0.assetPath, $0) })
        let originalsByID = Dictionary(uniqueKeysWithValues: evidence.photos.map { ($0.id, $0) })
        let closeups = Dictionary(grouping: evidence.photos, by: \.partID)
        var sourcePhotos: [String: [Photo]] = [:]
        for source in room.allSources {
            var photos: [Photo] = []
            if let path = source.photo {
                let native = originals[path]
                if path.hasPrefix("originals/") && native == nil {
                    throw MotorError("Originalfotoet tilhører ikke dette rum: " + path)
                }
                let entry = try native?.assetPath ?? fixturePath(path, fixtures: &fixtures)
                photos.append(Photo(observationID: source.id, path: entry, caption: source.shortLocation, photoID: native?.id))
            }
            for id in [source.detection?.photoID, source.photoConfirmation?.photoID].compactMap({ $0 }) where !photos.contains(where: { $0.photoID == id }) {
                guard let original = originalsByID[id] else { throw MotorError("Analysens originalfoto mangler: " + id.uuidString) }
                photos.append(Photo(observationID: source.id, path: original.assetPath, caption: source.shortLocation, photoID: id))
            }
            if source.platePhoto {
                photos.append(Photo(observationID: source.id, path: try fixturePath("plate", fixtures: &fixtures),
                                    caption: "Mærkeplade · " + source.id))
            }
            for photo in closeups[source.id] ?? [] where !photos.contains(where: { $0.photoID == photo.id }) {
                photos.append(Photo(observationID: source.id, path: photo.assetPath, caption: "Nærfoto · " + source.id, photoID: photo.id))
            }
            sourcePhotos[source.id] = photos
        }
        let surfaces = try evidence.observations.filter { $0.result.schema == SurfaceEvidence.schema }.map {
            try $0.result.decode(SurfaceEvidence.self)
        }
        for surface in surfaces where sourcePhotos[surface.sourceID]?.contains(where: { $0.photoID == surface.photoID }) == false {
            guard let photo = originalsByID[surface.photoID] else { throw MotorError("Overfladens originalfoto mangler.") }
            sourcePhotos[surface.sourceID, default: []].append(Photo(observationID: surface.sourceID, path: photo.assetPath,
                                                                     caption: "Overflade · " + surface.sourceID, photoID: photo.id))
        }
        let decisions = room.identity?.decisions ?? []
        let records = try room.parts.map { part in
            guard let status = documentation.statuses[part.id] else {
                throw MotorError("Dokumentationsstatus mangler for " + part.id)
            }
            let sources = room.sources(for: part.id)
            let photos = sources.flatMap { sourcePhotos[$0.id] ?? [] }
            let ocr: [OCR] = try evidence.observations.compactMap { observation in
                let photo = observation.job.photo
                guard observation.result.schema == PhotoAnalysis.textSchema, let id = photo.partID,
                      room.canonicalID(for: id) == part.id else { return nil }
                return OCR(jobID: observation.id, sourceID: id, photoID: photo.id, path: photo.assetPath,
                           revision: observation.job.revision, lines: try observation.result.decode([RecognizedLine].self))
            }
            let ids = Set(sources.map(\.id))
            let confirmations = decisions.filter { $0.answer == .same && ids.contains($0.pair.first) && ids.contains($0.pair.second) }
            let assessment: String?
            if sources.count < 2 { assessment = nil }
            else if confirmations.isEmpty { assessment = "Automatisk rumligt genfund" }
            else { assessment = "Samme del ifølge registranten: " + confirmations.map { $0.pair.display }.joined(separator: ", ") }
            let width = ResolvedWidth(sources: sources)
            // Older readers use part.width. Keep that summary consistent and preserve all raw values in sources.
            var summary = part
            summary.width = width.value
            summary.widthSource = width.method ?? Part.unspecifiedWidthMethod
            return Record(part: summary, resolvedWidth: width,
                          mergedObservation: sources.dropFirst().first, sources: sources, photos: photos, ocr: ocr,
                          surfaces: sources.map { SurfacePassport(source: $0, evidence: surfaces) },
                          differingFields: room.differingFields(for: part.id), uncheckedFields: unchecked(sources, width: width),
                          identityAssessment: assessment, documentationStatus: status)
        }
        let pair = room.pair.count == 2 ? PartPair(room.pair[0], room.pair[1]) : nil
        let excluded = room.allSources.filter { room.canonicalID(for: $0.id) == nil }
        return ExportRoom(name: room.name, id: room.id, parts: records, openQuestions: room.openQuestions,
                          duplicateAnswer: decisions.first { $0.pair == pair }?.answer ?? room.duplicateAnswer,
                          duplicateIDs: room.pair, reviews: room.identity?.reviews ?? [], decisions: decisions,
                          excludedSources: excluded, excludedPhotos: excluded.flatMap { sourcePhotos[$0.id] ?? [] },
                          originals: evidence.photos, spatialFiles: evidence.files.filter { $0.hasPrefix("spatial/") })
    }

    private static func unchecked(_ sources: [Part], width: ResolvedWidth) -> [String] {
        let plateAnswered = sources.contains { $0.plateAnswer != nil }
        var unresolved = sources.flatMap { p -> [String] in
            var fields: [String] = []
            if p.kind.isEmpty || p.kind == "Ukendt" || p.typeSource.localizedCaseInsensitiveContains("forslag") {
                fields.append("Type ikke bekræftet")
            }
            if width.status != .measured && width.status != .conflicting {
                switch p.widthState {
                case .unknown: fields.append("Bredde ikke målt")
                case .estimated: fields.append("Bredde kun estimeret")
                case .methodUnverified: fields.append("Breddens målemetode er uafklaret")
                case .invalid: fields.append("Ugyldig bredde")
                case .measured, .conflicting: break
                }
            }
            if p.surface?.value == nil { fields.append("Synlig overflade ikke fastlagt") }
            if p.condition.isEmpty || p.condition == "Ikke vurderet" { fields.append("Tilstand ikke vurderet") }
            if p.asksForPlate && !plateAnswered { fields.append("Mærkeplade ikke afklaret") }
            return fields.map { p.id + " · " + $0 }
        }
        if width.status == .conflicting { unresolved.append(ResolvedWidth.conflictLabel) }
        return unresolved
    }

    private static func answer(_ value: DuplicateAnswer) -> String {
        switch value {
        case .same: "Samme del"
        case .different: "To forskellige dele"
        case .unknown: "Ved ikke"
        }
    }

    private static func questionsByPart(in room: Room) -> [String: [String]] {
        var questions: [String: [String]] = [:]
        for source in room.plateQuestions {
            if let id = room.canonicalID(for: source.id) {
                questions[id, default: []].append("Kan mærkepladen aflæses? · " + source.id)
            }
        }
        for item in room.widthQuestions {
            questions[item.partID, default: []].append(item.question)
        }
        for review in room.identity?.reviews ?? [] {
            let ids = Set([review.first, review.second].compactMap { room.canonicalID(for: $0) })
            for id in ids {
                questions[id, default: []].append("Samme del? · " + review.display)
            }
        }
        return questions
    }

    private static let csvFormulaPrefixes = CharacterSet(charactersIn: "=+-@＝＋－＠\t\r\n")
    private static let csvIgnoredPrefix = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        .subtracting(csvFormulaPrefixes)

    private static func csvQuote(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func csvText(_ value: String) -> String {
        // Spreadsheet readers can ignore leading whitespace and control characters.
        if let first = value.unicodeScalars.first(where: { !csvIgnoredPrefix.contains($0) }),
           csvFormulaPrefixes.contains(first) {
            return csvQuote("Tekst · " + value)
        }
        return csvQuote(value)
    }

    private static func csv(_ manifest: Manifest, rooms: [Room]) -> String {
        let columns = ["Projekt", "Rum", "Del-ID", "Navn", "Væg", "Placering", "Type", "Typekilde", "Bredde (cm)",
                     "Målemetode", "Breddens kilde-ID", "Tilstand", "Note", "Mærkeplade", "Originalfotos", "Samlet med", "Dubletvurdering",
                     "Åbne spørgsmål", "Kilde-ID’er", "Forskelle", "Uafklarede felter", "Tekstforslag · OCR", "Registreret af", "Sammenhold af observationer",
                     "Synlig overflade", "Status for overflade", "Overfladens fotokilde og udsnit", "Beskrivelse af synlig overflade",
                     "Synlig farve og kilde", "LiDAR-estimat · bredde × højde (cm) og fotokilde", "Bekræftede billedforslag fra rumfoto",
                     "Dokumentationsstatus"]
        var rows = [columns.map(csvQuote).joined(separator: ",")]
        for (room, rawRoom) in zip(manifest.rooms, rooms) {
            let questions = questionsByPart(in: rawRoom)
            for record in room.parts {
                let p = record.part
                let ids = Set(record.sources.map(\.id))
                let decisions = room.decisions.filter { ids.contains($0.pair.first) || ids.contains($0.pair.second) }
                let sourceIDs = record.sources.map(\.id)
                let plateAnswers = record.sources.compactMap { source in
                    source.plateAnswer.map { source.id == p.id ? $0 : source.id + " · " + $0 }
                }
                let suggestions = record.ocr.map { $0.sourceID + " · " + $0.lines.map(\.text).joined(separator: " / ") }
                let differences = record.differingFields.map { field in
                    field + ": " + record.sources.map { $0.id + " = " + sourceValue(field, $0) }.joined(separator: " / ")
                }
                let surfaces = record.surfaces ?? []
                let estimates = record.sources.compactMap { source -> String? in
                    guard let ref = source.detection, let estimate = ref.detection.lidarFrontEstimate else { return nil }
                    return source.id + " · " + estimate.dimensions + " · " + ref.photoSource
                }
                let confirmations = record.sources.compactMap { source -> String? in
                    guard let ref = source.photoConfirmation else { return nil }
                    return source.id + " · " + ref.description + " · " + ref.photoID.uuidString
                }
                let identification = [manifest.project, room.name, p.id, p.name, p.wall, p.position, p.kind, p.typeSource]
                let width = csvQuote(p.width.map { String($0) } ?? "")
                let details: [String] = [
                    p.width == nil ? "" : p.widthSource, record.resolvedWidth?.sourceID ?? "", p.condition, p.note,
                    plateAnswers.joined(separator: " | "), Set(record.photos.map(\.path)).sorted().joined(separator: " | "),
                    sourceIDs.dropFirst().joined(separator: " | "), decisions.map { $0.pair.display + " · " + answer($0.answer) }.joined(separator: " | "),
                    questions[p.id, default: []].joined(separator: " | "), sourceIDs.joined(separator: " | "), differences.joined(separator: " | "),
                    record.uncheckedFields.joined(separator: " | "), suggestions.joined(separator: " | "), manifest.registeredBy,
                    record.identityAssessment ?? ""
                ]
                let photoDetails: [String] = [
                    surfaces.map { $0.sourceID + " · " + ($0.value ?? "Ukendt") }.joined(separator: " | "),
                    surfaces.map { $0.sourceID + " · " + $0.status }.joined(separator: " | "),
                    surfaces.filter { !$0.suggestions.isEmpty }.map { $0.sourceID + " · " + $0.sourceDescription }.joined(separator: " | "),
                    surfaces.map { $0.sourceID + " · " + $0.summary }.joined(separator: " | "),
                    record.sources.map { $0.id + " · " + ($0.visibleColor?.description ?? "Ukendt") }.joined(separator: " | "),
                    estimates.joined(separator: " | "), confirmations.joined(separator: " | ")
                ]
                var row = identification.map(csvText)
                row.append(width)
                row.append(contentsOf: details.map(csvText))
                row.append(contentsOf: photoDetails.map(csvText))
                row.append(csvText(record.documentationLabel))
                rows.append(row.joined(separator: ","))
            }
        }
        return "\u{feff}" + rows.joined(separator: "\r\n")
    }

    private static func sourceValue(_ field: String, _ p: Part) -> String {
        switch field {
        case "navn": p.name
        case "type": p.kind
        case "bredde": p.widthText
        case "væg": p.wall
        case "placering": p.position
        case "tilstand": p.condition
        case "farve": p.visibleColor?.value ?? "Ukendt"
        case "overflade": p.surface?.value ?? "Ukendt"
        case "note": p.note
        case "mærkeplade": p.plateAnswer ?? ""
        default: ""
        }
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    private static func href(_ path: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(.init(charactersIn: "-_./~"))
        return escape(path.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
    }
    private static func link(_ path: String, _ caption: String) -> String {
        "<a href=\"\(href(path))\">\(escape(caption))</a>"
    }
    private static func list(_ title: String, _ values: [String]) -> String {
        guard !values.isEmpty else { return "" }
        return "<h4>\(escape(title))</h4><ul>" + values.map { "<li>\(escape($0))</li>" }.joined() + "</ul>"
    }
    private static func sourceDetails(_ p: Part, width: String? = nil) -> String {
        let fields = [("Navn", p.name), ("Væg", p.wall), ("Placering", p.position), ("Type", p.kind + " · " + p.typeSource),
                      ("Bredde", width ?? p.widthText + (p.width == nil ? "" : " · " + p.widthSource)), ("Tilstand", p.condition),
                      ("Synlig farve", p.visibleColor?.description ?? "Ukendt"),
                      ("Note", p.note), ("Mærkeplade · angivet af registrant", p.plateAnswer ?? ""),
                      ("Bekræftet billedforslag", p.photoConfirmation?.description ?? "")]
        return "<dl>" + fields.filter { !$0.1.isEmpty }.map { "<dt>\(escape($0.0))</dt><dd>\(escape($0.1))</dd>" }.joined() + "</dl>"
    }
    private static func html(_ manifest: Manifest) -> String {
        var document = """
        <!doctype html><html lang="da"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(manifest.project)) · UNBUILT</title>
        <style>body{font:17px/1.5 system-ui;color:#20211e;background:#fafbf9;max-width:52rem;margin:auto;padding:2rem 1rem}
        article{border-top:1px solid #ccc;padding:1rem 0}figure{display:inline-block;margin:.5rem}img{max-width:100%;height:13rem;object-fit:contain}
        figcaption,small{color:#555950}a{color:#765d40}dd{margin:0 0 .4rem}dt{font-weight:bold}li{overflow-wrap:anywhere}</style>
        <h1>\(escape(manifest.project))</h1><p>UNBUILT by Fremtidens Tegnestue<br>Registreret af: \(escape(manifest.registeredBy))</p>
        <nav>\(link("dele.csv", "Dele (CSV)")) · \(link("dele.json", "Dele (JSON)")) · \(link("evidens.json", "Kildedata og analysejob (JSON)"))</nav>
        """
        for room in manifest.rooms {
            document += "<h2>\(escape(room.name))</h2><p>\(room.documentationProgress)</p>"
            document += list("Åbne spørgsmål", room.openQuestions)
            document += list("Dubletvurdering", room.decisions.map { $0.pair.display + " · " + answer($0.answer) })
            for record in room.parts {
                let p = record.part
                document += "<article><h3>\(escape(p.name)) · \(escape(p.id))</h3>"
                let width = record.resolvedWidth?.detail(includeSource: record.sources.count > 1)
                document += "<p><strong>\(escape(record.documentationLabel))</strong></p>" + sourceDetails(p, width: width)
                if let assessment = record.identityAssessment { document += "<p>" + escape(assessment) + "</p>" }
                document += list("Forskelle mellem kilder", record.differingFields.map { field in
                    field + ": " + record.sources.map { $0.id + " = " + sourceValue(field, $0) }.joined(separator: " / ")
                })
                document += list("Uafklarede felter", record.uncheckedFields)
                for source in record.sources where record.sources.count > 1 {
                    document += "<details><summary>Kilderegistrering · \(escape(source.id))</summary>\(sourceDetails(source))</details>"
                }
                for source in record.sources {
                    if let ref = source.detection, let estimate = ref.detection.lidarFrontEstimate,
                       let photo = record.photos.first(where: { $0.photoID == ref.photoID }) {
                        document += "<p><strong>LiDAR-estimat · bredde × højde</strong><br>" + escape(estimate.dimensions)
                            + " · " + escape(source.id) + " · " + link(photo.path, ref.photoSource) + "</p>"
                    }
                }
                for photo in record.photos {
                    let caption = escape(photo.caption)
                    let image = ["jpg", "jpeg", "png", "gif", "webp"].contains((photo.path as NSString).pathExtension.lowercased())
                        ? "<img loading=\"lazy\" src=\"\(href(photo.path))\" alt=\"\(caption)\">" : caption
                    document += "<figure><a href=\"\(href(photo.path))\">\(image)</a><figcaption>\(caption)</figcaption></figure>"
                }
                for surface in record.surfaces ?? [] {
                    document += "<h4>Synlig overflade · " + escape(surface.sourceID) + "</h4><p>" + escape(surface.summary) + "</p><small>" + escape(surface.status) + "</small>"
                    for observation in surface.suggestions {
                        let status = observation.id == surface.confirmedJobID ? "Bekræftet forslag" : "Billedforslag"
                        let crop = observation.crop
                        document += """
                        <figure><svg role="img" aria-label="Analyseret udsnit" width="160" height="160" viewBox="\(crop.x) \(crop.y) \(crop.side) \(crop.side)">
                        <image href="\(href(observation.path))" width="\(crop.imageWidth)" height="\(crop.imageHeight)" /></svg>
                        <figcaption>\(escape(status + " · " + observation.revision + " · " + observation.description))<br>
                        \(link(observation.path, observation.photoID.uuidString)) · \(escape(crop.description))</figcaption></figure>
                        """
                    }
                }
                for ocr in record.ocr {
                    document += list("Tekstforslag · OCR · " + ocr.sourceID, ocr.lines.map(\.text))
                }
                document += "</article>"
            }
            if !room.excludedSources.isEmpty {
                document += list("Afviste forslag", room.excludedSources.map { $0.id + " · " + $0.name })
                document += room.excludedPhotos.map { "<p>" + link($0.path, $0.caption) + "</p>" }.joined()
            }
            let files = room.originals.map(\.assetPath) + room.spatialFiles
            if !files.isEmpty {
                document += "<details><summary>Alle rumfiler (\(files.count))</summary><ul>"
                document += files.map { "<li>" + link($0, $0) + "</li>" }.joined()
                document += "</ul></details>"
            }
        }
        return document + "</html>"
    }
}
