import AVFoundation
import CoreImage
import simd
import SwiftUI
import UIKit
import XCTest
@testable import UNBUILT

@MainActor
final class LivePartPreviewTests: XCTestCase {
    private func settings() throws -> UserDefaults {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    private func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition())
    }

    // Replays landscape sensor storage, including the same camera-buffer entry point used by RoomPlan.
    func testRealCameraBufferRendersDanishInstanceMasks() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg"))
        let original = try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage)
        let sensor = CIImage(cgImage: original).oriented(.left)
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(nil, original.height, original.width, kCVPixelFormatType_32BGRA,
                                         [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        XCTAssertEqual(status, kCVReturnSuccess)
        let pixels = try XCTUnwrap(buffer)
        CIContext().render(sensor, to: pixels)

        // Aspect fill deliberately crops the ceiling and floor of the portrait fixture.
        let size = CGSize(width: 350, height: 484)
        let scale = size.width / CGFloat(original.width)
        let height = CGFloat(original.height) * scale
        let crop = (height - size.height) / 2
        let display = CGAffineTransform(a: 0, b: height / size.height, c: -1, d: 0, tx: 1, ty: -crop / size.height)
        let stamp = LivePartFrame(timestamp: 10, camera: matrix_identity_float4x4, viewport: size, displayTransform: display)
        let preview = LivePartPreview(defaults: try settings(), now: { 10.1 })
        preview.overlay.frame = CGRect(origin: .zero, size: size)
        var predictions: [LivePartSegment]?
        preview.refresh(stamp, analyze: {
            let segments = try await PhotoAnalysis.shared.liveSegments(pixels)
            predictions = segments
            return segments
        }, currentFrame: { stamp })
        try await waitUntil(timeout: 45) { predictions != nil }
        let radiators = try XCTUnwrap(predictions).filter { $0.detection.name == "Radiator" }
        for center in [CGPoint(x: 0.35, y: 0.62), CGPoint(x: 0.76, y: 0.62)] {
            let part = try XCTUnwrap(radiators.first { $0.detection.box.contains(center) })
            let mask = try XCTUnwrap(part.mask)
            XCTAssertTrue(mask.contains(center))
            XCTAssertFalse(mask.contains(CGPoint(x: center.x, y: 0.40)))
            // At least one sampled point inside each detector box is actual background.
            let box = part.detection.box
            let hasCutout = (0..<20).contains { x in
                (0..<20).contains { y in
                    let point = CGPoint(x: box.minX + (CGFloat(x) + 0.5) * box.width / 20,
                                        y: box.minY + (CGFloat(y) + 0.5) * box.height / 20)
                    return !mask.contains(point)
                }
            }
            XCTAssertTrue(hasCutout)
            let viewPoint = center.applying(stamp.uprightToView)
            XCTAssertEqual(viewPoint.x, center.x * size.width, accuracy: 0.01)
            XCTAssertEqual(viewPoint.y, center.y * height - crop, accuracy: 0.01)
        }
        XCTAssertTrue(try XCTUnwrap(predictions).contains { $0.detection.name == "Dør" && $0.mask != nil })
        try await waitUntil { preview.overlay.isAccessibilityElement }
        XCTAssertTrue(try XCTUnwrap(preview.overlay.accessibilityValue).contains("Radiator (2)"))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let cameraRect = CGRect(x: 0, y: -crop, width: size.width, height: height)
        let camera = renderer.image { _ in UIImage(cgImage: original).draw(in: cameraRect) }
        let replay = renderer.image { context in
            camera.draw(at: .zero)
            preview.overlay.layer.render(in: context.cgContext)
        }
        func pixel(_ image: UIImage, _ upright: CGPoint) throws -> [UInt8] {
            let point = upright.applying(stamp.uprightToView)
            let rect = CGRect(x: floor(point.x), y: floor(point.y), width: 1, height: 1)
            let sample = try XCTUnwrap(image.cgImage?.cropping(to: rect))
            var bytes = [UInt8](repeating: 0, count: 4)
            try bytes.withUnsafeMutableBytes { destination in
                let rgb = try XCTUnwrap(CGContext(data: destination.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                  bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                rgb.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return bytes
        }
        let radiator = CGPoint(x: 0.35, y: 0.62), wall = CGPoint(x: 0.35, y: 0.40)
        XCTAssertGreaterThan(Int(try pixel(replay, radiator)[1]), Int(try pixel(camera, radiator)[1]) + 8)
        XCTAssertEqual(try pixel(replay, wall), try pixel(camera, wall))
        let proof = XCTAttachment(image: replay)
        proof.name = "Live billedforslag – musiklokale"
        proof.lifetime = .keepAlways
        add(proof)
    }

    func testCounterAndSwitchFitNarrowViewportAtLargeTextSizes() throws {
        let preview = LivePartPreview(defaults: try settings())
        let controls = LivePartControls(preview: preview, savedPhotos: 24, surfaceCount: 52, ended: false)
        let proposal = CGSize(width: 288, height: 500)
        let normal = UIHostingController(rootView: controls.environment(\.dynamicTypeSize, .large))
            .sizeThatFits(in: proposal)
        let large = UIHostingController(rootView: controls.environment(\.dynamicTypeSize, .accessibility3))
            .sizeThatFits(in: proposal)
        XCTAssertLessThanOrEqual(normal.width, proposal.width)
        XCTAssertLessThanOrEqual(large.width, proposal.width)
        XCTAssertGreaterThan(large.height, normal.height + 16)
        XCTAssertLessThan(large.height, proposal.height)
    }

    func testSingleFlightVisibilityPersistenceAndStaleResults() async throws {
        let defaults = try settings()
        var time: TimeInterval = 10
        let preview = LivePartPreview(defaults: defaults, now: { time })
        let size = CGSize(width: 320, height: 480)
        let upright = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1, ty: 0)
        func frame(_ pose: simd_float4x4 = matrix_identity_float4x4) -> LivePartFrame {
            LivePartFrame(timestamp: time, camera: pose, viewport: size, displayTransform: upright)
        }
        let part = Detection(index: 0, label: "radiator", confidence: 0.9, box: CGRect(x: 0.2, y: 0.4, width: 0.5, height: 0.3))
        let result = [LivePartSegment(detection: part, mask: nil)]
        var continuation: CheckedContinuation<[LivePartSegment], Never>?
        var calls = 0
        var current = frame()
        func request() {
            preview.refresh(current, analyze: {
                calls += 1
                return await withCheckedContinuation { continuation = $0 }
            }, currentFrame: { current })
        }
        XCTAssertTrue(preview.isVisible)
        request()
        try await waitUntil { continuation != nil }
        time += 0.3
        current = frame()
        request()
        XCTAssertEqual(calls, 1)
        preview.setVisible(false)
        XCTAssertFalse(LivePartPreview(defaults: defaults).isVisible)
        request()
        XCTAssertEqual(calls, 1)
        preview.setVisible(true)
        continuation?.resume(returning: result)
        continuation = nil
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertFalse(preview.overlay.isAccessibilityElement, "Skjul/vis må ikke genoplive et tidligere svar.")

        request()
        try await waitUntil { continuation != nil }
        let turned = simd_float4x4(simd_quatf(angle: 0.3, axis: SIMD3(0, 0, 1)))
        time += 0.3
        current = frame(turned)
        // The latest pose at completion includes roll, even before the next polling tick.
        continuation?.resume(returning: result)
        continuation = nil
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertFalse(preview.overlay.isAccessibilityElement)

        request()
        try await waitUntil { continuation != nil }
        continuation?.resume(returning: result)
        continuation = nil
        try await waitUntil { preview.overlay.isAccessibilityElement }
        var moved = turned
        moved.columns.3.x += 0.25
        time += 0.3
        current = frame(moved)
        request()
        XCTAssertFalse(preview.overlay.isAccessibilityElement, "En vist maske skal fjernes efter kamerabevægelse.")
        try await waitUntil { continuation != nil }
        preview.invalidate() // Stop, afbrudt tracking eller baggrund.
        continuation?.resume(returning: result)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertFalse(preview.overlay.isAccessibilityElement)
        XCTAssertFalse(current.stillMatches(current, now: time + 1))
        let resized = LivePartFrame(timestamp: time, camera: moved, viewport: CGSize(width: 200, height: 480), displayTransform: upright)
        XCTAssertFalse(current.stillMatches(resized, now: time))
    }
}

/// A simulator has no rear sensor. Substitute only the device: the controller, video delegate,
/// image rotation, detector, overlay, shutter and saved-original analysis all run normally.
private final class ReplayPhotoCamera: PhotoCameraDevice {
    let session = AVCaptureSession()
    let output = AVCaptureVideoDataOutput()
    lazy var connection = AVCaptureConnection(inputPorts: [], output: output)
    let original: Data
    let videoAvailable: Bool
    let delaysPhoto: Bool
    private let lock = NSLock()
    private var receiver: PhotoCameraFrames?
    private var sample: CMSampleBuffer?
    private var shots = 0
    private var pendingDelivery: ((Result<Data, Error>) -> Void)?

    init(original: Data, videoAvailable: Bool = true, delaysPhoto: Bool = false) {
        self.original = original
        self.videoAvailable = videoAvailable
        self.delaysPhoto = delaysPhoto
    }
    var receivedFrames: Bool { lock.withLock { receiver != nil } }
    var captures: Int { lock.withLock { shots } }

    func start(roomSuggestions: Bool) throws -> Bool { roomSuggestions && videoAvailable }
    func deliverFrames(to receiver: PhotoCameraFrames?) { lock.withLock { self.receiver = receiver } }

    func point(at sample: CMSampleBuffer?) { lock.withLock { self.sample = sample } }

    func replay() async throws {
        while !Task.isCancelled {
            let (destination, sample) = lock.withLock { (receiver, sample) }
            if let destination, let sample { destination.captureOutput(output, didOutput: sample, from: connection) }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    func capture(_ completion: @escaping (Result<Data, Error>) -> Void) {
        lock.withLock {
            shots += 1
            if delaysPhoto { pendingDelivery = completion }
        }
        if !delaysPhoto { completion(.success(original)) }
    }

    func deliverPendingPhoto(_ result: Result<Data, Error>) {
        let completion = lock.withLock {
            defer { pendingDelivery = nil }
            return pendingDelivery
        }
        completion?(result)
    }
}

@MainActor
final class PhotoViewfinderTests: XCTestCase {
    private func sample(_ upright: CGImage) throws -> CMSampleBuffer {
        let image = CIImage(cgImage: upright).oriented(.left)
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, upright.height, upright.width, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer), kCVReturnSuccess)
        let pixels = try XCTUnwrap(buffer)
        CIContext().render(image, to: pixels, bounds: image.extent, colorSpace: CGColorSpaceCreateDeviceRGB())
        var description: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels,
                                                                     formatDescriptionOut: &description), noErr)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixels,
                                                                 formatDescription: try XCTUnwrap(description),
                                                                 sampleTiming: &timing, sampleBufferOut: &sample), noErr)
        return try XCTUnwrap(sample)
    }

    private func waitFor(_ condition: () -> Bool, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line) async throws {
        let end = CACurrentMediaTime() + timeout
        while !condition() && CACurrentMediaTime() < end { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    private func open(_ controller: CameraController) throws -> (UIWindow, UIButton) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        let shutter = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIButton }.first { $0.currentTitle == "Tag foto" })
        return (window, shutter)
    }

    func testRoomCameraLabelsBeforeShutterThenPersistsOnlyTheCapturedOriginal() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let book = FieldBook(demoOnly: true)
        let projectID = try XCTUnwrap(book.projects.last?.id), roomID = try XCTUnwrap(book.startRoom(projectID))
        let motor = try XCTUnwrap(book.motor)
        let roomImage = try XCTUnwrap(UIImage(contentsOfFile: XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg")).path))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let blank = UIGraphicsImageRenderer(size: roomImage.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: roomImage.size))
        }
        let sceneSample = try sample(XCTUnwrap(roomImage.cgImage))
        let blankSample = try sample(XCTUnwrap(blank.cgImage))
        let original = try XCTUnwrap(blank.jpegData(compressionQuality: 1))
        let camera = ReplayPhotoCamera(original: original), live = LivePartPreview(defaults: defaults)
        let photoID = UUID()
        var delivered: [Data] = []
        var ingestion: Task<Void, Error>?
        let controller = CameraController(camera: camera, liveParts: live) { result in
            guard let bytes = try? result?.get() else { return }
            delivered.append(bytes)
            ingestion = Task {
                try await book.ingest(bytes, photoID: photoID, projectID: projectID, roomID: roomID,
                                      metadata: PhotoCaptureMetadata(source: "Kamera"))
            }
        }
        let (window, shutter) = try open(controller)
        defer { window.isHidden = true }
        try await waitFor { camera.receivedFrames && shutter.isEnabled }
        let imageView = UIImageView(image: roomImage)
        imageView.frame = controller.view.bounds
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        controller.view.insertSubview(imageView, belowSubview: live.overlay)
        let size = controller.view.bounds.size
        func snapshot() -> UIImage {
            UIGraphicsImageRenderer(size: size, format: format).image { context in
                controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
            }
        }
        let before = snapshot()
        camera.point(at: sceneSample)
        let start = CACurrentMediaTime()
        let stream = Task { try await camera.replay() }
        defer { stream.cancel() }
        func hasRadiator() -> Bool { live.overlay.accessibilityValue?.contains("Radiator") == true }
        try await waitFor(hasRadiator, timeout: 45)
        let latency = CACurrentMediaTime() - start
        let screenshot = snapshot()
        let shown = try XCTUnwrap(live.displayed)
        let scale = max(size.width / roomImage.size.width, size.height / roomImage.size.height)
        let expected = CGPoint(x: size.width / 2 + (0.35 - 0.5) * roomImage.size.width * scale,
                               y: size.height / 2 + (0.62 - 0.5) * roomImage.size.height * scale)
        let actual = CGPoint(x: 0.35, y: 0.62).applying(shown.uprightToView)
        XCTAssertEqual(actual.x, expected.x, accuracy: 1)
        XCTAssertEqual(actual.y, expected.y, accuracy: 1)
        func green(_ image: UIImage, _ point: CGPoint) throws -> UInt8 {
            let rect = CGRect(x: floor(point.x), y: floor(point.y), width: 1, height: 1)
            let pixel = try XCTUnwrap(image.cgImage?.cropping(to: rect))
            var bytes = [UInt8](repeating: 0, count: 4)
            try bytes.withUnsafeMutableBytes { destination in
                let rgb = try XCTUnwrap(CGContext(data: destination.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                  bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                rgb.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return bytes[1]
        }
        XCTAssertGreaterThan(Int(try green(screenshot, expected)), Int(try green(before, expected)) + 8)
        let wall = CGPoint(x: 0.35, y: 0.40).applying(shown.uprightToView)
        XCTAssertEqual(try green(screenshot, wall), try green(before, wall))
        let proof = XCTAttachment(image: screenshot)
        proof.name = "Tag foto – musiklokale før udløser"
        proof.lifetime = .keepAlways
        add(proof)
        let beforeShutter = live.overlay.accessibilityValue ?? ""
        XCTAssertEqual(camera.captures, 0)
        XCTAssertTrue(try motor.jobs(roomID: roomID).isEmpty)
        XCTAssertTrue(try motor.observations(roomID: roomID).isEmpty)
        XCTAssertTrue(try XCTUnwrap(book.room(projectID, roomID)).parts.isEmpty)

        imageView.image = blank
        camera.point(at: blankSample)
        try await waitFor { !hasRadiator() }
        let warmStart = CACurrentMediaTime()
        imageView.image = roomImage
        camera.point(at: sceneSample)
        try await waitFor(hasRadiator)
        let warmLatency = CACurrentMediaTime() - warmStart
        camera.point(at: nil)
        try await waitFor { live.displayed == nil && !live.overlay.isAccessibilityElement }
        imageView.image = roomImage
        camera.point(at: sceneSample)
        try await waitFor(hasRadiator)
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        try await waitFor { !camera.receivedFrames && !shutter.isEnabled && live.displayed == nil }
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        try await waitFor(hasRadiator)
        let toggle = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIStackView }.first?.arrangedSubviews.last as? UISwitch)
        toggle.setOn(false, animated: false)
        toggle.sendActions(for: .valueChanged)
        XCTAssertFalse(LivePartPreview(defaults: defaults).isVisible)
        XCTAssertFalse(live.overlay.isAccessibilityElement)
        try await waitFor { !camera.receivedFrames }

        shutter.sendActions(for: .touchUpInside)
        shutter.sendActions(for: .touchUpInside)
        try await waitFor { !delivered.isEmpty }
        XCTAssertEqual(camera.captures, 1)
        XCTAssertEqual(delivered, [original])
        try await XCTUnwrap(ingestion).value
        let jobs = try motor.jobs(roomID: roomID)
        XCTAssertEqual(jobs.count, 1)
        let job = try XCTUnwrap(jobs.first)
        XCTAssertEqual(job.photo.id, photoID)
        XCTAssertEqual(job.task, PhotoAnalysis.detectionTask.task)
        XCTAssertEqual(job.state, .done)
        XCTAssertEqual(try Data(contentsOf: motor.assetURL(for: job.photo.assetPath)), original)
        let observations = try motor.observations(roomID: roomID)
        XCTAssertEqual(observations.count, 1)
        XCTAssertTrue(try XCTUnwrap(observations.first).result.decode([Detection].self).isEmpty)
        XCTAssertTrue(try XCTUnwrap(book.room(projectID, roomID)).parts.isEmpty)
        #if targetEnvironment(simulator)
        let platform = "iPhone-simulator"
        #else
        let platform = "iPhone"
        #endif
        let timing = String(format: "Kamerareplay på %@ (%@), %.0f × %.0f pt. Første tags efter %.2f s, varmt motivskift efter %.2f s. %@. Før udløser: 0 job. Efter udløser: 1 original, 1 afsluttet analyse og 0 detektioner på det hvide foto.",
                            UIDevice.current.name, platform, size.width, size.height, latency, warmLatency, beforeShutter)
        let report = XCTAttachment(string: timing)
        report.name = "Søgertid og original"
        report.lifetime = .keepAlways
        add(report)
        print(timing)
    }

    func testSlowFirstPredictionNeedsARecentFrameOfTheSameScene() {
        let viewport = CGSize(width: 402, height: 874)
        let imageRect = CGRect(x: -127, y: 0, width: 656, height: 874)
        func frame(_ time: TimeInterval, _ light: UInt8) -> LivePartFrame {
            LivePartFrame(timestamp: time, luminance: Array(repeating: light, count: 192), viewport: viewport, portraitImageRect: imageRect)
        }
        let first = frame(10, 90)
        XCTAssertTrue(first.stillMatches(frame(14, 92), now: 14.1))
        XCTAssertFalse(first.stillMatches(frame(14, 155), now: 14.1))
        XCTAssertFalse(first.stillMatches(frame(14, 90), now: 15))
    }

    func testNewRoomCameraClosesOnCancelOrInterruptionAndStaysClosed() async throws {
        let interruptions: [Notification.Name?] = [nil, UIApplication.willResignActiveNotification,
                                                  AVCaptureSession.wasInterruptedNotification]
        for interruption in interruptions {
            let camera = ReplayPhotoCamera(original: Data()), live = LivePartPreview()
            var closes = 0
            let controller = CameraController(camera: camera, liveParts: live, closeOnInterruption: true) { result in
                XCTAssertNil(result)
                closes += 1
            }
            let (window, shutter) = try open(controller)
            defer { window.isHidden = true }
            try await waitFor { shutter.isEnabled }
            if let interruption {
                NotificationCenter.default.post(name: interruption, object: camera.session)
            } else {
                let cancel = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIButton }.first { $0.currentTitle == "Annuller" })
                cancel.sendActions(for: .touchUpInside)
            }
            try await waitFor { closes == 1 && !shutter.isEnabled }
            NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
            shutter.sendActions(for: .touchUpInside)
            XCTAssertFalse(shutter.isEnabled)
            XCTAssertEqual(camera.captures, 0)
            XCTAssertEqual(closes, 1)
        }
    }

    func testInterruptionAfterShutterWaitsForFinalPhotoResult() async throws {
        let original = Data([1, 2, 3])
        for fails in [false, true] {
            let camera = ReplayPhotoCamera(original: original, delaysPhoto: true)
            var finishes = 0
            let controller = CameraController(camera: camera, liveParts: LivePartPreview(), closeOnInterruption: true) { result in
                finishes += 1
                switch result {
                case .success(let bytes):
                    XCTAssertFalse(fails)
                    XCTAssertEqual(bytes, original)
                case .failure(let error):
                    XCTAssertTrue(fails)
                    XCTAssertEqual(error.localizedDescription, "Kamera afbrudt")
                case nil: XCTFail("Et udløst foto skal aflevere original eller kamerafejl.")
                }
            }
            let (window, shutter) = try open(controller)
            defer { window.isHidden = true }
            try await waitFor { shutter.isEnabled }
            shutter.sendActions(for: .touchUpInside)
            try await waitFor { camera.captures == 1 }
            NotificationCenter.default.post(name: AVCaptureSession.wasInterruptedNotification, object: camera.session)
            let preview = try XCTUnwrap(controller.view.layer.sublayers?.compactMap { $0 as? AVCaptureVideoPreviewLayer }.first)
            try await waitFor { preview.isHidden }
            XCTAssertEqual(finishes, 0)
            NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
            XCTAssertFalse(shutter.isEnabled)
            camera.deliverPendingPhoto(fails ? .failure(MotorError("Kamera afbrudt")) : .success(original))
            try await waitFor { finishes == 1 }
            XCTAssertEqual(camera.captures, 1)
        }
    }

    func testShutterWithoutVideoFramesStillDeliversMusicRoomForAnalysis() async throws {
        let original = try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg")))
        let camera = ReplayPhotoCamera(original: original, videoAvailable: false)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let live = LivePartPreview(defaults: defaults)
        var delivered: Data?
        let controller = CameraController(camera: camera, liveParts: live) { result in delivered = try? result?.get() }
        let (window, shutter) = try open(controller)
        defer { window.isHidden = true }
        try await waitFor { shutter.isEnabled }
        XCTAssertNil(live.displayed)
        XCTAssertFalse(camera.receivedFrames)
        XCTAssertTrue(LivePartPreview(defaults: defaults).isVisible)
        let row = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIStackView }.first)
        XCTAssertEqual((row.arrangedSubviews.first as? UILabel)?.text, "Billedforslag er ikke tilgængelige")
        XCTAssertTrue(try XCTUnwrap(row.arrangedSubviews.last as? UISwitch).isHidden)
        shutter.sendActions(for: .touchUpInside)
        try await waitFor { delivered != nil }
        XCTAssertEqual(camera.captures, 1)
        XCTAssertEqual(delivered, original)
        let book = FieldBook(demoOnly: true), id = UUID()
        let projectID = try XCTUnwrap(book.projects.last?.id), roomID = try XCTUnwrap(book.startRoom(projectID))
        try await book.ingest(try XCTUnwrap(delivered), photoID: id, projectID: projectID, roomID: roomID,
                              metadata: PhotoCaptureMetadata(source: "Kamera"))
        let parts = try XCTUnwrap(book.room(projectID, roomID)).parts
        XCTAssertEqual(parts.filter { $0.detection?.detection.name == "Radiator" }.count, 2)
        XCTAssertTrue(parts.allSatisfy { $0.detection?.photoID == id })
        XCTAssertEqual(book.photoJobs[roomID]?.count, 1)
    }
}
