import Foundation
import ImageIO
import UniformTypeIdentifiers

struct DeliveryAnalysis: Codable, Equatable {
    private(set) var pending = 0
    private(set) var running = 0
    private(set) var retryable = 0
    private(set) var done = 0
    // A subset of done. The original job remains completed in the motor and in evidens.json.
    let unreadableResults: [UnreadableResult]?

    init(_ jobs: [PhotoJob], unreadableResults: [UnreadableResult]) {
        self.unreadableResults = unreadableResults.isEmpty ? nil : unreadableResults
        for job in jobs {
            switch job.state {
            case .pending: pending += 1
            case .running: running += 1
            case .retryable: retryable += 1
            case .done: done += 1
            }
        }
    }

    var unreadableWarning: String? {
        guard let count = unreadableResults?.count, count > 0 else { return nil }
        return count == 1 ? "1 analyseresultat kan ikke læses." : "\(count) analyseresultater kan ikke læses."
    }

    var warning: String? {
        var notices: [String] = []
        if pending > 0 { notices.append(pending == 1 ? "1 fotoanalyse venter." : "\(pending) fotoanalyser venter.") }
        if running > 0 { notices.append(running == 1 ? "1 fotoanalyse er i gang." : "\(running) fotoanalyser er i gang.") }
        if retryable > 0 { notices.append(retryable == 1 ? "1 fotoanalyse mislykkedes." : "\(retryable) fotoanalyser mislykkedes.") }
        if let unreadableWarning { notices.append(unreadableWarning) }
        guard !notices.isEmpty else { return nil }
        return notices.joined(separator: " ") + " Der kan mangle fund i oversigten."
    }
}

/// Job transitions can change the evidence without changing the catalogue revision.
struct DeliveryVersion: Equatable {
    private struct Job: Equatable {
        let id: Int64
        let state: PhotoJob.State
        let attempt: Int64
    }
    private let revision: Int64
    private let jobs: [Job]
    let analysis: DeliveryAnalysis
    let hasPendingCaptures: Bool
    static let changed = "Registreringen eller fotoanalysen har ændret sig. Klargør ZIP igen."

    init(revision: Int64, jobs: [PhotoJob], unreadableResults: [UnreadableResult], hasPendingCaptures: Bool = false) {
        self.revision = revision
        self.jobs = jobs.map { Job(id: $0.id, state: $0.state, attempt: $0.attempt) }
        self.analysis = DeliveryAnalysis(jobs, unreadableResults: unreadableResults)
        self.hasPendingCaptures = hasPendingCaptures
    }
}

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

    var deliveryVersion: DeliveryVersion {
        DeliveryVersion(revision: revision, jobs: rooms.flatMap(\.jobs),
                        unreadableResults: rooms.flatMap { $0.observations.compactMap(\.unreadable) })
    }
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
        let resolvedType: ResolvedFacet?
        let resolvedColor: ResolvedFacet?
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
        let photoAnalysis: DeliveryAnalysis?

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
        let photoAnalysis: DeliveryAnalysis?
    }

    /// Only the visual report uses these paths. Every evidence record keeps its original.
    struct Previews {
        var full: [String: String] = [:]
        var crops: [Photo: String] = [:]
    }

    static func create(motor: LocalMotor, projectID: UUID, roomID: UUID?, registeredBy: String = "",
                       matching expected: DeliveryVersion? = nil) throws -> URL {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            let staging = folder.appendingPathComponent("aflevering.partial")
            let snapshot = try motor.beginExport(projectID: projectID, roomID: roomID, staging: staging, registeredBy: registeredBy)
            if let expected, expected != snapshot.deliveryVersion {
                throw MotorError(DeliveryVersion.changed)
            }
            var fixtures: [String: ExportFixture] = [:]
            let manifest = try manifest(from: snapshot, registeredBy: registeredBy, fixtures: &fixtures)
            let scratch = folder.appendingPathComponent("visninger", isDirectory: true)
            defer { try? fm.removeItem(at: scratch) }
            let images = previews(manifest, motor: motor, folder: scratch, fixtures: &fixtures)
            let reports = try reports(manifest, snapshot: snapshot, roomID: roomID, previews: images)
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

    static func previews(_ manifest: Manifest, motor: LocalMotor, folder: URL,
                         fixtures: inout [String: ExportFixture]) -> Previews {
        var result = Previews()
        var originals = Set<String>()
        var requests: [String: [(photo: Photo, box: CGRect)]] = [:]
        for room in manifest.rooms {
            for record in room.parts {
                for photo in record.photos where photo.photoID != nil { originals.insert(photo.path) }
                // A merged part can have several sources, each with a different wall or close-up.
                for source in record.sources {
                    guard let ref = source.detection, !ref.detection.box.isEmpty,
                          let photo = record.photos.first(where: { $0.observationID == source.id && $0.photoID == ref.photoID })
                    else { continue }
                    let box = ref.detection.box.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                    guard !box.isEmpty else { continue }
                    requests[photo.path, default: []].append((photo, box))
                    break
                }
            }
        }
        guard !originals.isEmpty,
              (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)) != nil else { return result }

        let previewSize = 768
        func save(_ image: CGImage, rect: CGRect) -> String? {
            guard !rect.isEmpty else { return nil }
            let scale = min(1, CGFloat(previewSize) / max(rect.width, rect.height))
            let width = max(1, Int((rect.width * scale).rounded()))
            let height = max(1, Int((rect.height * scale).rounded()))
            let name = "visning-\(UUID().uuidString).jpg"
            let url = folder.appendingPathComponent(name)
            guard let output = OriginalImage.render(image, rect: rect, width: width, height: height)?.makeImage(),
                  let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, output, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return nil }
            fixtures[name] = ExportFixture(name: name, source: url.path)
            return "fotos/" + name
        }

        // Decode one upright sample per photo. Release it and its crops before the next original.
        for path in originals {
            autoreleasepool {
                let crops = requests[path] ?? []
                let limit = crops.isEmpty ? previewSize : 2560
                guard let url = try? motor.assetURL(for: path),
                      (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                      let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
                      let image = try? OriginalImage.thumbnail(url, maxSize: min(max(w, h), limit)) else { return }
                let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                result.full[path] = save(image, rect: bounds)
                for (photo, box) in crops {
                    let rect = box.applying(CGAffineTransform(scaleX: bounds.width, y: bounds.height))
                    let padded = rect.insetBy(dx: -0.10 * rect.width, dy: -0.10 * rect.height)
                    result.crops[photo] = autoreleasepool { save(image, rect: padded.integral.intersection(bounds)) }
                }
            }
        }
        return result
    }

    static func reports(_ manifest: Manifest, snapshot: ExportSnapshot, roomID: UUID?,
                        previews: Previews = Previews()) throws -> ExportReports {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let navigation = try ArchiveNavigation.files(manifest, snapshot: snapshot, roomID: roomID)
        return ExportReports(html: html(manifest, rooms: snapshot.project.rooms, previews: previews),
                             csv: csv(manifest, rooms: snapshot.project.rooms),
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
                        projectID: snapshot.project.id, registeredBy: author.isEmpty ? "Ikke angivet" : author, rooms: rooms,
                        photoAnalysis: snapshot.deliveryVersion.analysis)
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
        let index = RoomSourceIndex(room)
        let documentation = index.documentation(in: PhotoJob.documentationPhotos(in: evidence.jobs))
        let originals = Dictionary(uniqueKeysWithValues: evidence.photos.map { ($0.assetPath, $0) })
        let originalsByID = Dictionary(uniqueKeysWithValues: evidence.photos.map { ($0.id, $0) })
        let closeups = Dictionary(grouping: evidence.photos, by: \.partID)
        var sourcePhotos: [String: [Photo]] = [:]
        for source in index.allSources {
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
        let surfaces = evidence.observations.compactMap { observation -> SurfaceEvidence? in
            guard case let .surface(surface) = observation.analysis else { return nil }
            return surface
        }
        for surface in surfaces where sourcePhotos[surface.sourceID]?.contains(where: { $0.photoID == surface.photoID }) == false {
            guard let photo = originalsByID[surface.photoID] else { throw MotorError("Overfladens originalfoto mangler.") }
            sourcePhotos[surface.sourceID, default: []].append(Photo(observationID: surface.sourceID, path: photo.assetPath,
                                                                     caption: "Overflade · " + surface.sourceID, photoID: photo.id))
        }
        let decisions = room.identity?.decisions ?? []
        let confirmed = Dictionary(grouping: decisions.filter { $0.answer == .same }) { index.canonicalID(for: $0.pair.first) }
        let surfacesBySource = Dictionary(grouping: surfaces, by: \.sourceID)
        var ocrByPart: [String: [OCR]] = [:]
        for observation in evidence.observations {
            let photo = observation.job.photo
            guard case let .lines(lines) = observation.analysis, let id = photo.partID,
                  let partID = index.canonicalID(for: id) else { continue }
            ocrByPart[partID, default: []].append(OCR(jobID: observation.id, sourceID: id, photoID: photo.id,
                                                     path: photo.assetPath, revision: observation.job.revision, lines: lines))
        }
        let records = try room.parts.map { part in
            guard let status = documentation.statuses[part.id] else {
                throw MotorError("Dokumentationsstatus mangler for " + part.id)
            }
            let sources = index.sources(for: part.id)
            let photos = sources.flatMap { sourcePhotos[$0.id] ?? [] }
            let ids = Set(sources.map(\.id))
            let confirmations = (confirmed[part.id] ?? []).filter { ids.contains($0.pair.first) && ids.contains($0.pair.second) }
            let assessment: String?
            if sources.count < 2 { assessment = nil }
            else if confirmations.isEmpty { assessment = "Automatisk rumligt genfund" }
            else { assessment = "Samme del ifølge registranten: " + confirmations.map { $0.pair.display }.joined(separator: ", ") }
            let width = ResolvedWidth(sources: sources)
            let facets = PartFacets(sources: sources)
            // Older readers use part directly. Keep all original registrations in sources.
            var summary = part
            summary.name = facets.name
            summary.kind = facets.kind.value
            summary.typeSource = facets.kind.origin ?? "Ikke angivet"
            // A colour from a linked source is neither this photo's suggestion nor its override.
            if facets.color.resolved.sourceID != part.id || facets.color.resolved.value == nil {
                summary.photoColor = nil
                summary.colorOverride = nil
            }
            summary.width = width.value
            summary.widthSource = width.method ?? Part.unspecifiedWidthMethod
            return Record(part: summary, resolvedType: facets.kind.resolved, resolvedColor: facets.color.resolved, resolvedWidth: width,
                          mergedObservation: sources.dropFirst().first, sources: sources, photos: photos, ocr: ocrByPart[part.id] ?? [],
                          surfaces: sources.map { SurfacePassport(source: $0, evidence: surfacesBySource[$0.id] ?? []) },
                          differingFields: Room.differingFields(in: sources), uncheckedFields: unchecked(sources, width: width),
                          identityAssessment: assessment, documentationStatus: status)
        }
        let pair = room.pair.count == 2 ? PartPair(room.pair[0], room.pair[1]) : nil
        let excluded = index.allSources.filter { index.canonicalID(for: $0.id) == nil }
        return ExportRoom(name: room.name, id: room.id, parts: records, openQuestions: index.openQuestions,
                          duplicateAnswer: decisions.first { $0.pair == pair }?.answer ?? room.duplicateAnswer,
                          duplicateIDs: room.pair, reviews: room.identity?.reviews ?? [], decisions: decisions,
                          excludedSources: excluded, excludedPhotos: excluded.flatMap { sourcePhotos[$0.id] ?? [] },
                          originals: evidence.photos, spatialFiles: evidence.files.filter { $0.hasPrefix("spatial/") },
                          photoAnalysis: DeliveryAnalysis(evidence.jobs, unreadableResults: evidence.observations.compactMap(\.unreadable)))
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

    static func answer(_ value: DuplicateAnswer) -> String {
        switch value {
        case .same: "Samme del"
        case .different: "To forskellige dele"
        case .unknown: "Ved ikke"
        }
    }

    static func questionsByPart(in room: Room) -> [String: [String]] {
        let index = RoomSourceIndex(room)
        var questions: [String: [String]] = [:]
        for source in index.plateQuestions {
            if let id = index.canonicalID(for: source.id) {
                questions[id, default: []].append("Kan mærkepladen aflæses? · " + source.id)
            }
        }
        for item in index.widthQuestions {
            questions[item.partID, default: []].append(item.question)
        }
        for review in room.identity?.reviews ?? [] {
            let ids = Set([review.first, review.second].compactMap { index.canonicalID(for: $0) })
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
                     "Dokumentationsstatus", "Projekt-ID", "Rum-ID", "Typens kilde-ID", "Farve", "Farvekilde", "Farvens kilde-ID"]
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
                row.append(csvQuote(manifest.projectID.uuidString))
                row.append(csvQuote(room.id.uuidString))
                let facets = PartFacets(sources: record.sources)
                row.append(contentsOf: [facets.kind.resolved.sourceID ?? "", facets.color.value,
                                        facets.color.origin ?? "Ikke angivet", facets.color.resolved.sourceID ?? ""].map(csvText))
                rows.append(row.joined(separator: ","))
            }
        }
        return "\u{feff}" + rows.joined(separator: "\r\n")
    }

    static func sourceValue(_ field: String, _ p: Part) -> String {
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
}
