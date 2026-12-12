import Foundation

enum FieldBookItem: Hashable {
    case project(UUID)
    case room(UUID, UUID)
    case photo(UUID, UUID, UUID)
    case registration(UUID, UUID, String)
    case observation(UUID, UUID, String)
    case examplePhoto(UUID, UUID, String, String)

    private var scope: (project: UUID, room: UUID?) {
        switch self {
        case let .project(p): (p, nil)
        case let .room(p, r), let .photo(p, r, _), let .registration(p, r, _),
             let .observation(p, r, _), let .examplePhoto(p, r, _, _): (p, r)
        }
    }

    static var missing: MotorError { MotorError("Elementet findes ikke længere.") }

    func remove(from projects: inout [Project], using motor: LocalMotor) throws -> CatalogueDeletion {
        guard let pi = projects.firstIndex(where: { $0.id == scope.project }) else { throw Self.missing }
        guard let rid = scope.room else {
            return CatalogueDeletion(roomIDs: projects.remove(at: pi).rooms.map(\.id))
        }
        guard let ri = projects[pi].rooms.firstIndex(where: { $0.id == rid }) else { throw Self.missing }
        if case .room = self {
            let room = projects[pi].rooms.remove(at: ri)
            let previous = (projects[pi].retiredPartNumbers ?? [:]).merging(room.retiredPartNumbers ?? [:], uniquingKeysWith: max)
            projects[pi].retiredPartNumbers = retiredNumbers(including: room.allSources, previous: previous)
            return CatalogueDeletion(roomIDs: [rid])
        }

        let jobs = try motor.jobs(roomID: rid)
        let observations = try motor.observations(roomID: rid)
        let evidence = try projects[pi].rooms[ri].remove(self, jobs: jobs, observations: observations)
        try projects[pi].rooms[ri].reconcile(using: motor)
        return CatalogueDeletion(rooms: [evidence])
    }
}

// Legacy IDs and their saved prefixes may contain free text. Only automatic series need a counter.
private func retiredNumbers(including parts: [Part], previous: [String: Int]?) -> [String: Int]? {
    let prefixes = ["M", "G", "R", "F"]
    var numbers = (previous ?? [:]).filter { prefixes.contains($0.key) && $0.value > 0 }
    for part in parts {
        guard let prefix = prefixes.first(where: { part.id.hasPrefix($0 + "-") }),
              let number = Int(part.id.dropFirst(prefix.count + 1)), number > numbers[prefix, default: 0] else { continue }
        numbers[prefix] = number
    }
    return numbers.isEmpty ? nil : numbers
}

struct RoomSurfaceID: Codable, Hashable {
    let epochID: UUID
    let surfaceID: UUID
}

/// Only references retired during this session can be returned by a stale picker or editor.
struct RemovedEvidence {
    private(set) var photos = Set<UUID>()
    private var paths = Set<String>()
    private var surfaceJobs = Set<Int64>()
    private var examples: [String: Set<String>] = [:]

    mutating func record(_ item: FieldBookItem, scope: RoomEvidenceDeletion, jobs: [PhotoJob]) {
        photos.formUnion(scope.photoIDs)
        if case let .examplePhoto(_, _, sourceID, name) = item {
            examples[sourceID, default: []].insert(name)
        }
        let sources = Set(scope.sourceIDs)
        for job in jobs {
            if photos.contains(job.photo.id) || job.photo.partID.map(sources.contains) == true {
                photos.insert(job.photo.id)
                paths.insert(job.photo.assetPath)
                if job.task == SurfaceModel.task.task { surfaceJobs.insert(job.id) }
            } else if let sourceID = job.surfaceSourceID,
                      sources.contains(sourceID) || scope.crops.contains(where: { $0.photoId == job.photo.id && $0.sourceId == sourceID }) {
                surfaceJobs.insert(job.id)
            }
        }
    }

    func references(_ part: Part) -> Bool {
        if let photo = part.photo, paths.contains(photo) || examples[part.id]?.contains(photo) == true { return true }
        return (part.platePhoto && examples[part.id]?.contains("plate") == true)
            || part.detection.map { photos.contains($0.photoID) } == true
            || part.photoConfirmation.map { photos.contains($0.photoID) } == true
            || part.plateConfirmationPhotoID.map(photos.contains) == true
            || part.surface?.jobID.map(surfaceJobs.contains) == true
    }
}

private extension Room {
    mutating func remove(_ item: FieldBookItem, jobs: [PhotoJob],
                         observations: [PhotoObservation]) throws -> RoomEvidenceDeletion {
        var scope = RoomEvidenceDeletion(roomID: id)
        var sources = allSources
        switch item {
        case let .registration(_, _, canonicalID):
            guard parts.contains(where: { $0.id == canonicalID }) else { throw FieldBookItem.missing }
            scope.sourceIDs = self.sources(for: canonicalID).map(\.id)
        case let .observation(_, _, sourceID):
            guard sources.contains(where: { $0.id == sourceID }) else { throw FieldBookItem.missing }
            scope.sourceIDs = [sourceID]
        case let .photo(_, _, photoID):
            guard let photo = jobs.first(where: { $0.photo.id == photoID })?.photo else { throw FieldBookItem.missing }
            scope.photoIDs = [photoID]
            let suggestions = sources.indices.compactMap { i -> (Int, Part)? in
                let source = sources[i]
                guard let ref = source.detection, ref.photoID == photoID else { return nil }
                return (i, Part.suggestion(id: source.id, reference: ref, photo: photo))
            }
            let sourcesWithOtherPhotos = Set(jobs.filter { $0.photo.id != photoID }.flatMap { job in
                [job.photo.partID, job.surfaceSourceID].compactMap { $0 }
            })
            let untouched = Set(suggestions.compactMap { i, suggestion in
                sources[i] == suggestion && !sourcesWithOtherPhotos.contains(suggestion.id) ? suggestion.id : nil
            })
            let marked = Set((documentationMarks ?? []).compactMap { canonicalID(for: $0.partID) })
            // Keep a marked registration if all observations representing it would otherwise be deleted.
            let retain = marked.intersection(untouched).filter { canonicalID in
                self.sources(for: canonicalID).allSatisfy { untouched.contains($0.id) }
            }
            for (i, suggestion) in suggestions {
                if untouched.contains(suggestion.id) && !retain.contains(suggestion.id) {
                    scope.sourceIDs.append(suggestion.id)
                } else {
                    sources[i].detachSuggestion(suggestion, keepName: marked.contains(suggestion.id))
                    // Undo of an independent edit must not bring back the deleted model provenance.
                    if previousTypes[suggestion.id]?.source == suggestion.typeSource {
                        previousTypes[suggestion.id] = FormerType(kind: "Ukendt", source: "Ikke angivet")
                    }
                }
            }
        case let .examplePhoto(_, _, sourceID, name):
            guard let i = sources.firstIndex(where: { $0.id == sourceID }) else { throw FieldBookItem.missing }
            if name == "plate" && sources[i].platePhoto {
                sources[i].platePhoto = false
            } else {
                guard sources[i].photo == name, !name.hasPrefix("originals/") else { throw FieldBookItem.missing }
                sources[i].photo = nil
                sources[i].photoColor = nil
            }
            scope.crops = [CropDeletion(photoId: SurfacePhoto.fixtureID(room: id, name: name), sourceId: sourceID)]
        case .room, .project:
            throw FieldBookItem.missing
        }

        let removed = Set(scope.sourceIDs)
        let removedPhotos = Set(scope.photoIDs + jobs.compactMap { job in
            job.photo.partID.map(removed.contains) == true ? job.photo.id : nil
        })
        let removedPaths = Set(jobs.filter { removedPhotos.contains($0.photo.id) }.map(\.photo.assetPath))
        let removedJobs = Set(jobs.filter { job in
            removedPhotos.contains(job.photo.id) || job.surfaceSourceID.map(removed.contains) == true ||
                scope.crops.contains { $0.photoId == job.photo.id && $0.sourceId == job.surfaceSourceID }
        }.map(\.id))
        let removedExample: DocumentationPhoto? = if case let .examplePhoto(_, _, sourceID, name) = item {
            DocumentationPhoto(sourceID: sourceID, example: name)
        } else { nil }
        documentationMarks?.removeAll { $0.referencesRemovedEvidence(sources: removed, photos: removedPhotos, example: removedExample) }
        if documentationMarks?.isEmpty == true { documentationMarks = nil }

        let removedSources = sources.filter { removed.contains($0.id) }
        retiredPartNumbers = retiredNumbers(including: removedSources, previous: retiredPartNumbers)
        for source in removedSources {
            if let ref = source.detection, !removedPhotos.contains(ref.photoID),
               let box = DetectionDeletion(ref, observations: observations) {
                scope.detections.append(box)
            }
            if let geometry = source.geometry, let surfaceID = geometry.surfaceID {
                let key = RoomSurfaceID(epochID: geometry.epochID, surfaceID: surfaceID)
                if !(deletedSurfaces ?? []).contains(key) { deletedSurfaces = (deletedSurfaces ?? []) + [key] }
            }
        }
        sources.removeAll { removed.contains($0.id) }
        photoPartReviews?.removeAll { removedPhotos.contains($0.photoID) }
        for i in sources.indices {
            if let confirmation = sources[i].photoConfirmation, removedPhotos.contains(confirmation.photoID) {
                sources[i].photoConfirmation = nil
            }
            if sources[i].photo.map(removedPaths.contains) == true {
                sources[i].photo = nil
                // A different cover photo may have been attached after detection.
                sources[i].photoColor = sources[i].detection?.detection.photoColor
            }
            if sources[i].plateConfirmationPhotoID.map(removedPhotos.contains) == true {
                sources[i].plateConfirmationPhotoID = nil
                sources[i].plateAnswer = nil
            }
            if sources[i].surface?.jobID.map(removedJobs.contains) == true {
                sources[i].surface = nil
            }
        }
        if !removed.isDisjoint(with: pair) {
            pair = []
            duplicateAnswer = nil
        }
        identity?.decisions.removeAll { removed.contains($0.pair.first) || removed.contains($0.pair.second) }
        identity?.excludedIDs.removeAll(where: removed.contains)
        if let groups = identity?.groups {
            identity?.groups = groups.map { $0.filter { !removed.contains($0) } }.filter { !$0.isEmpty }
        }
        previousTypes = previousTypes.filter { !removed.contains($0.key) }
        replaceSources(sources)
        return scope
    }
}

extension PhotoJob {
    var surfaceSourceID: String? {
        guard task == SurfaceModel.task.task, input?.schema == SurfaceRequest.schema else { return nil }
        return try? input?.decode(SurfaceRequest.self).sourceID
    }
}

extension Part {
    static func suggestion(id: String, reference: DetectionReference, photo: MotorPhoto) -> Part {
        let metadata = try? photo.metadata?.decode(PhotoCaptureMetadata.self)
        let item = reference.detection
        let width = item.lidarFrontEstimate.map { Double($0.widthCM) }
        return Part(id: id, name: item.name, wall: metadata?.wall ?? item.spatial?.wallLabel ?? "",
                    position: metadata?.position ?? "", kind: item.name, typeSource: item.typeSource,
                    width: width, widthSource: width == nil ? Self.unspecifiedWidthMethod : Self.lidarWidthMethod,
                    condition: "Ikke vurderet", photo: photo.assetPath, photoColor: item.photoColor, detection: reference)
    }

    fileprivate mutating func detachSuggestion(_ suggestion: Part, keepName: Bool) {
        detection = nil
        if suggestion.photoColor != nil { photoColor = nil }
        if widthSource == Self.lidarWidthMethod {
            width = nil
            widthSource = Self.unspecifiedWidthMethod
        }
        if !keepName && name == suggestion.name { name = "Bygningsdel " + id }
        if wall == suggestion.wall { wall = "" }
        if position == suggestion.position { position = "" }
        if typeSource == suggestion.typeSource && kind == suggestion.kind {
            kind = "Ukendt"
            typeSource = "Ikke angivet"
        }
    }
}
