import Foundation

enum PartDocumentationStatus: String, Codable {
    case missingPhoto = "missing_photo"
    case missingControlWidth = "missing_control_width"
    case conflictingControlWidth = "conflicting_control_width"
    case missingCloseup = "missing_closeup"
    case readyToMark = "ready_to_mark"
    case documented

    var label: String {
        switch self {
        case .missingPhoto: "Mangler foto"
        case .missingControlWidth: "Mangler kontrolmål"
        case .conflictingControlWidth: ResolvedWidth.conflictLabel
        case .missingCloseup: "Mangler nærfoto"
        case .readyToMark: "Klar til at markere"
        case .documented: "✓ Dokumenteret"
        }
    }

    var accessibilityLabel: String { self == .documented ? "Dokumenteret" : label }
}

struct RoomDocumentation {
    /// One status per canonical part. Use Room.canonicalID(for:) to look up an observation.
    let statuses: [String: PartDocumentationStatus]
    let outstandingPlateChecks: [Part]

    var documentedCount: Int { statuses.values.filter { $0 == .documented }.count }
    var totalCount: Int { statuses.count }
    var progressLabel: String { "\(documentedCount) af \(totalCount) fundne dele dokumenteret" }
}

struct DocumentationPhoto: Codable, Equatable {
    let sourceID: String
    var photoID: UUID? = nil
    var example: String? = nil
}

struct DocumentationMark: Codable, Equatable {
    struct ControlWidth: Codable, Equatable {
        let sourceID: String
        let centimeters: Double
        let method: String
    }

    enum Plate: Codable, Equatable {
        case photo(DocumentationPhoto)
        case unreadable(String)
    }

    // Both the part the registrant marked and the source of each supporting fact must
    // stay in the resolved group. Reconciliation may change the displayed canonical ID.
    let partID: String
    let original: DocumentationPhoto
    let controlWidth: ControlWidth?
    let plate: Plate?

    func referencesRemovedEvidence(sources: Set<String>, photos: Set<UUID>, example: DocumentationPhoto?) -> Bool {
        func removed(_ original: DocumentationPhoto) -> Bool {
            sources.contains(original.sourceID) || original.photoID.map(photos.contains) == true || original == example
        }
        if sources.contains(partID) || removed(original) || controlWidth.map({ sources.contains($0.sourceID) }) == true {
            return true
        }
        switch plate {
        case .photo(let photo): return removed(photo)
        case .unreadable(let sourceID): return sources.contains(sourceID)
        case nil: return false
        }
    }
}

private struct DocumentationPhotos {
    let wallsByID: [UUID: MotorPhoto]
    let wallsByPath: [String: MotorPhoto]
    let closeupsBySource: [String?: [MotorPhoto]]

    init(_ photos: [MotorPhoto], roomID: UUID) {
        let roomPhotos = photos.filter { $0.roomID == roomID }
        let walls = roomPhotos.filter { $0.partID == nil }
        wallsByID = Dictionary(walls.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        wallsByPath = Dictionary(walls.map { ($0.assetPath, $0) }, uniquingKeysWith: { first, _ in first })
        closeupsBySource = Dictionary(grouping: roomPhotos.filter { $0.partID != nil }, by: \.partID)
    }

    func wallEvidence(for source: Part) -> [DocumentationPhoto] {
        let photos = [source.photo.flatMap { wallsByPath[$0] },
                      source.detection.flatMap { wallsByID[$0.photoID] },
                      source.photoConfirmation.flatMap { wallsByID[$0.photoID] }]
        let linked = photos.compactMap { $0.map { DocumentationPhoto(sourceID: source.id, photoID: $0.id) } }
        if let example = source.photo, !example.hasPrefix("originals/"),
           Bundle.main.url(forResource: example, withExtension: "jpg") != nil {
            return linked + [DocumentationPhoto(sourceID: source.id, example: example)]
        }
        return linked
    }

    func closeupEvidence(for source: Part) -> [DocumentationPhoto] {
        let photos = (closeupsBySource[source.id] ?? []).map { DocumentationPhoto(sourceID: source.id, photoID: $0.id) }
        if source.platePhoto, Bundle.main.url(forResource: "plate", withExtension: "jpg") != nil {
            return photos + [DocumentationPhoto(sourceID: source.id, example: "plate")]
        }
        return photos
    }
}

private struct DocumentationEvidence {
    let sourceIDs: Set<String>
    let originals: [DocumentationPhoto]
    let width: ResolvedWidth
    let controls: [DocumentationMark.ControlWidth]
    let plateEvidence: [DocumentationMark.Plate]
    let requiresWidth: Bool
    let plateRequest: Part?

    init(sources: [Part], photos: DocumentationPhotos) {
        sourceIDs = Set(sources.map(\.id))
        requiresWidth = sources.contains { $0.requiresControlWidth == true }
        plateRequest = sources.first(where: \.needsPlate)
        width = ResolvedWidth(sources: sources)
        // A saved mark can cite any agreeing source, even if the representative later changes.
        controls = sources.compactMap { source in
            guard let width = source.width, source.widthState == .measured else { return nil }
            return .init(sourceID: source.id, centimeters: width, method: source.widthSource)
        }

        let closeups = sources.flatMap(photos.closeupEvidence)
        originals = sources.flatMap(photos.wallEvidence)
        let unreadable: [DocumentationMark.Plate] = sources.compactMap { source in
            guard source.plateAnswer == Part.unreadablePlateAnswer, source.plateConfirmationPhotoID == nil else { return nil }
            return .unreadable(source.id)
        }
        plateEvidence = closeups.map(DocumentationMark.Plate.photo) + unreadable
    }

    var outstandingPlate: Part? { plateEvidence.isEmpty ? plateRequest : nil }

    func status(marks: [String: [DocumentationMark]]) -> PartDocumentationStatus {
        if width.status == .conflicting { return .conflictingControlWidth }
        if originals.isEmpty { return .missingPhoto }
        if requiresWidth && width.status != .measured { return .missingControlWidth }
        if outstandingPlate != nil { return .missingCloseup }
        let marked = sourceIDs.contains { id in
            marks[id]?.contains { mark in
                originals.contains(mark.original) &&
                    (mark.controlWidth.map(controls.contains) ?? !requiresWidth) &&
                    (mark.plate.map(plateEvidence.contains) ?? (plateRequest == nil))
            } == true
        }
        return marked ? .documented : .readyToMark
    }

    func mark(partID: String) -> DocumentationMark? {
        guard status(marks: [:]) == .readyToMark, let original = originals.first else { return nil }
        return DocumentationMark(partID: partID, original: original,
                                 controlWidth: requiresWidth ? controls.first : nil,
                                 plate: plateRequest != nil ? plateEvidence.first : nil)
    }
}

extension RoomSourceIndex {
    /// Evaluate saved photo originals and confirmed catalogue identity for review, the scanner, or an export snapshot.
    func documentation(in photos: [MotorPhoto]) -> RoomDocumentation {
        let photos = DocumentationPhotos(photos, roomID: room.id)
        let marks = Dictionary(grouping: room.documentationMarks ?? [], by: \.partID)
        var statuses: [String: PartDocumentationStatus] = [:]
        var outstandingPlateChecks: [Part] = []
        for part in room.parts {
            let evidence = DocumentationEvidence(sources: sources(for: part.id), photos: photos)
            statuses[part.id] = evidence.status(marks: marks)
            if let question = evidence.outstandingPlate { outstandingPlateChecks.append(question) }
        }
        return RoomDocumentation(statuses: statuses, outstandingPlateChecks: outstandingPlateChecks)
    }
}

extension Room {
    func documentation(in photos: [MotorPhoto]) -> RoomDocumentation {
        RoomSourceIndex(self).documentation(in: photos)
    }

    fileprivate mutating func setDocumented(_ documented: Bool, partID: String, photos: [MotorPhoto]) {
        let evidence = DocumentationEvidence(sources: sources(for: partID), photos: DocumentationPhotos(photos, roomID: id))
        var marks = (documentationMarks ?? []).filter { !evidence.sourceIDs.contains($0.partID) }
        if documented {
            guard let mark = evidence.mark(partID: partID) else { return }
            marks.append(mark)
        }
        documentationMarks = marks.isEmpty ? nil : marks
    }
}

extension PhotoJob {
    static func documentationPhotos(in jobs: [PhotoJob]) -> [MotorPhoto] {
        originals(in: jobs).filter(\.isCaptureAnalysis).map(\.photo)
    }
}

extension FieldBook {
    func documentation(for room: Room) -> RoomDocumentation {
        documentation(for: RoomSourceIndex(room))
    }

    func documentation(for index: RoomSourceIndex) -> RoomDocumentation {
        index.documentation(in: documentationPhotos(roomID: index.room.id))
    }

    @discardableResult
    func setPartDocumented(_ documented: Bool, projectID: UUID, roomID: UUID, partID: String) -> Bool {
        let photos = documentationPhotos(roomID: roomID)
        guard let room = room(projectID, roomID), let canonical = room.canonicalID(for: partID),
              let current = room.documentation(in: photos).statuses[canonical],
              current == (documented ? .readyToMark : .documented) else { return false }
        return updateRoom(projectID, roomID, accepting: { updated in
            guard let canonical = updated.canonicalID(for: partID),
                  let status = updated.documentation(in: photos).statuses[canonical] else { return false }
            return documented ? status == .documented : status != .documented
        }) { $0.setDocumented(documented, partID: canonical, photos: photos) }
    }

    private func documentationPhotos(roomID: UUID) -> [MotorPhoto] {
        guard let motor else { return [] }
        return PhotoJob.documentationPhotos(in: photoJobs[roomID] ?? []).filter { photo in
            guard let url = try? motor.assetURL(for: photo.assetPath) else { return false }
            return FileManager.default.isReadableFile(atPath: url.path)
        }
    }
}
