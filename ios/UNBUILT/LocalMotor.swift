import Foundation

/// A versioned payload owned by the native analysis or capture implementation.
/// Store small measurements, model provenance and file references here; originals live on disk.
struct MotorPayload: Codable, Equatable {
    let schema: String
    let json: String

    init<T: Encodable>(schema: String, value: T) throws {
        self.schema = schema
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        json = String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }
}

struct MotorPhoto: Codable, Equatable, Identifiable {
    let photoID: UUID
    let roomID: UUID
    let assetPath: String
    var partID: String? = nil
    var metadata: MotorPayload? = nil
    var contentType: String? = nil
    var id: UUID { photoID }

    enum CodingKeys: String, CodingKey {
        case photoID = "photoId", roomID = "roomId", assetPath, partID = "partId", metadata, contentType
    }
}

struct PhotoTask: Codable, Equatable {
    let task: String
    let revision: String
    var supersedes: [String]? = nil
    var input: MotorPayload? = nil
}

struct PhotoJob: Codable, Equatable, Identifiable {
    enum State: String, Codable { case pending, running, retryable, done }
    let id: Int64
    let photo: MotorPhoto
    let task: String
    let revision: String
    let input: MotorPayload?
    var requestedRevision: String? = nil
    let state: State
    let attempt: Int64
    let error: String?
}

struct PhotoObservation: Codable, Equatable, Identifiable {
    let job: PhotoJob
    let result: MotorPayload
    var id: Int64 { job.id }

    // Keep the motor's envelope intact. Interpret the nested payload once, for both live and frozen observations.
    enum Analysis: Equatable {
        case detections([Detection])
        case lines([RecognizedLine])
        case surface(SurfaceEvidence)
        case unreadable(UnreadableResult)
        case unsupported
    }

    let analysis: Analysis
    var unreadable: UnreadableResult? {
        guard case let .unreadable(issue) = analysis else { return nil }
        return issue
    }

    private enum CodingKeys: String, CodingKey { case job, result }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(job: fields.decode(PhotoJob.self, forKey: .job), result: fields.decode(MotorPayload.self, forKey: .result))
    }

    init(job: PhotoJob, result: MotorPayload) {
        self.job = job
        self.result = result
        do {
            switch result.schema {
            case PhotoAnalysis.detectionsSchema: analysis = .detections(try result.decode([Detection].self))
            case PhotoAnalysis.textSchema: analysis = .lines(try result.decode([RecognizedLine].self))
            case SurfaceEvidence.schema: analysis = .surface(try result.decode(SurfaceEvidence.self))
            default: analysis = .unsupported
            }
        } catch {
            let request = job.input?.schema == SurfaceRequest.schema ? try? job.input?.decode(SurfaceRequest.self) : nil
            analysis = .unreadable(UnreadableResult(jobID: job.id, photoID: job.photo.id, roomID: job.photo.roomID,
                                                    schema: result.schema, surfaceRequest: request))
        }
    }
}

struct UnreadableResult: Codable, Equatable, Identifiable {
    let jobID: Int64
    let photoID: UUID
    let roomID: UUID
    let schema: String
    let surfaceRequest: SurfaceRequest?
    var id: Int64 { jobID }

    var message: String {
        let subject = switch schema {
        case PhotoAnalysis.textSchema: "Tekstforslaget"
        case SurfaceEvidence.schema: "Overfladeanalysen"
        default: "Billedanalysen"
        }
        return "\(subject) fra job \(jobID) kan ikke læses."
    }
}

struct PendingCapture: Decodable, Equatable {
    let photoID: UUID
    let roomID: UUID

    enum CodingKeys: String, CodingKey { case photoID = "photoId", roomID = "roomId" }
}

struct CatalogueDeletion: Encodable {
    var roomIDs: [UUID] = []
    var rooms: [RoomEvidenceDeletion] = []

    enum CodingKeys: String, CodingKey { case roomIDs = "roomIds", rooms }
}

struct RoomEvidenceDeletion: Encodable {
    let roomID: UUID
    var photoIDs: [UUID] = []
    var sourceIDs: [String] = []
    var detections: [DetectionDeletion] = []
    var crops: [CropDeletion] = []

    enum CodingKeys: String, CodingKey {
        case roomID = "roomId", photoIDs = "photoIds", sourceIDs = "sourceIds", detections, crops
    }
}

struct CropDeletion: Encodable {
    let photoId: UUID
    let sourceId: String
}

struct DetectionDeletion: Encodable {
    let photoID: UUID
    let jobID: Int64
    let index: Int

    enum CodingKeys: String, CodingKey { case photoID = "photoId", jobID = "jobId", index }
}

extension DetectionDeletion {
    init?(_ reference: DetectionReference, observations: [PhotoObservation]) {
        // Old catalogues gained a job ID when first matched during projection, in job ID order.
        let jobID = reference.jobID ?? observations.sorted { $0.id < $1.id }.first { observation in
            guard observation.job.photo.id == reference.photoID,
                  case let .detections(boxes) = observation.analysis else { return false }
            return boxes.contains { $0.index == reference.detection.index && reference.detection.matchesLegacyBox($0) }
        }?.id
        guard let jobID else { return nil }
        self.init(photoID: reference.photoID, jobID: jobID, index: reference.detection.index)
    }
}

struct StoredCatalogue: Decodable {
    let projects: [Project]
    let imagePackReady: Bool
    let revision: Int64
}

struct MotorError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
    var isRevisionConflict: Bool { message == "Catalogue changed since loading" }
}

// The Rust handle serializes its connection and original-file handoff under one mutex.
final class LocalMotor: @unchecked Sendable {
    let directory: URL
    private let handle: OpaquePointer
    private let ephemeral: Bool

    // Preview stores have their own temporary directory. Tests and live accounts use separate roots.
    convenience init(directory: URL) throws {
        try self.init(directory: directory, ephemeral: false)
    }

    private init(directory: URL, ephemeral: Bool) throws {
        self.directory = directory
        self.ephemeral = ephemeral
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var error: UnsafeMutablePointer<CChar>?
        guard let handle = unbuilt_open(directory.appendingPathComponent("catalogue.sqlite").path, &error) else {
            throw Self.takeError(error)
        }
        self.handle = handle
    }

    deinit {
        unbuilt_close(handle)
        if ephemeral { try? FileManager.default.removeItem(at: directory) }
    }

    static func open(demoOnly: Bool, testing: Bool, reset: Bool) throws -> LocalMotor {
        let fm = FileManager.default
        if demoOnly {
            return try LocalMotor(directory: fm.temporaryDirectory.appendingPathComponent(UUID().uuidString), ephemeral: true)
        }
        let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = support.appendingPathComponent(testing ? "UNBUILT-ui-tests" : "UNBUILT", isDirectory: true)
        if testing && reset && fm.fileExists(atPath: directory.path) { try fm.removeItem(at: directory) }
        return try LocalMotor(directory: directory)
    }

    func assetURL(for assetPath: String) throws -> URL {
        let components = assetPath.components(separatedBy: "/")
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              components.first == "originals", components.count > 1 else {
            throw MotorError("Ugyldig sti til originalfotoet.")
        }
        return directory.appendingPathComponent(assetPath)
    }

    func loadCatalogue() throws -> StoredCatalogue? { try send(Request(op: "loadCatalogue")) }

    func saveCatalogue(_ projects: [Project], imagePackReady: Bool, expectedRevision: Int64,
                       deleting: CatalogueDeletion? = nil) throws -> Int64 {
        try send(Request(op: "saveCatalogue", expectedRevision: expectedRevision, imagePackReady: imagePackReady,
                         projects: projects, deleting: deleting))
    }

    /// Persists untouched original bytes, the shutter's spatial files, and all requested jobs.
    /// Keep the same photoID and parameters when retrying an interrupted capture.
    @discardableResult
    func captureOriginal(_ bytes: Data, photoID: UUID, roomID: UUID, partID: String? = nil,
                         fileExtension: String, contentType: String, metadata: MotorPayload? = nil,
                         tasks: [PhotoTask], expectedRevision: Int64? = nil, depthSidecar: Data? = nil,
                         geometrySidecar: Data? = nil) throws -> [PhotoJob] {
        let photo = MotorPhoto(photoID: photoID, roomID: roomID, assetPath: "originals/\(photoID.uuidString).\(fileExtension)",
                              partID: partID, metadata: metadata, contentType: contentType)
        func jsonText(_ data: Data?) throws -> String? {
            guard let data else { return nil }
            guard let text = String(data: data, encoding: .utf8) else {
                throw MotorError("Fotoets rumdata er ikke gyldig UTF-8.")
            }
            return text
        }
        let sidecars = try (depthSidecar == nil && geometrySidecar == nil) ? nil :
            CaptureSidecars(geometry: jsonText(geometrySidecar), depth: jsonText(depthSidecar))
        let request = CaptureRequest(photo: photo, tasks: tasks, expectedRevision: expectedRevision, sidecars: sidecars)
        let encoded = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        var error: UnsafeMutablePointer<CChar>?
        let output = bytes.withUnsafeBytes { buffer in
            unbuilt_capture(handle, encoded, buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count, &error)
        }
        return try Self.decode(output, error: error)
    }

    private struct CaptureRequest: Encodable {
        let photo: MotorPhoto
        let tasks: [PhotoTask]
        let expectedRevision: Int64?
        let sidecars: CaptureSidecars?
    }

    private struct CaptureSidecars: Encodable {
        let geometry: String?
        let depth: String?
    }

    @discardableResult
    func enqueue(_ photo: MotorPhoto, task: String, revision: String, input: MotorPayload? = nil) throws -> PhotoJob {
        let asset = try assetURL(for: photo.assetPath)
        guard try asset.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw MotorError("Originalfotoet kunne ikke åbnes.")
        }
        return try send(Request(op: "enqueue", photo: photo, task: task, revision: revision, input: input))
    }

    func claim(task: String, revision: String? = nil, supersedes: [String]? = nil) throws -> PhotoJob? {
        try send(Request(op: "claim", task: task, revision: revision, supersedes: supersedes))
    }

    @discardableResult
    func complete(_ job: PhotoJob, result: MotorPayload) throws -> PhotoObservation {
        try send(Request(op: "complete", id: job.id, attempt: job.attempt, result: result))
    }

    @discardableResult
    func fail(_ job: PhotoJob, error: String) throws -> PhotoJob {
        try send(Request(op: "fail", id: job.id, attempt: job.attempt, error: error))
    }

    @discardableResult
    func retry(_ id: Int64) throws -> PhotoJob { try send(Request(op: "retry", id: id)) }

    func jobs(roomID: UUID) throws -> [PhotoJob] { try send(Request(op: "jobs", roomId: roomID)) }

    /// Includes originals in the durable capture journal that can still recover on reopen.
    func captureExists(photoID: UUID) throws -> Bool { try send(Request(op: "captureExists", photoId: photoID)) }

    func pendingCaptures() throws -> [PendingCapture] { try send(Request(op: "pendingCaptures")) }

    /// Publishes each recoverable original independently and returns the ones still in the journal.
    func retryCaptures() throws -> [PendingCapture] { try send(Request(op: "retryCaptures")) }

    func observations(roomID: UUID) throws -> [PhotoObservation] {
        try send(Request(op: "observations", roomId: roomID))
    }

    func match(_ sources: [IdentitySource], decisions: [PartDecision], suggestions: [PartPair], previousGroups: [[String]]) throws -> IdentityMatches {
        try send(Request(op: "resolveIdentity", sources: sources, decisions: decisions, suggestions: suggestions, previousGroups: previousGroups))
    }

    func beginExport(projectID: UUID, roomID: UUID?, staging: URL, registeredBy: String = "") throws -> ExportSnapshot {
        struct Begin: Encodable {
            let op = "beginExport"
            let registeredBy: String
            let projectId: UUID
            let roomId: UUID?
            let staging: String
        }
        return try send(Begin(registeredBy: registeredBy, projectId: projectID, roomId: roomID, staging: staging.path))
    }

    func finishExport(staging: URL, destination: URL, reports: ExportReports, fixtures: [ExportFixture]) throws {
        struct Finish: Encodable {
            let op = "finishExport"
            let staging: String
            let destination: String
            let reports: ExportReports
            let fixtures: [ExportFixture]
        }
        let _: Bool = try send(Finish(staging: staging.path, destination: destination.path, reports: reports, fixtures: fixtures))
    }

    private struct Request: Encodable {
        let op: String
        var expectedRevision: Int64? = nil
        var imagePackReady: Bool? = nil
        var projects: [Project]? = nil
        var deleting: CatalogueDeletion? = nil
        var photo: MotorPhoto? = nil
        var task: String? = nil
        var revision: String? = nil
        var supersedes: [String]? = nil
        var input: MotorPayload? = nil
        var id: Int64? = nil
        var attempt: Int64? = nil
        var error: String? = nil
        var result: MotorPayload? = nil
        var roomId: UUID? = nil
        var photoId: UUID? = nil
        var sources: [IdentitySource]? = nil
        var decisions: [PartDecision]? = nil
        var suggestions: [PartPair]? = nil
        var previousGroups: [[String]]? = nil
    }

    private func send<T: Decodable>(_ request: some Encodable) throws -> T {
        let encoded = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        var error: UnsafeMutablePointer<CChar>?
        let response = unbuilt_command(handle, encoded, &error)
        return try Self.decode(response, error: error)
    }

    private static func decode<T: Decodable>(_ response: UnsafeMutablePointer<CChar>?, error: UnsafeMutablePointer<CChar>?) throws -> T {
        guard let response else { throw takeError(error) }
        defer { unbuilt_free(response) }
        return try JSONDecoder().decode(T.self, from: Data(bytes: response, count: strlen(response)))
    }

    private static func takeError(_ pointer: UnsafeMutablePointer<CChar>?) -> MotorError {
        guard let pointer else { return MotorError("Uventet fejl i det lokale lager.") }
        defer { unbuilt_free(pointer) }
        return MotorError(String(cString: pointer))
    }
}
