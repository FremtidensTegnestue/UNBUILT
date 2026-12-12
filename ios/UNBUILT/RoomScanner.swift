import SwiftUI
import AVFoundation
#if !targetEnvironment(simulator)
import ARKit
import CoreImage
import RoomPlan
import simd
#endif

struct RoomScannerSheet: View {
    let book: FieldBook
    let projectID: UUID
    let roomID: UUID
    @State private var attemptID = UUID()

    static var supported: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        RoomCaptureSession.isSupported && ARWorldTrackingConfiguration.isSupported
        #endif
    }

    static var canOpen: Bool {
        canOpen(supported: supported, authorization: AVCaptureDevice.authorizationStatus(for: .video))
    }

    static func canOpen(supported: Bool, authorization: AVAuthorizationStatus) -> Bool {
        supported && (authorization == .authorized || authorization == .notDetermined)
    }

    var body: some View {
        #if targetEnvironment(simulator)
        Text("Rumscanning kræver en iPhone med LiDAR.")
        #else
        RoomScannerScreen(book: book, projectID: projectID, roomID: roomID) { attemptID = UUID() }
            .id(attemptID)
        #endif
    }
}

#if !targetEnvironment(simulator)
@MainActor
final class RoomScanner: NSObject, ObservableObject, RoomCaptureSessionDelegate, ARSessionDelegate {
    enum Phase {
        case scanning, waitingForPhoto, awaitingFinalRoom, processingFinalRoom, completed, stopped
    }

    let epochID: UUID
    private let book: FieldBook
    private let projectID: UUID
    private let roomID: UUID
    @Published private(set) var captureView: RoomCaptureView?
    var arSession: ARSession? { session?.arSession }
    @Published private(set) var status = "Starter kamera …"
    @Published private(set) var normalTracking = false
    @Published private(set) var isSaving = false
    @Published private(set) var savedPhotos = 0
    @Published private(set) var surfaceCount = 0
    let liveParts: LivePartPreview
    private var session: RoomCaptureSession?
    @Published private(set) var phase: Phase = .scanning
    var ended: Bool { phase == .completed || phase == .stopped }
    var isFinishing: Bool { phase != .scanning && !ended }
    private var acceptingLiveUpdates: Bool { phase == .scanning || phase == .waitingForPhoto }
    private var polling: Task<Void, Never>?
    private var finishTimeout: Task<Void, Never>?
    private var finalRoomProcessing: Task<Void, Never>?
    private var pendingRoom: CapturedRoom?
    private var lastGeometry: RoomGeometry?
    private var restoredDepthConfiguration = false
    private var lastGeometrySave = Date.distantPast
    private var guidance = "Bevæg dig langsomt langs væggene."

    init(book: FieldBook, projectID: UUID, roomID: UUID, previewDefaults: UserDefaults = LivePartPreferences.store) {
        let epochID = UUID()
        self.epochID = epochID
        liveParts = LivePartPreview(defaults: previewDefaults,
                                    checklist: RoomScanChecklist(book: book, projectID: projectID, roomID: roomID, epochID: epochID))
        self.book = book
        self.projectID = projectID
        self.roomID = roomID
    }

    func start() async throws {
        guard phase == .scanning, session == nil, RoomScannerSheet.supported else { throw MotorError("Rumscanning kræver LiDAR.") }
        let cameraAllowed = await AVCaptureDevice.requestAccess(for: .video)
        try Task.checkCancellation()
        guard phase == .scanning, session == nil else { throw CancellationError() }
        guard cameraAllowed else {
            throw MotorError("Giv adgang til kameraet i Indstillinger, eller fortsæt med fotos og manuel registrering.")
        }
        // Register the coordinate system before a frame can refer to it, including scans with no surfaces yet.
        try persistGeometry([], stage: .live)
        let ar = ARSession()
        ar.delegate = self
        let tracking = ARWorldTrackingConfiguration()
        tracking.worldAlignment = .gravity
        tracking.frameSemantics.formUnion(Self.depthSemantics)
        ar.run(tracking)
        let view = RoomCaptureView(frame: .zero, arSession: ar)
        view.isModelEnabled = true
        guard let session = view.captureSession else {
            ar.pause()
            throw MotorError("Rumscanningens kameravisning kunne ikke åbnes.")
        }
        session.delegate = self
        self.session = session
        captureView = view
        var configuration = RoomCaptureSession.Configuration()
        configuration.isCoachingEnabled = true
        session.run(configuration: configuration)
        polling = Task { [weak self] in
            var nextTrackingCheck = -Double.infinity
            while !Task.isCancelled {
                guard self != nil else { return }
                let now = CACurrentMediaTime()
                if now >= nextTrackingCheck {
                    self?.updateTrackingAndGeometry()
                    nextTrackingCheck = now + 0.5
                }
                self?.updateLiveParts()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private static var depthSemantics: ARConfiguration.FrameSemantics {
        let both: ARConfiguration.FrameSemantics = [.sceneDepth, .smoothedSceneDepth]
        if ARWorldTrackingConfiguration.supportsFrameSemantics(both) { return both }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { return .sceneDepth }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) { return .smoothedSceneDepth }
        return []
    }

    private func restoreDepthIfNeeded(_ frame: ARFrame) {
        guard !restoredDepthConfiguration, frame.sceneDepth == nil, frame.smoothedSceneDepth == nil,
              let arSession, let current = arSession.configuration as? ARWorldTrackingConfiguration,
              !Self.depthSemantics.isEmpty, !current.frameSemantics.isSuperset(of: Self.depthSemantics),
              let updated = current.copy() as? ARWorldTrackingConfiguration else { return }
        // Keep RoomPlan's complete running configuration and world origin. Retry a dropped semantic once.
        restoredDepthConfiguration = true
        for extra in [Self.depthSemantics, .sceneDepth, .smoothedSceneDepth] {
            let combined = current.frameSemantics.union(extra)
            if combined != current.frameSemantics && ARWorldTrackingConfiguration.supportsFrameSemantics(combined) {
                updated.frameSemantics = combined
                arSession.run(updated, options: [])
                break
            }
        }
    }

    private func previewFrame(_ frame: ARFrame) -> LivePartFrame? {
        guard acceptingLiveUpdates, case .normal = frame.camera.trackingState,
              let captureView else { return nil }
        return ARPhotoFrame.preview(frame, in: captureView)
    }

    private func updateLiveParts() {
        guard liveParts.isVisible else { return }
        guard let frame = arSession?.currentFrame, let stamp = previewFrame(frame) else {
            liveParts.invalidate()
            return
        }
        let pixels = frame.capturedImage
        let scene = frame.sceneDepth, smoothed = frame.smoothedSceneDepth
        let surfaces = lastGeometry?.surfaces ?? []
        let evidence = ARPhotoFrame.calibration(frame, stamp: stamp, epochID: epochID)
        liveParts.refresh(stamp, pixels: pixels, calibration: {
            SpatialProjector(frame: evidence, depth: ARPhotoFrame.snapshotDepth(scene, smoothed).depth, surfaces: surfaces)
        }, currentFrame: { [weak self] in
            guard let self, let current = arSession?.currentFrame else { return nil }
            return previewFrame(current)
        })
    }

    private func updateTrackingAndGeometry() {
        guard acceptingLiveUpdates, let frame = arSession?.currentFrame else { return }
        guard case .normal = frame.camera.trackingState else {
            normalTracking = false
            if phase == .scanning { status = "Finder kamerastillingen. Bevæg telefonen langsomt." }
            return
        }
        normalTracking = true
        restoreDepthIfNeeded(frame)
        if phase == .scanning { status = guidance }
        if Date().timeIntervalSince(lastGeometrySave) >= 3 {
            do { try persistPendingGeometry() } catch { stop(reason: error.localizedDescription) }
        }
    }

    /// Reserve the shutter before starting the save, so finishing waits for this frame.
    func capture(_ frame: ARFrame?) throws -> Task<UUID, Error> {
        guard phase == .scanning, !isSaving, let frame, let stamp = previewFrame(frame),
              !stamp.visibleImageRect.isEmpty, book.motor != nil else {
            throw MotorError("Vent, til kameraet har fundet sin position.")
        }
        let photoID = UUID()
        try persistPendingGeometry()
        guard let geometry = lastGeometry else { throw MotorError("Scanningen mangler et koordinatsystem.") }
        let geometryPath = "spatial/\(roomID.uuidString)/\(epochID.uuidString)/\(photoID.uuidString).room.json"
        var evidence = ARPhotoFrame.calibration(frame, stamp: stamp, epochID: geometry.epochID, geometryPath: geometryPath)
        evidence.frameSemantics = arSession?.configuration?.frameSemantics.rawValue
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let geometrySidecar = try encoder.encode(geometry)
        isSaving = true
        return Task {
            try await savePhoto(frame, rotation: stamp.rotation, photoID: photoID, evidence: evidence,
                                geometrySidecar: geometrySidecar)
        }
    }

    private func savePhoto(_ frame: ARFrame, rotation: CameraImageRotation, photoID: UUID, evidence: FrameEvidence,
                           geometrySidecar: Data) async throws -> UUID {
        var saved = false
        defer {
            isSaving = false
            if phase == .waitingForPhoto {
                if saved {
                    beginFinalization()
                } else {
                    status = guidance
                    phase = .scanning
                }
            }
        }
        let photo = try await ARPhotoFrame.encode(frame, rotation: rotation, roomID: roomID, photoID: photoID,
                                                 source: PhotoCaptureMetadata.roomScanSource, evidence: evidence)
        try await book.ingest(photo.bytes, photoID: photo.id, projectID: projectID, roomID: roomID,
                              fileExtension: "jpg", metadata: photo.metadata, depthSidecar: photo.depthSidecar,
                              geometrySidecar: geometrySidecar)
        // The checklist observes the job and catalogue as analysis finishes.
        savedPhotos += 1
        saved = true
        return photoID
    }

}

/// Matching pixels, pose, intrinsics and reliable depth for either AR camera viewfinder.
enum ARPhotoFrame {
    private static let imageContext = CIContext(options: [.cacheIntermediates: false])

    @MainActor
    static func preview(_ frame: ARFrame, in view: UIView) -> LivePartFrame? {
        guard let geometry = CameraViewGeometry(view: view) else { return nil }
        let pose: simd_float4x4? = if case .normal = frame.camera.trackingState { frame.camera.transform } else { nil }
        let display = frame.displayTransform(for: geometry.interfaceOrientation, viewportSize: geometry.viewport)
        return LivePartFrame(timestamp: frame.timestamp, camera: pose, viewport: geometry.viewport,
                             displayTransform: display, rotation: geometry.rotation, pixels: frame.capturedImage)
    }

    static func calibration(_ frame: ARFrame, stamp: LivePartFrame, epochID: UUID, geometryPath: String? = nil) -> FrameEvidence {
        let camera = frame.camera, k = camera.intrinsics
        return FrameEvidence(epochID: epochID, frameTimestamp: frame.timestamp, cameraTransform: camera.transform.columnMajor,
                             intrinsics: (0..<3).flatMap { [k[$0].x, k[$0].y, k[$0].z] },
                             sensorWidth: Int(camera.imageResolution.width), sensorHeight: Int(camera.imageResolution.height),
                             sensorToUpright: stamp.rotation.rawValue, geometryPath: geometryPath,
                             visibleImageRect: stamp.visibleImageRect)
    }

    static func encode(_ frame: ARFrame, rotation: CameraImageRotation, roomID: UUID, photoID: UUID, source: String,
                       evidence: FrameEvidence?) async throws -> AcquiredPhoto {
        let context = imageContext
        return try await Task.detached(priority: .userInitiated) {
            let upright = rotation.uprightImage(frame.capturedImage)
                .settingProperties([kCGImagePropertyOrientation as String: CGImagePropertyOrientation.up.rawValue])
            guard let bytes = context.jpegRepresentation(of: upright, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                        options: [:]) else { throw MotorError("Kamerabilledet kunne ikke gemmes.") }
            let time = Date(timeIntervalSinceNow: frame.timestamp - ProcessInfo.processInfo.systemUptime)
            var metadata = PhotoCaptureMetadata(source: source, capturedAt: time)
            var depthSidecar: Data?
            if var evidence {
                let snapshot = snapshotDepth(frame.sceneDepth, frame.smoothedSceneDepth)
                evidence.depthStatus = snapshot.status
                if let depth = snapshot.depth {
                    depthSidecar = try JSONEncoder().encode(depth)
                    evidence.depthPath = evidence.depthPath(roomID: roomID, photoID: photoID)
                }
                metadata.spatial = try MotorPayload(schema: FrameEvidence.schema, value: evidence)
            }
            return AcquiredPhoto(id: photoID, bytes: bytes, metadata: metadata, depthSidecar: depthSidecar)
        }.value
    }

    static func snapshotDepth(_ scene: ARDepthData?, _ smoothed: ARDepthData?) -> (depth: KeyframeDepth?, status: String) {
        var status = "no-depth-frame"
        for (method, candidate) in [("scene-depth", scene), ("smoothed-scene-depth", smoothed)] {
            guard let candidate else { continue }
            if let depth = copyDepth(candidate, method: method) { return (depth, method) }
            status = "unsupported-buffers/\(CVPixelBufferGetPixelFormatType(candidate.depthMap))/\(candidate.confidenceMap.map(CVPixelBufferGetPixelFormatType) ?? 0)"
        }
        return (nil, status)
    }

    private static func copyDepth(_ data: ARDepthData, method: String) -> KeyframeDepth? {
        let map = data.depthMap
        let format = CVPixelBufferGetPixelFormatType(map)
        let wide = [kCVPixelFormatType_DepthFloat32, kCVPixelFormatType_OneComponent32Float].contains(format)
        let half = [kCVPixelFormatType_DepthFloat16, kCVPixelFormatType_OneComponent16Half].contains(format)
        guard wide || half, let confidence = data.confidenceMap,
              CVPixelBufferGetPixelFormatType(confidence) == kCVPixelFormatType_OneComponent8 else { return nil }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        let cw = CVPixelBufferGetWidth(confidence), ch = CVPixelBufferGetHeight(confidence)
        guard w > 0, h > 0, cw > 0, ch > 0, w * ch == cw * h,
              CVPixelBufferLockBaseAddress(map, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard CVPixelBufferLockBaseAddress(confidence, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(confidence, .readOnly) }
        guard let depthBase = CVPixelBufferGetBaseAddress(map), let confidenceBase = CVPixelBufferGetBaseAddress(confidence) else { return nil }
        var values = [UInt16](repeating: 0, count: w * h)
        for y in 0..<h {
            let row = depthBase.advanced(by: y * CVPixelBufferGetBytesPerRow(map))
            let confidenceY = (2 * y + 1) * ch / (2 * h)
            let quality = confidenceBase.advanced(by: confidenceY * CVPixelBufferGetBytesPerRow(confidence)).assumingMemoryBound(to: UInt8.self)
            for x in 0..<w where quality[(2 * x + 1) * cw / (2 * w)] == ARConfidenceLevel.high.rawValue {
                let z = wide ? row.assumingMemoryBound(to: Float.self)[x] : Float(Float16(bitPattern: row.assumingMemoryBound(to: UInt16.self)[x]))
                if z >= 0.15 && z <= 8 { values[y * w + x] = UInt16((z * 1000).rounded()).littleEndian }
            }
        }
        return KeyframeDepth(schema: "lidar-depth-mm/1", width: w, height: h, millimetersLE: values.withUnsafeBytes { Data($0) }, method: method)
    }
}

extension RoomScanner {
    func finish() {
        guard phase == .scanning, session != nil else { return }
        if isSaving {
            status = "Gemmer foto før afslutning …"
            phase = .waitingForPhoto
        } else {
            beginFinalization()
        }
    }

    private func beginFinalization() {
        guard let session else { return }
        status = "Gemmer rummets opmåling …"
        phase = .awaitingFinalRoom
        stopLiveUpdates()
        finishTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            self?.stop(reason: "Den endelige opmåling tog for lang tid.")
        }
        // Keep this session until its result has been stored or the attempt has ended.
        session.stop(pauseARSession: true)
    }

    func stop(reason: String? = nil, captureAlreadyStopped: Bool = false) {
        guard !ended else { return }
        releaseCapture(stopSession: acceptingLiveUpdates && !captureAlreadyStopped)
        var message = reason ?? "Scanningen er stoppet."
        do {
            try persistPendingGeometry()
        } catch {
            book.storageError = error.localizedDescription
            message += " De seneste flader kunne ikke gemmes."
        }
        // A stop ends the epoch even if the last live update was already saved at the shutter.
        if let lastGeometry, !lastGeometry.surfaces.isEmpty {
            do {
                try book.registerSavedOpenings(lastGeometry, projectID: projectID)
            } catch {
                book.storageError = error.localizedDescription
                message += " Døre og vinduer kunne ikke registreres."
            }
            if reason != nil { message += " De gemte flader ligger i rummet." }
        }
        pendingRoom = nil
        status = message
        phase = .stopped
    }

    private func stopLiveUpdates() {
        liveParts.invalidate()
        polling?.cancel()
        polling = nil
        normalTracking = false
    }

    private func releaseCapture(stopSession: Bool) {
        stopLiveUpdates()
        finishTimeout?.cancel()
        finishTimeout = nil
        finalRoomProcessing?.cancel()
        finalRoomProcessing = nil
        let capture = session
        session = nil
        capture?.delegate = nil
        capture?.arSession.delegate = nil
        if stopSession { capture?.stop(pauseARSession: true) }
        capture?.arSession.pause()
        captureView = nil
    }

    private func processFinalRoom(_ data: CapturedRoomData, session: RoomCaptureSession) {
        phase = .processingFinalRoom
        finalRoomProcessing = Task { [weak self, weak session] in
            let room: CapturedRoom
            do {
                room = try await RoomBuilder(options: []).capturedRoom(from: data)
            } catch {
                if !Task.isCancelled { self?.stop(reason: "Den endelige opmåling kunne ikke behandles.") }
                return
            }
            guard !Task.isCancelled, let self, let session, self.session === session,
                  phase == .processingFinalRoom else { return }
            let surfaces = Self.scanSurfaces(in: room)
            guard !surfaces.isEmpty else {
                stop(reason: "Den endelige opmåling gav ingen flader.")
                return
            }
            do {
                try persistGeometry(surfaces, stage: .final)
            } catch {
                book.storageError = error.localizedDescription
                stop(reason: "Den endelige opmåling kunne ikke gemmes.")
                return
            }
            pendingRoom = nil
            releaseCapture(stopSession: false)
            status = "Opmålingen er gemt."
            phase = .completed
        }
    }

    private static func scanSurfaces(in room: CapturedRoom) -> [ScanSurface] {
        let all = room.walls + room.doors + room.windows + room.openings + room.floors
        return all.map { surface in
            let category: String = switch surface.category {
            case .wall: "wall"; case .door: "door"; case .window: "window"; case .opening: "opening"; case .floor: "floor"
            @unknown default: "unknown"
            }
            let confidence: String = switch surface.confidence {
            case .high: "high"; case .medium: "medium"; case .low: "low"; @unknown default: "low"
            }
            return ScanSurface(id: surface.identifier, category: category, parentID: surface.parentIdentifier,
                               confidence: confidence, dimensionsMeters: surface.dimensions, transform: surface.transform.columnMajor,
                               isCurved: surface.curve != nil, polygon: surface.polygonCorners,
                               curve: surface.curve.map {
                                   ScanCurve(centerMeters: $0.center, radiusMeters: $0.radius,
                                             startRadians: $0.startAngle.converted(to: .radians).value,
                                             endRadians: $0.endAngle.converted(to: .radians).value)
                               })
        }
    }

    private func persistPendingGeometry() throws {
        guard let pendingRoom else { return }
        try persistGeometry(Self.scanSurfaces(in: pendingRoom), stage: .live)
        self.pendingRoom = nil
    }

    private func persistGeometry(_ surfaces: [ScanSurface], stage: RoomGeometry.Stage) throws {
        let geometry = RoomGeometry(schema: "roomplan-surfaces/1", epochID: epochID, roomID: roomID, updatedAt: Date(), surfaces: surfaces)
        try book.saveRoomGeometry(geometry, projectID: projectID, stage: stage, revertingTo: lastGeometry)
        lastGeometry = geometry
        surfaceCount = surfaces.count
        lastGeometrySave = Date()
    }

    nonisolated func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        Task { @MainActor in
            guard self.session === session, acceptingLiveUpdates,
                  !room.walls.isEmpty || !room.doors.isEmpty || !room.windows.isEmpty ||
                  !room.openings.isEmpty || !room.floors.isEmpty else { return }
            pendingRoom = room
        }
    }

    nonisolated func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        Task { @MainActor in
            guard self.session === session, acceptingLiveUpdates else { return }
            guidance = switch instruction {
            case .moveCloseToWall: "Gå tættere på væggen."
            case .moveAwayFromWall: "Træd lidt tilbage fra væggen."
            case .slowDown: "Bevæg telefonen langsommere."
            case .turnOnLight: "Tænd mere lys i rummet."
            case .lowTexture: "Ret kameraet mod tydelige kanter."
            case .normal: "Følg væggene med kameraet."
            @unknown default: "Bevæg dig langsomt langs væggene."
            }
        }
    }

    nonisolated func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        Task { @MainActor in
            guard self.session === session else { return }
            switch phase {
            case .awaitingFinalRoom:
                if let error {
                    stop(reason: Self.guidanceForFailure(error), captureAlreadyStopped: true)
                } else {
                    processFinalRoom(data, session: session)
                }
            case .scanning, .waitingForPhoto:
                stop(reason: error.map(Self.guidanceForFailure) ?? "Rumscanningen sluttede.", captureAlreadyStopped: true)
            case .processingFinalRoom, .completed, .stopped:
                break
            }
        }
    }
    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        Task { @MainActor in
            if arSession === session { stop(reason: "Scanningen blev afbrudt. Åbn rumscanningen igen for at fortsætte.") }
        }
    }
    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        Task { @MainActor in if arSession === session { stop(reason: Self.guidanceForFailure(error)) } }
    }

    private static func guidanceForFailure(_ error: Error) -> String {
        if let roomError = error as? RoomCaptureSession.CaptureError {
            switch roomError {
            case .deviceTooHot: return "Telefonen er for varm. Lad den køle af, eller fortsæt med fotos."
            case .exceedSceneSizeLimit: return "Området er for stort. Start en ny scanning af en mindre del af rummet."
            case .worldTrackingFailure: return "Kameraet mistede sin position. Ret det mod en oplyst væg med tydelige detaljer, og bevæg telefonen langsomt."
            default: break
            }
        }
        if (error as NSError).domain == ARError.errorDomain {
            return "Kameraet mistede sin position. Ret det mod en oplyst væg med tydelige detaljer, og bevæg telefonen langsomt."
        }
        return "Rumscanningen blev afbrudt. Prøv igen, eller fortsæt med fotos fra rummet."
    }
}

private struct RoomScannerScreen: View {
    @StateObject private var scanner: RoomScanner
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var failure: String?
    let restart: () -> Void

    init(book: FieldBook, projectID: UUID, roomID: UUID, restart: @escaping () -> Void) {
        self.restart = restart
        _scanner = StateObject(wrappedValue: RoomScanner(book: book, projectID: projectID, roomID: roomID))
    }

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Color.black
                if let view = scanner.captureView {
                    RoomCameraPreview(view: view)
                        .overlay { PartOverlayView(view: scanner.liveParts.overlay).allowsHitTesting(false) }
                }
            }
            Text(scanner.phase == .scanning ? failure ?? scanner.status : scanner.status)
                .multilineTextAlignment(.center)
            if scanner.ended, let failure {
                Text(failure).multilineTextAlignment(.center)
            }
            LivePartControls(preview: scanner.liveParts, savedPhotos: scanner.savedPhotos,
                             surfaceCount: scanner.surfaceCount, ended: scanner.ended || scanner.isFinishing)
                .padding(.horizontal)
            if !scanner.ended, !scanner.isFinishing, let checklist = scanner.liveParts.checklist {
                RoomScanChecklistButton(checklist: checklist, setMissingOnly: scanner.liveParts.setMissingOnly,
                                        setDocumented: scanner.liveParts.setDocumented)
            }
            if scanner.phase != .completed {
                HStack {
                    if scanner.captureView == nil {
                        Button("Tilbage til rummet") { scanner.stop(); dismiss() }.disabled(scanner.isSaving)
                    } else {
                        Button("Afslut scanning", action: scanner.finish).disabled(scanner.isFinishing)
                    }
                    if scanner.ended {
                        Button("Start scanning igen", action: restart).buttonStyle(.borderedProminent)
                            .disabled(scanner.isSaving)
                    } else {
                        Button(scanner.isSaving ? "Gemmer …" : "Tag billede") {
                            do {
                                let shutter = try scanner.capture(scanner.arSession?.currentFrame)
                                failure = nil
                                Task {
                                    do { _ = try await shutter.value }
                                    catch { failure = error.localizedDescription }
                                }
                            } catch {
                                failure = error.localizedDescription
                            }
                        }.buttonStyle(.borderedProminent)
                            .disabled(!scanner.normalTracking || scanner.isSaving || scanner.isFinishing)
                    }
                }.padding(.bottom)
            }
        }
        .background(.black).foregroundStyle(.white)
        .onChange(of: scanner.phase) { _, phase in
            if phase == .completed { dismiss() }
        }
        .onChange(of: scanner.liveParts.checklist?.catalogueVersion, initial: true) {
            scanner.liveParts.refreshDocumentation()
        }
        .task {
            do { try await scanner.start() }
            catch is CancellationError {}
            catch {
                scanner.stop(reason: error.localizedDescription)
                if !RoomScannerSheet.canOpen { dismiss() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                scanner.stop()
                dismiss()
            }
        }
        .onDisappear { scanner.stop() }
    }
}

private struct PartOverlayView: UIViewRepresentable {
    let view: LivePartOverlay
    func makeUIView(context: Context) -> LivePartOverlay { view }
    func updateUIView(_ uiView: LivePartOverlay, context: Context) {}
}

/// RoomPlan draws its live measured outlines and model over the same camera used for keyframes.
private struct RoomCameraPreview: UIViewRepresentable {
    let view: RoomCaptureView
    func makeUIView(context: Context) -> RoomCaptureView { view }
    func updateUIView(_ uiView: RoomCaptureView, context: Context) {}
}
#endif
