import SwiftUI
import AVFoundation
#if !targetEnvironment(simulator)
import ARKit
import CoreImage
import RoomPlan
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
    let epochID = UUID()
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
    @Published private(set) var ended = false
    private var polling: Task<Void, Never>?
    private var latestRoom: CapturedRoom?
    private var lastGeometry: RoomGeometry?
    private var restoredDepthConfiguration = false
    private var geometryChanged = false
    private var lastGeometrySave = Date.distantPast
    private var guidance = "Bevæg dig langsomt langs væggene."

    init(book: FieldBook, projectID: UUID, roomID: UUID, previewDefaults: UserDefaults = .standard) {
        liveParts = LivePartPreview(defaults: previewDefaults)
        self.book = book
        self.projectID = projectID
        self.roomID = roomID
    }

    func start() async throws {
        guard !ended, session == nil, RoomScannerSheet.supported else { throw MotorError("Rumscanning kræver LiDAR.") }
        let cameraAllowed = await AVCaptureDevice.requestAccess(for: .video)
        try Task.checkCancellation()
        guard !ended else { throw CancellationError() }
        guard cameraAllowed else {
            throw MotorError("Giv adgang til kameraet i Indstillinger, eller fortsæt med fotos og manuel registrering.")
        }
        // Register the coordinate system before a frame can refer to it, including scans with no surfaces yet.
        try persistGeometry()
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
        guard !ended, case .normal = frame.camera.trackingState, let size = captureView?.bounds.size,
              size.width > 0, size.height > 0 else { return nil }
        return LivePartFrame(timestamp: frame.timestamp, camera: frame.camera.transform, viewport: size,
                             displayTransform: frame.displayTransform(for: .portrait, viewportSize: size))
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
        let evidence = Self.calibration(frame, epochID: epochID, geometryPath: "", visibleRect: stamp.visibleImageRect)
        liveParts.refresh(stamp, analyze: {
            try await PhotoAnalysis.shared.liveSegments(pixels) {
                SpatialProjector(frame: evidence, depth: Self.snapshotDepth(scene, smoothed).depth, surfaces: surfaces)
            }
        }, currentFrame: { [weak self] in
            guard let self, let current = arSession?.currentFrame else { return nil }
            return previewFrame(current)
        })
    }

    private func updateTrackingAndGeometry() {
        guard !ended, let frame = arSession?.currentFrame else { return }
        guard case .normal = frame.camera.trackingState else {
            normalTracking = false
            status = "Finder kamerastillingen. Bevæg telefonen langsomt."
            return
        }
        normalTracking = true
        restoreDepthIfNeeded(frame)
        status = guidance
        if geometryChanged && Date().timeIntervalSince(lastGeometrySave) >= 3 {
            do { try persistGeometry() } catch { stop(reason: error.localizedDescription) }
        }
    }

    /// Save the frame selected when the registrant pressed the shutter.
    func capture(_ frame: ARFrame?) async throws -> UUID {
        guard !ended, !isSaving, let frame,
              case .normal = frame.camera.trackingState, let motor = book.motor else {
            throw MotorError("Vent, til kameraet har fundet sin position.")
        }
        isSaving = true
        defer { isSaving = false }
        let photoID = UUID()
        if geometryChanged { try persistGeometry() }
        guard let geometry = lastGeometry else { throw MotorError("Scanningen mangler et koordinatsystem.") }
        let folder = "spatial/\(roomID.uuidString)/\(epochID.uuidString)"
        let semantics = arSession?.configuration?.frameSemantics.rawValue
        let evidence = try await Self.encode(frame, folder: folder, geometry: geometry, photoID: photoID, semantics: semantics,
                                             visibleRect: previewFrame(frame)?.visibleImageRect)
        guard book.room(projectID, roomID) != nil else { throw FieldBookItem.missing }
        for (path, data) in evidence.sidecars { try motor.writeSpatialData(data, at: path) }
        try await book.ingest(evidence.bytes, photoID: photoID, projectID: projectID, roomID: roomID,
                              fileExtension: "jpg", metadata: evidence.metadata)
        savedPhotos += 1
        return photoID
    }

    private static let imageContext = CIContext(options: [.cacheIntermediates: false])

    private nonisolated static func calibration(_ frame: ARFrame, epochID: UUID, geometryPath: String,
                                                 visibleRect: CGRect?) -> FrameEvidence {
        let camera = frame.camera, k = camera.intrinsics
        return FrameEvidence(epochID: epochID, frameTimestamp: frame.timestamp, cameraTransform: camera.transform.columnMajor,
                             intrinsics: (0..<3).flatMap { [k[$0].x, k[$0].y, k[$0].z] },
                             sensorWidth: Int(camera.imageResolution.width), sensorHeight: Int(camera.imageResolution.height),
                             sensorToUpright: CGImagePropertyOrientation.right.rawValue, geometryPath: geometryPath,
                             visibleImageRect: visibleRect)
    }

    private static func encode(_ frame: ARFrame, folder: String, geometry: RoomGeometry, photoID: UUID,
                               semantics: UInt?, visibleRect: CGRect?)
        async throws -> (bytes: Data, metadata: PhotoCaptureMetadata, sidecars: [String: Data]) {
        let context = imageContext
        return try await Task.detached(priority: .userInitiated) {
            // The iPhone UI is portrait locked; the rear AR camera supplies landscape sensor pixels.
            let rotation = CGImagePropertyOrientation.right
            let upright = CIImage(cvPixelBuffer: frame.capturedImage).oriented(rotation)
                .settingProperties([kCGImagePropertyOrientation as String: CGImagePropertyOrientation.up.rawValue])
            guard let bytes = context.jpegRepresentation(of: upright, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                        options: [:]) else { throw MotorError("Kamerabilledet kunne ikke gemmes.") }
            let snapshotPath = folder + "/" + photoID.uuidString + ".room.json"
            var sidecars = [snapshotPath: try JSONEncoder().encode(geometry)]
            var evidence = calibration(frame, epochID: geometry.epochID, geometryPath: snapshotPath, visibleRect: visibleRect)
            evidence.frameSemantics = semantics
            let snapshot = snapshotDepth(frame.sceneDepth, frame.smoothedSceneDepth)
            evidence.depthStatus = snapshot.status
            if let depth = snapshot.depth {
                let path = folder + "/" + photoID.uuidString + ".depth.json"
                sidecars[path] = try JSONEncoder().encode(depth)
                evidence.depthPath = path
            }
            let time = Date(timeIntervalSinceNow: frame.timestamp - ProcessInfo.processInfo.systemUptime)
            return (bytes, PhotoCaptureMetadata(source: "Rumscanning", capturedAt: time,
                                                spatial: try MotorPayload(schema: FrameEvidence.schema, value: evidence)), sidecars)
        }.value
    }

    private nonisolated static func snapshotDepth(_ scene: ARDepthData?, _ smoothed: ARDepthData?) -> (depth: KeyframeDepth?, status: String) {
        var status = "no-depth-frame"
        for (method, candidate) in [("scene-depth", scene), ("smoothed-scene-depth", smoothed)] {
            guard let candidate else { continue }
            if let depth = copyDepth(candidate, method: method) { return (depth, method) }
            status = "unsupported-buffers/\(CVPixelBufferGetPixelFormatType(candidate.depthMap))/\(candidate.confidenceMap.map(CVPixelBufferGetPixelFormatType) ?? 0)"
        }
        return (nil, status)
    }

    private nonisolated static func copyDepth(_ data: ARDepthData, method: String) -> KeyframeDepth? {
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

    func stop(reason: String? = nil) {
        guard !ended else { return }
        ended = true
        liveParts.invalidate()
        polling?.cancel()
        polling = nil
        session?.stop(pauseARSession: true)
        arSession?.pause()
        captureView = nil
        session = nil
        normalTracking = false
        status = reason ?? "Scanningen er stoppet."
        if geometryChanged {
            do { try persistGeometry() } catch { status = error.localizedDescription; book.storageError = status }
        }
    }

    private func persistGeometry() throws {
        let surfaces: [ScanSurface]
        if let room = latestRoom {
            let all = room.walls + room.doors + room.windows + room.openings + room.floors
            surfaces = all.map { surface in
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
        } else { surfaces = [] }
        let geometry = RoomGeometry(schema: "roomplan-surfaces/1", epochID: epochID, roomID: roomID, updatedAt: Date(), surfaces: surfaces)
        try book.saveRoomGeometry(geometry, projectID: projectID)
        lastGeometry = geometry
        geometryChanged = false
        surfaceCount = surfaces.count
        lastGeometrySave = Date()
    }

    nonisolated func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        Task { @MainActor in
            guard self.session === session, !ended else { return }
            latestRoom = room
            geometryChanged = true
        }
    }

    nonisolated func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        Task { @MainActor in
            guard self.session === session else { return }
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
            stop(reason: error.map(Self.guidanceForFailure) ?? "Rumscanningen sluttede.")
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
                        .overlay(alignment: .topTrailing) { LiveFindingsButton(preview: scanner.liveParts).padding(8) }
                }
            }
            Text(scanner.ended ? scanner.status : failure ?? scanner.status).multilineTextAlignment(.center)
            LivePartControls(preview: scanner.liveParts, savedPhotos: scanner.savedPhotos,
                             surfaceCount: scanner.surfaceCount, ended: scanner.ended)
                .padding(.horizontal)
            HStack {
                Button(scanner.ended ? "Tilbage til rummet" : "Afslut scanning") { scanner.stop(); dismiss() }
                if scanner.ended {
                    Button("Start scanning igen", action: restart).buttonStyle(.borderedProminent)
                } else {
                    Button(scanner.isSaving ? "Gemmer …" : "Tag billede") {
                        Task { [frame = scanner.arSession?.currentFrame] in
                            do { _ = try await scanner.capture(frame); failure = nil }
                            catch { failure = error.localizedDescription }
                        }
                    }.buttonStyle(.borderedProminent).disabled(!scanner.normalTracking || scanner.isSaving)
                }
            }.padding(.bottom)
        }
        .background(.black).foregroundStyle(.white)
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
