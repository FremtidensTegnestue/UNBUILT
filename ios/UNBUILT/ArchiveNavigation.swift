import CryptoKit
import Foundation

extension Part {
    func hasConfirmedPlate(in ocr: [ExportPackage.OCR]) -> Bool {
        ocr.contains { $0.sourceID == id && confirmsPlate(photoID: $0.photoID, lines: $0.lines) }
    }
}

/// A small reading layer over the frozen reports. Every JSON path starts at the archive root.
enum ArchiveNavigation {
    struct File: Encodable {
        let path: String
        let content: String
    }

    private struct Map: Encodable {
        let schema = "unbuilt-navigation/1"
        let pathBase = "archive-root"
        let guide = "README.md", idLookup = "del-id.json"
        let visualReport = "oversigt.html", table = "dele.csv", fullRecords = "dele.json", rawEvidence = "evidens.json"
        let projectID: UUID, projectName: String, revision: Int64, scope: String
        let physicalPartCount: Int, roomCount: Int
        let rooms: [RoomEntry]
    }

    private struct RoomEntry: Encodable {
        let roomID: UUID, name: String, physicalPartCount: Int, guide: String, photoIndex: String
    }

    private struct Lookup: Encodable {
        let roomID: UUID, status: String, canonicalID: String?, passport: String?
    }

    private struct Job: Encodable {
        let id: Int64, photoID: UUID, photoPath: String, task: String, modelRevision: String, state: PhotoJob.State
        let jobRef: String, resultRef: String?
    }

    private struct Original: Encodable {
        let photoID: UUID, path: String, rawPhotoRef: String, jobs: [Job]
        let geometryPath: String?, depthPath: String?
    }

    private struct RoomPhotos: Encodable {
        let roomID: UUID, originals: [Original], examplePhotoPaths: [String], spatialPaths: [String]
    }

    private struct Photo: Encodable {
        let path: String, kind: String, photoID: UUID?, originalRef: String?
    }

    private struct Field<Value: Encodable>: Encodable {
        let value: Value?, status: String
        var method: String?
        var unit: String?
        var photoID: UUID?
    }

    private struct DetectionEvidence: Encodable {
        let photoID: UUID, jobID: Int64?, boxIndex: Int, modelLabel: String, confidence: Double
        let box: [String: CGFloat], analysis: Job?, modelRevision: String?
        let lidarFrontEstimate: RadiatorFrontEstimate?
    }

    private struct Source: Encodable {
        let id: String, name: String
        let wall: String?, position: String?
        let type: Field<String>, width: Field<Double>, condition: Field<String>, nameplate: Field<String>
        let visibleColor: Field<String>
        let visibleSurface: SurfacePassport?, substrateStatus = "unknown"
        let note: String?, detection: DetectionEvidence?, photos: [Photo], ocr: [ExportPackage.OCR]
        let photoConfirmation: ConfirmedPhotoPart?
        let geometryPath: String?, sourceAnalyses: [Job]
    }

    private struct Passport: Encodable {
        let schema = "unbuilt-part-passport/1"
        let roomID: UUID, roomName: String, canonicalID: String, name: String
        let aliases: [String], sources: [Source]
        let resolvedType: ResolvedFacet?, resolvedColor: ResolvedFacet?
        let resolvedWidth: ResolvedWidth?
        let documentationStatus: PartDocumentationStatus
        let identityAssessment: String?, humanIdentityStatus: String
        let identityDecisions: [PartDecision], openIdentityQuestions: [PartPair]
        let differingFields: [String], unresolvedFields: [String], fullRecordRef: String
    }

    /// Keep familiar generated IDs readable. Other IDs are opaque data, never path components.
    private static func filename(_ id: String) -> String {
        if id.utf8.count <= 80, id.range(of: #"^[A-Z]+-[0-9]+$"#, options: .regularExpression) != nil,
           !id.contains(where: \.isNewline) { return id + ".json" }
        let hash = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return "id-" + hash + ".json"
    }

    private static func literal(_ text: String) -> String {
        let singleLine = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let longestRun = singleLine.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0
        let fence = String(repeating: "`", count: longestRun + 1)
        return fence + " " + singleLine + " " + fence
    }

    private static func json<T: Encodable>(_ value: T, at path: String) throws -> File {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return File(path: path, content: String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    private static func source(_ part: Part, photos: [Photo], ocr: [ExportPackage.OCR], surface: SurfacePassport?,
                               jobs: [Int64: Job], analyses: [Job], geometry: [UUID: String]) -> Source {
        let detection = part.detection.map { ref in
            let item = ref.detection, box = item.box
            return DetectionEvidence(photoID: ref.photoID, jobID: ref.jobID, boxIndex: item.index,
                                     modelLabel: item.label, confidence: item.confidence,
                                     box: ["x": box.minX, "y": box.minY, "width": box.width, "height": box.height],
                                     analysis: ref.jobID.flatMap { jobs[$0] }, modelRevision: item.modelRevision, lidarFrontEstimate: item.lidarFrontEstimate)
        }
        let condition = part.condition == "Ikke vurderet" || part.condition.isEmpty ? nil : part.condition
        let type = part.typeStatus
        let confirmed = part.hasConfirmedPlate(in: ocr)
        return Source(id: part.id, name: part.name, wall: part.wall.isEmpty ? nil : part.wall,
                      position: part.position.isEmpty ? nil : part.position,
                      type: Field(value: type == .unknown ? nil : part.kind, status: type.rawValue, method: part.typeSource),
                      width: Field(value: part.width, status: part.widthStatus,
                                   method: part.width == nil ? nil : part.widthSource, unit: "cm",
                                   photoID: part.widthSource == Part.lidarWidthMethod ? part.detection?.photoID : nil),
                      condition: Field(value: condition, status: condition == nil ? "unknown" : "recorded"),
                      nameplate: Field(value: part.plateAnswer,
                                       status: part.plateAnswer == nil ? "unknown" : confirmed ? "human_confirmed" : "human_reported",
                                       photoID: confirmed ? part.plateConfirmationPhotoID : nil),
                      visibleColor: Field(value: part.visibleColor?.value, status: part.visibleColor?.origin.rawValue ?? "unknown",
                                          method: part.visibleColor?.origin.label),
                      visibleSurface: surface, note: part.note.isEmpty ? nil : part.note,
                      detection: detection, photos: photos, ocr: ocr,
                      photoConfirmation: part.photoConfirmation,
                      geometryPath: part.geometry.flatMap { geometry[$0.epochID] }, sourceAnalyses: analyses)
    }

    static func files(_ delivery: ExportPackage.Manifest, snapshot: ExportSnapshot, roomID: UUID?) throws -> [File] {
        guard delivery.rooms.count == snapshot.rooms.count, delivery.rooms.count == snapshot.project.rooms.count else {
            throw MotorError("Antallet af rum og kildeindeks stemmer ikke.")
        }
        var files: [File] = [], rooms: [RoomEntry] = [], lookup: [String: [Lookup]] = [:]
        for (index, room) in delivery.rooms.enumerated() {
            let evidence = snapshot.rooms[index], rawRoom = snapshot.project.rooms[index]
            guard room.id == evidence.roomId, room.id == rawRoom.id else { throw MotorError("Rummets kildeindeks stemmer ikke.") }
            let folder = "rum/" + room.id.uuidString.lowercased() + "/"
            let photoIndex = folder + "fotos.json", raw = "evidens.json#/rooms/\(index)"
            let results = Dictionary(uniqueKeysWithValues: evidence.observations.enumerated().map {
                ($0.element.id, raw + "/observations/\($0.offset)/result")
            })
            let jobList = evidence.jobs.enumerated().map { offset, item in
                Job(id: item.id, photoID: item.photo.id, photoPath: item.photo.assetPath, task: item.task,
                    modelRevision: item.revision, state: item.state,
                    jobRef: raw + "/jobs/\(offset)", resultRef: results[item.id])
            }
            let jobs = Dictionary(uniqueKeysWithValues: jobList.map { ($0.id, $0) })
            let byPhoto = Dictionary(grouping: evidence.jobs, by: \.photo.id)
            // A crop belongs to the source named in the request, even on a shared overview photo.
            var sourceJobs: [String: [Job]] = [:]
            for item in evidence.jobs {
                var sourceID = item.photo.partID
                if let payload = item.input, payload.schema == SurfaceRequest.schema {
                    sourceID = try payload.decode(SurfaceRequest.self).sourceID
                }
                if let sourceID, let job = jobs[item.id] { sourceJobs[sourceID, default: []].append(job) }
            }
            let originals = evidence.photos.enumerated().map { offset, item in
                let metadata = item.metadata?.schema == "field-photo/1" ? try? item.metadata?.decode(PhotoCaptureMetadata.self) : nil
                let spatial = metadata?.spatial
                let frame = spatial?.schema == FrameEvidence.schema ? try? spatial?.decode(FrameEvidence.self) : nil
                return Original(photoID: item.id, path: item.assetPath, rawPhotoRef: raw + "/photos/\(offset)",
                         jobs: (byPhoto[item.id] ?? []).compactMap { jobs[$0.id] },
                         geometryPath: frame?.geometryPath, depthPath: frame?.depthPath)
            }
            let originalRefs = Dictionary(uniqueKeysWithValues: originals.enumerated().map {
                ($0.element.photoID, photoIndex + "#/originals/\($0.offset)")
            })
            let geometry = Dictionary((rawRoom.geometry ?? []).map { ($0.epochID, $0.assetPath) },
                                      uniquingKeysWith: { first, _ in first })
            let samples = (room.parts.flatMap(\.photos) + room.excludedPhotos).map(\.path).filter { $0.hasPrefix("fotos/") }
            files.append(try json(RoomPhotos(roomID: room.id, originals: originals, examplePhotoPaths: Set(samples).sorted(),
                                             spatialPaths: room.spatialFiles), at: photoIndex))
            rooms.append(RoomEntry(roomID: room.id, name: room.name, physicalPartCount: room.parts.count,
                                   guide: folder + "README.md", photoIndex: photoIndex))
            var guide = "# Rum · \(literal(room.name))\n\nRum-ID \(room.id.uuidString). **\(room.documentationProgress).**\n\n[Projekt og læsevejledning](../../README.md) · [Fotos, analysejob og rumgeometri](fotos.json) · [Opslag på alle del-ID’er](../../del-id.json)\n\n## Bygningsdele\n\n"
            for (partIndex, record) in room.parts.enumerated() {
                let canonical = record.part.id
                let local = "dele/" + filename(canonical), path = folder + local
                let ids = Set(record.sources.map(\.id)), aliases = record.sources.map(\.id).filter { $0 != canonical }
                let photos = Dictionary(grouping: record.photos, by: \.observationID)
                let sources = record.sources.map { part in
                    let evidencePhotos = (photos[part.id] ?? []).map { photo in
                        Photo(path: photo.path, kind: photo.path.hasPrefix("fotos/") ? "example" : "original",
                              photoID: photo.photoID, originalRef: photo.photoID.flatMap { originalRefs[$0] })
                    }
                    return source(part, photos: evidencePhotos, ocr: record.ocr.filter { $0.sourceID == part.id },
                                  surface: record.surfaces?.first { $0.sourceID == part.id }, jobs: jobs,
                                  analyses: sourceJobs[part.id] ?? [], geometry: geometry)
                }
                let decisions = room.decisions.filter { ids.contains($0.pair.first) || ids.contains($0.pair.second) }
                let confirmedPairs = decisions.contains { $0.answer == .same && ids.contains($0.pair.first) && ids.contains($0.pair.second) }
                let passport = Passport(roomID: room.id, roomName: room.name, canonicalID: canonical, name: record.part.name,
                                        aliases: aliases, sources: sources, resolvedType: record.resolvedType,
                                        resolvedColor: record.resolvedColor, resolvedWidth: record.resolvedWidth,
                                        documentationStatus: record.documentationStatus,
                                        identityAssessment: record.identityAssessment,
                                        humanIdentityStatus: confirmedPairs ? "see_confirmed_pairs" : "no_same_part_confirmation_recorded",
                                        identityDecisions: decisions,
                                        openIdentityQuestions: room.reviews.filter { ids.contains($0.first) || ids.contains($0.second) },
                                        differingFields: record.differingFields, unresolvedFields: record.uncheckedFields,
                                        fullRecordRef: "dele.json#/rooms/\(index)/parts/\(partIndex)")
                files.append(try json(passport, at: path))
                for id in [canonical] + aliases {
                    lookup[id, default: []].append(Lookup(roomID: room.id, status: id == canonical ? "canonical" : "alias",
                                                         canonicalID: canonical, passport: path))
                }
                let aliasText = aliases.isEmpty ? "" : " · tidligere ID: " + aliases.map(literal).joined(separator: ", ")
                let photoCount = Set(record.photos.map(\.path)).count
                guide += "- \(literal(canonical)) · \(literal(record.part.name))\(aliasText) · \(record.documentationLabel) · \(photoCount) fotos · [Åbn delpas](\(local))\n"
            }
            if room.parts.isEmpty { guide += "Ingen aktive bygningsdele.\n" }
            for part in room.excludedSources {
                lookup[part.id, default: []].append(Lookup(roomID: room.id, status: "excluded", canonicalID: nil, passport: nil))
            }
            guide += "\n## Åbne spørgsmål\n\n"
            guide += room.openQuestions.isEmpty ? "Ingen åbne spørgsmål registreret.\n" : room.openQuestions.map { "- " + literal($0) + "\n" }.joined()
            guide += "\nHvert delpas viser også ubekræftede og ukendte felter pr. kilde. Et tomt spørgefelt kan derfor godt ledsage en ukendt bredde, type eller overflade.\n"
            files.append(File(path: folder + "README.md", content: guide))
        }
        files.append(try json(lookup, at: "del-id.json"))
        let map = Map(projectID: delivery.projectID, projectName: delivery.project, revision: delivery.revision,
                      scope: roomID == nil ? "project" : "room", physicalPartCount: rooms.reduce(0) { $0 + $1.physicalPartCount },
                      roomCount: rooms.count, rooms: rooms)
        files.append(try json(map, at: "manifest.json"))
        return files
    }
}
