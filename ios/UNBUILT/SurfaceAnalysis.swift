import CoreML
import CryptoKit
import UIKit

/// Pixel coordinates from the top left of an upright, aspect-preserving sample of the original.
struct SurfaceCrop: Codable, Hashable {
    let x, y, side, imageWidth, imageHeight: Int
    static let maxDimension = 2048

    var rect: CGRect { CGRect(x: x, y: y, width: side, height: side) }
    var description: String { "\(x),\(y) · \(side) × \(side) px i \(imageWidth) × \(imageHeight) px" }

    static func select(in image: CGImage, box: CGRect?, at point: CGPoint? = nil) -> Self? {
        let w = image.width, h = image.height
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let bounds = (box ?? unit).intersection(unit)
        guard !bounds.isNull, !bounds.isEmpty else { return nil }
        let left = Int(ceil(bounds.minX * CGFloat(w))), right = Int(floor(bounds.maxX * CGFloat(w)))
        let top = Int(ceil(bounds.minY * CGFloat(h))), bottom = Int(floor(bounds.maxY * CGFloat(h)))
        let available = min(right - left, bottom - top)
        guard available > 0 else { return nil }
        let side = max(1, available / 2)
        let cx = (point?.x ?? bounds.midX) * CGFloat(w)
        let cy = (point?.y ?? bounds.midY) * CGFloat(h)
        return Self(x: max(left, min(right - side, Int(cx) - side / 2)),
                    y: max(top, min(bottom - side, Int(cy) - side / 2)),
                    side: side, imageWidth: w, imageHeight: h)
    }
}

struct SurfaceRequest: Codable, Hashable {
    let sourceID: String
    let crop: SurfaceCrop

    static let schema = "surface-crop/1"
}

struct SurfaceMaterial: Codable, Hashable {
    let taxonomyID: Int
    let name: String
    let coverage: Double
    var percent: String {
        if coverage > 0 && coverage < 0.01 { return "under 1 %" }
        if coverage > 0.99 && coverage < 1 { return "over 99 %" }
        return coverage.formatted(.percent.precision(.fractionLength(0)).locale(Locale(identifier: "da_DK")))
    }
    var description: String { name + " · " + percent + " af udsnittet" }
}

struct SurfaceEvidence: Codable, Hashable, Identifiable {
    let id: Int64
    let sourceID: String
    let photoID: UUID
    let path: String
    let crop: SurfaceCrop
    let revision: String
    let materials: [SurfaceMaterial]

    static let schema = "visible-surface/1"
    var description: String { materials.map(\.description).joined(separator: ", ") }
    func decision(for material: SurfaceMaterial) -> SurfaceDecision {
        SurfaceDecision(value: material.name, jobID: id)
    }
}

struct SurfaceDecision: Codable, Hashable {
    let value: String?
    var jobID: Int64?

    static func manual(_ text: String) -> Self {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(value: value.isEmpty ? nil : value)
    }
    var status: String {
        guard value != nil else { return "Angivet som ukendt" }
        return jobID == nil ? "Angivet af registrant" : "Bekræftet af registrant"
    }
}

struct SurfacePhoto: Identifiable {
    let sourceID: String
    let url: URL
    let photo: MotorPhoto
    let box: CGRect?
    let label: String
    let isExample: Bool
    var id: String { sourceID + "/" + photo.id.uuidString }

    static func fixtureID(room: UUID, name: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data((room.uuidString + "/" + name).utf8)).prefix(16))
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}

enum SurfaceModel {
    static let task = PhotoTask(task: "segment.visible-surface", revision: "apple-dms46-v1/coreml-2",
                                supersedes: ["apple-dms46-v1/coreml-1"])
    private static let side = 512

    // Each index in the output mask maps through the 46-class subset in upstream inference.py.
    static let classes: [(Int, String)] = [
        (1, "Dyrehud"), (2, "Knogle, tand eller horn"), (3, "Murværk"), (4, "Pap"), (5, "Tæppe"),
        (6, "Loftplade"), (7, "Keramik"), (8, "Kridttavle"), (9, "Blandede genstande"), (10, "Beton"),
        (11, "Kork"), (12, "Kompositsten"), (13, "Tekstil"), (15, "Ild"), (16, "Løv"), (17, "Mad"),
        (18, "Pels"), (19, "Ædelsten eller kvarts"), (20, "Glas"), (21, "Hår"), (23, "Is"), (24, "Læder"),
        (26, "Metal"), (27, "Spejl"), (29, "Maling, puds eller emalje"), (30, "Papir"), (32, "Foto eller maleri"),
        (33, "Gennemsigtig plast"), (34, "Uigennemsigtig plast"), (35, "Gummi eller latex"), (36, "Sand"),
        (37, "Hud"), (38, "Himmel"), (39, "Sne"), (41, "Jord eller mudder"), (43, "Natursten"),
        (44, "Poleret sten"), (46, "Flise"), (47, "Tapet"), (48, "Vand"), (49, "Voks"), (50, "Whiteboard"),
        (51, "Flet"), (52, "Træ"), (53, "Levende træ"), (56, "Asfalt")
    ]

    static func load() throws -> MLModel {
        guard let url = Bundle.main.url(forResource: "DMS46", withExtension: "mlmodelc") else {
            throw MotorError("Overflademodellen mangler. Du kan selv angive overfladen.")
        }
        let configuration = MLModelConfiguration()
        #if targetEnvironment(simulator)
        configuration.computeUnits = .cpuOnly
        #endif
        return try MLModel(contentsOf: url, configuration: configuration)
    }

    static func sample(_ image: CGImage, crop: SurfaceCrop) throws -> CGContext {
        guard crop.imageWidth == image.width, crop.imageHeight == image.height, crop.side > 0,
              CGRect(x: 0, y: 0, width: image.width, height: image.height).contains(crop.rect)
        else { throw MotorError("Udsnittet ligger uden for fotoet.") }
        guard let context = OriginalImage.render(image, rect: crop.rect, width: side, height: side) else {
            throw MotorError("Fotoets farver kunne ikke læses.")
        }
        return context
    }

    static func normalizedRGB(_ url: URL, crop: SurfaceCrop) throws -> MLMultiArray {
        let image = try OriginalImage.thumbnail(url, maxSize: SurfaceCrop.maxDimension)
        let context = try sample(image, crop: crop)
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else {
            throw MotorError("Fotoets farver kunne ikke læses.")
        }
        defer { withExtendedLifetime(context) {} }
        let count = side * side
        let input = try MLMultiArray(shape: [1, 3, NSNumber(value: side), NSNumber(value: side)], dataType: .float16)
        let values = input.dataPointer.assumingMemoryBound(to: Float16.self)
        let means: [Float] = [0.485, 0.456, 0.406], stds: [Float] = [0.229, 0.224, 0.225]
        for c in 0..<3 {
            let lookup = (0..<256).map { Float16((Float($0) / 255 - means[c]) / stds[c]) }
            for i in 0..<count { values[c * count + i] = lookup[Int(pixels[i * 4 + c])] }
        }
        return input
    }

    static func analyze(_ job: PhotoJob, url: URL, model: MLModel) throws -> SurfaceEvidence {
        guard job.input?.schema == SurfaceRequest.schema, let request = try job.input?.decode(SurfaceRequest.self) else {
            throw MotorError("Overfladeudsnittet mangler.")
        }
        let crop = request.crop
        let count = side * side
        let input = try normalizedRGB(url, crop: crop)
        let result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["normalized_rgb": input]))
        guard let mask = result.featureNames.compactMap({ result.featureValue(for: $0)?.multiArrayValue }).first,
              mask.dataType == .int32, mask.shape.map(\.intValue) == [1, 1, side, side] else {
            throw MotorError("Overflademodellen leverede et ukendt resultat.")
        }
        var counts = Array(repeating: 0, count: classes.count)
        try mask.withUnsafeBufferPointer(ofType: Int32.self) { values in
            let strides = mask.strides.map(\.intValue)
            for y in 0..<side {
                for x in 0..<side {
                    let label = Int(values[y * strides[2] + x * strides[3]])
                    guard classes.indices.contains(label) else { throw MotorError("Ukendt overfladeklasse.") }
                    counts[label] += 1
                }
            }
        }
        let top = counts.indices.filter { counts[$0] > 0 }.sorted {
            counts[$0] == counts[$1] ? $0 < $1 : counts[$0] > counts[$1]
        }.prefix(3).map {
            SurfaceMaterial(taxonomyID: classes[$0].0, name: classes[$0].1, coverage: Double(counts[$0]) / Double(count))
        }
        return SurfaceEvidence(id: job.id, sourceID: request.sourceID, photoID: job.photo.id, path: job.photo.assetPath,
                               crop: crop, revision: job.revision, materials: top)
    }
}

extension FieldBook {
    func surfacePhotos(room: Room, sources: [Part]) -> [SurfacePhoto] {
        guard let motor else { return [] }
        let jobs = photoJobs[room.id] ?? []
        var choices: [SurfacePhoto] = []
        for source in sources {
            if let job = jobs.first(where: { $0.photo.id == source.detection?.photoID || $0.photo.assetPath == source.photo }),
               let url = try? motor.assetURL(for: job.photo.assetPath) {
                choices.append(SurfacePhoto(sourceID: source.id, url: url, photo: job.photo, box: source.detection?.detection.box,
                                            label: source.id + " · Vægfoto", isExample: false))
            } else if let name = source.photo, let url = Bundle.main.url(forResource: name, withExtension: "jpg") {
                let id = SurfacePhoto.fixtureID(room: room.id, name: name)
                let photo = MotorPhoto(photoID: id, roomID: room.id, assetPath: "originals/\(id.uuidString).jpg", contentType: "public.jpeg")
                choices.append(SurfacePhoto(sourceID: source.id, url: url, photo: photo, box: nil,
                                            label: source.id + " · Eksempelfoto", isExample: true))
            }
            var seen = Set(choices.filter { $0.sourceID == source.id }.map { $0.photo.id })
            let closeups = jobs.filter { $0.photo.partID == source.id && seen.insert($0.photo.id).inserted }
            for (index, job) in closeups.enumerated() {
                if let url = try? motor.assetURL(for: job.photo.assetPath) {
                    choices.append(SurfacePhoto(sourceID: source.id, url: url, photo: job.photo, box: nil,
                                                label: source.id + " · Nærfoto \(index + 1)", isExample: false))
                }
            }
        }
        return choices
    }

    func surfaceEvidence(roomID: UUID, sources: [Part]) -> [SurfaceEvidence] {
        let ids = Set(sources.map(\.id))
        return (photoJobs[roomID] ?? []).reversed().compactMap { job in
            guard case let .surface(surface) = photoResults[job.id]?.analysis, ids.contains(surface.sourceID) else { return nil }
            return surface
        }
    }

    func unreadableSurface(for choice: SurfacePhoto, crop: SurfaceCrop) -> UnreadableResult? {
        let request = SurfaceRequest(sourceID: choice.sourceID, crop: crop)
        for job in photoJobs[choice.photo.roomID] ?? [] where job.photo.id == choice.photo.id && job.revision == SurfaceModel.task.revision {
            if let issue = photoResults[job.id]?.unreadable, issue.surfaceRequest == request { return issue }
        }
        return nil
    }

    @MainActor
    func examine(_ choice: SurfacePhoto, crop: SurfaceCrop) async throws -> SurfaceEvidence {
        guard let motor, let room = projects.lazy.flatMap(\.rooms).first(where: { $0.id == choice.photo.roomID }),
              let source = room.allSources.first(where: { $0.id == choice.sourceID }),
              surfacePhotos(room: room, sources: [source]).contains(where: { $0.id == choice.id && $0.isExample == choice.isExample })
        else { throw FieldBookItem.missing }
        let input = try MotorPayload(schema: SurfaceRequest.schema, value: SurfaceRequest(sourceID: choice.sourceID, crop: crop))
        var task = SurfaceModel.task
        task.input = input
        let job: PhotoJob
        if choice.isExample {
            // This is a new analysis request. Capture replay would reuse a completed older revision.
            task.supersedes = nil
            let jobs = try motor.captureOriginal(Data(contentsOf: choice.url), photoID: choice.photo.id,
                                                 roomID: choice.photo.roomID, fileExtension: "jpg", contentType: "public.jpeg", tasks: [task],
                                                 expectedRevision: revision)
            guard let first = jobs.first else { throw MotorError("Overfladejobbet mangler.") }
            job = first
        } else {
            job = try motor.enqueue(choice.photo, task: task.task, revision: task.revision, input: input)
        }
        if job.state == .retryable {
            try await retryPhoto(job)
        } else {
            try await resumePhotos(waitingFor: [job])
        }
        guard let result = photoResults[job.id] else {
            throw MotorError(photoJobs[choice.photo.roomID]?.first { $0.id == job.id }?.error ?? "Overfladen kunne ikke undersøges.")
        }
        guard case let .surface(surface) = result.analysis else {
            throw MotorError(result.unreadable?.message ?? "Overfladeanalysen er utilgængelig.")
        }
        return surface
    }
}

/// The registrant's entry and the model's evidence stay attached to their source after regrouping.
struct SurfacePassport: Codable {
    let sourceID: String
    let value: String?
    let status: String
    let confirmedJobID: Int64?
    let confirmedTaxonomyID: Int?
    let summary: String
    let suggestions: [SurfaceEvidence]

    init(source: Part, evidence: [SurfaceEvidence]) {
        sourceID = source.id
        value = source.surface?.value
        suggestions = evidence.filter { $0.sourceID == source.id }.sorted { $0.id > $1.id }
        // Job and stored label together identify one material, including in older catalogues.
        let selected = suggestions.first { $0.id == source.surface?.jobID }?.materials.first { $0.name == source.surface?.value }
        confirmedJobID = source.surface?.jobID
        confirmedTaxonomyID = selected?.taxonomyID
        status = source.surface?.status ?? (suggestions.isEmpty ? "Ukendt" : "Afventer bekræftelse")
        if let value {
            summary = "Registranten har " + (confirmedJobID == nil ? "angivet" : "bekræftet") + " den synlige overflade som " + value + "."
        } else if source.surface != nil {
            summary = "Registranten har angivet overfladen som ukendt."
        } else if suggestions.isEmpty {
            summary = "Den synlige overflade er ukendt."
        } else {
            summary = "Den synlige overflade afventer registrantens vurdering."
        }
    }
    var reference: SurfaceEvidence? {
        suggestions.first { $0.id == confirmedJobID } ?? suggestions.first
    }
    func description(of suggestion: SurfaceEvidence) -> String {
        guard suggestion.id == confirmedJobID,
              let selected = suggestion.materials.first(where: { $0.taxonomyID == confirmedTaxonomyID })
        else { return "Billedforslag · " + suggestion.description }
        let others = suggestion.materials.filter { $0.taxonomyID != selected.taxonomyID }
        let confirmed = "Bekræftet forslag · " + selected.description
        return others.isEmpty ? confirmed : confirmed + ". Andre billedforslag · " + others.map(\.description).joined(separator: ", ")
    }
    var sourceDescription: String {
        suggestions.map { suggestion in
            [description(of: suggestion), suggestion.revision, suggestion.photoID.uuidString, suggestion.path,
             suggestion.crop.description].joined(separator: " · ")
        }.joined(separator: " | ")
    }
}
