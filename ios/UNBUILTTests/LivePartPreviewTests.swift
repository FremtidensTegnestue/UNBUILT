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
        for name in ["Dør", "Stol"] {
            XCTAssertTrue(try XCTUnwrap(predictions).contains { $0.detection.name == name && $0.mask != nil })
        }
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

    func testCrowdedCameraAndTrackedRoomListIncludesUncaptionedVisibleBoxes() async throws {
        let viewport = CGSize(width: 350, height: 484)
        let crop = CGAffineTransform(a: 1.5, b: 0, c: 0, d: 1, tx: -0.25, ty: 0)
        let rotation = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1, ty: 0)
        let viewportRect = CGRect(origin: .zero, size: viewport)
        let photoFrame = LivePartFrame(timestamp: 1, luminance: [10], viewport: viewport,
                                       imageRect: CGRect(x: -87.5, y: 0, width: 525, height: viewport.height))
        let roomFrame = LivePartFrame(timestamp: 1, camera: matrix_identity_float4x4, viewport: viewport,
                                      displayTransform: rotation.concatenating(crop))
        func part(_ index: Int, _ label: String, _ box: CGRect) -> LivePartSegment {
            LivePartSegment(detection: Detection(index: index, label: label, confidence: 0.9, box: box), mask: nil)
        }
        let parts = (0..<14).map { index in
            part(index, "chair", CGRect(x: 0.20 + 0.14 * Double(index % 4), y: 0.18 * Double(index / 4),
                                        width: 0.10, height: 0.12))
        } + [part(14, "oven", CGRect(x: 0.7, y: 0.70, width: 0.09, height: 0.12)),
             part(15, "light switch", CGRect(x: 0.47, y: 0.80, width: 0.002, height: 0.005)),
             part(16, "toilet", CGRect(x: 0.02, y: 0.60, width: 0.03, height: 0.12))]
        for frame in [photoFrame, roomFrame] {
            var time = 1.0
            let preview = LivePartPreview(defaults: try settings(), now: { time })
            preview.overlay.frame = viewportRect
            preview.refresh(frame, analyze: { parts }, currentFrame: { frame })
            try await waitUntil { preview.overflow != nil }
            let snapshot = try XCTUnwrap(preview.overflow)
            XCTAssertEqual(snapshot.count, 16)
            XCTAssertEqual(snapshot.names, ["Lyskontakt", "Ovn", "Stol (14)"])
            XCTAssertEqual(preview.overlay.accessibilityValue, "Stol (6)")
            time += 1
            preview.refresh(frame, analyze: { parts }, currentFrame: { frame })
            XCTAssertNil(preview.overflow)
            XCTAssertFalse(preview.overlay.isAccessibilityElement)
            XCTAssertEqual(snapshot.count, 16)
            preview.setVisible(false)
            preview.refresh(frame, analyze: { XCTFail("Hidden preview ran inference"); return parts }, currentFrame: { frame })
            XCTAssertNil(preview.overflow)
        }
        let sparse = LivePartOverlay()
        XCTAssertNil(sparse.show([parts[0]], frame: roomFrame))

        var time = 1.0
        let camera = LivePartPreview(defaults: try settings(), now: { time })
        camera.refresh(photoFrame, analyze: { [parts[0]] }, currentFrame: { photoFrame })
        try await waitUntil { camera.overlay.accessibilityValue == "Stol" }
        camera.avoidCameraControls([CGRect(x: 0, y: 0, width: 120, height: 10)])
        XCTAssertEqual(camera.overlay.accessibilityValue, "Stol") // Alternate placement.
        camera.avoidCameraControls([CGRect(x: 0, y: 0, width: 120, height: 90)])
        XCTAssertFalse(camera.overlay.isAccessibilityElement)
        XCTAssertEqual(camera.overflow?.names, ["Stol"])
        time += 1
        camera.avoidCameraControls([])
        XCTAssertNil(camera.overflow)
        XCTAssertNil(camera.displayed)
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

    func testOppositeLandscapeRotationClearsOverlayAndRejectsLateInference() async throws {
        let viewport = CGSize(width: 600, height: 400)
        var time: TimeInterval = 10
        let preview = LivePartPreview(defaults: try settings(), now: { time })
        let detection = Detection(index: 0, label: "radiator", confidence: 0.9,
                                  box: CGRect(x: 0.15, y: 0.25, width: 0.16, height: 0.25))
        let parts = [LivePartSegment(detection: detection, mask: nil)]
        func frame(_ rotation: CameraImageRotation) -> LivePartFrame {
            LivePartFrame(timestamp: time, camera: matrix_identity_float4x4, viewport: viewport,
                          displayTransform: rotation.uprightToSensor.inverted(), rotation: rotation)
        }

        var current = frame(.landscapeRight)
        preview.refresh(current, analyze: { parts }, currentFrame: { current })
        try await waitUntil { preview.displayed != nil }
        time += 0.3
        current = frame(.landscapeRight)
        var pending: CheckedContinuation<[LivePartSegment], Never>?
        preview.refresh(current, analyze: {
            await withCheckedContinuation { pending = $0 }
        }, currentFrame: { current })
        try await waitUntil { pending != nil }
        let previous = current
        current = frame(.landscapeLeft)
        // Opposite landscape orientations have identical viewport and crop geometry.
        XCTAssertEqual(previous.uprightToView, current.uprightToView)
        XCTAssertFalse(previous.stillMatches(current, now: time))
        preview.refresh(current, analyze: { parts }, currentFrame: { current })
        XCTAssertNil(preview.displayed)
        pending?.resume(returning: parts)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertNil(preview.displayed)

        time += 0.3
        current = frame(.landscapeLeft)
        preview.refresh(current, analyze: { parts }, currentFrame: { current })
        try await waitUntil { preview.displayed?.rotation == .landscapeLeft }
    }
}

extension LivePartPreviewTests {
    func testSpecialistKeepsFastMeasurementsAndRejectsLateSceneAndVisibilityReplies() async throws {
        var time: TimeInterval = 10
        let live = LivePartPreview(defaults: try settings(), now: { time })
        let size = CGSize(width: 350, height: 484)
        var pose = matrix_identity_float4x4
        var hasCurrent = true
        func stamp() -> LivePartFrame {
            LivePartFrame(timestamp: time, camera: pose, viewport: size,
                          displayTransform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1, ty: 0))
        }
        let radiator = LivePartSegment(detection: Detection(index: 0, label: "radiator", confidence: 0.9,
            box: CGRect(x: 0.05, y: 0.15, width: 0.45, height: 0.3)), mask: nil,
            radiatorReading: .estimate(RadiatorFrontEstimate(widthCM: 65, heightCM: 76, depthMethod: "scene-depth")))
        let handle = Detection(index: 300, label: "door handle", confidence: 0.8,
                               box: CGRect(x: 0.68, y: 0.60, width: 0.18, height: 0.15))
        var slow: CheckedContinuation<[Detection], Error>?
        var primaryCalls = 0, specialistCalls = 0
        var failPrimary = false
        func tick(_ delta: Double) async throws {
            time += delta
            live.refresh(stamp(), analyze: {
                primaryCalls += 1
                if failPrimary { throw MotorError("Primærmodel utilgængelig") }
                return [radiator]
            }, supplement: {
                specialistCalls += 1
                return try await withCheckedThrowingContinuation { slow = $0 }
            }, currentFrame: { hasCurrent ? stamp() : nil })
            await Task.yield()
        }
        func has(_ caption: String) -> Bool { live.overlay.accessibilityValue?.contains(caption) == true }
        let measure = radiator.caption
        try await tick(0)
        try await waitUntil { has(measure) }
        XCTAssertEqual(specialistCalls, 0)
        try await tick(0.35)
        try await waitUntil { slow != nil }
        // A cold specialist spans several AR expiry intervals. Fast results must continue.
        for _ in 0..<8 { try await tick(0.3); XCTAssertTrue(has(measure)) }
        XCTAssertEqual(specialistCalls, 1)
        XCTAssertGreaterThan(primaryCalls, 3)
        slow?.resume(throwing: MotorError("Midlertidig fejl"))
        slow = nil
        try await tick(0.3)
        XCTAssertTrue(has(measure))
        for _ in 0..<8 { try await tick(0.3) }
        try await waitUntil { slow != nil }
        hasCurrent = false
        slow?.resume(returning: [handle])
        slow = nil
        try await Task.sleep(for: .milliseconds(10))
        hasCurrent = true
        XCTAssertFalse(has("Dørgreb"))
        for _ in 0..<8 { try await tick(0.3) }
        try await waitUntil { slow != nil }
        slow?.resume(returning: [handle, handle])
        slow = nil
        try await waitUntil { has("Dørgreb") && has(measure) }
        let settledCalls = specialistCalls
        for _ in 0..<20 {
            try await tick(0.3)
            XCTAssertTrue(has("Dørgreb") && has(measure))
            XCTAssertFalse(has("Dørgreb (2)"))
        }
        XCTAssertEqual(specialistCalls, settledCalls)

        // Many little moves eventually leave the original field of view.
        for _ in 0..<4 { pose.columns.3.x += 0.035; try await tick(0.1) }
        XCTAssertFalse(has("Dørgreb"))
        try await tick(0.4)
        try await waitUntil { slow != nil }
        pose.columns.3.x += 0.3
        try await tick(0.1)
        slow?.resume(returning: [handle])
        slow = nil
        try await tick(0.1)
        XCTAssertFalse(has("Dørgreb"))

        try await tick(0.4)
        try await waitUntil { slow != nil }
        live.setVisible(false)
        live.setVisible(true)
        slow?.resume(returning: [handle])
        slow = nil
        try await Task.sleep(for: .milliseconds(10))
        XCTAssertNil(live.displayed)
        failPrimary = true
        try await tick(0.1)
        try await tick(0.4)
        try await waitUntil { slow != nil }
        slow?.resume(returning: [handle])
        slow = nil
        try await waitUntil { has("Dørgreb") }
        XCTAssertFalse(has(measure))
        failPrimary = false
        try await tick(0.4)
        try await waitUntil { has("Dørgreb") && has(measure) }
        live.invalidate()
        XCTAssertNil(live.overlay.accessibilityValue)
    }
}

/// Use one preview and one catalogue for the entire turn away and back.
extension LivePartPreviewTests {
    private struct Keyframe {
        let original: Data
        let evidence: FrameEvidence
        let depth: KeyframeDepth?
        var photoID = UUID()
    }

    func testScanChecklistKeepsTwoRadiatorsSeparateAfterShutterAndRevisit() async throws {
        let book = FieldBook(demoOnly: true)
        let motor = try XCTUnwrap(book.motor)
        let pid = try XCTUnwrap(book.projects.last?.id), rid = try XCTUnwrap(book.startRoom(pid))
        let epoch = UUID()
        var wallPose = matrix_identity_float4x4
        wallPose.columns.3.z = -2.12
        let wall = ScanSurface(id: UUID(), category: "wall", parentID: nil, confidence: "high",
                               dimensionsMeters: SIMD3(5, 5, 0), transform: wallPose.columnMajor, isCurved: false)
        let geometry = RoomGeometry(schema: "roomplan-surfaces/1", epochID: epoch, roomID: rid,
                                    updatedAt: Date(), surfaces: [wall])
        try book.saveRoomGeometry(geometry, projectID: pid)
        let url = try XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg"))
        let photo = try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage)
        let full = CGRect(x: 0, y: 0, width: photo.width, height: photo.height)
        let left = CGRect(x: 126, y: 450, width: 104, height: 139)
        let right = CGRect(x: 324, y: 450, width: 110, height: 139)
        let folder = "spatial/\(rid.uuidString)/\(epoch.uuidString)"

        func keyframe(_ crop: CGRect, _ time: TimeInterval, away: Bool = false) throws -> Keyframe {
            let image = try XCTUnwrap(photo.cropping(to: crop))
            let bytes = try XCTUnwrap(UIImage(cgImage: image).jpegData(compressionQuality: 0.96))
            let focal: Float = 400
            var pose = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(0, 0, 1)))
            if away {
                pose = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3(0, 1, 0))) * pose
            } else {
                pose.columns.3.x = 2 * Float(crop.midX - full.midX) / focal
                pose.columns.3.y = -2 * Float(crop.midY - full.midY) / focal
            }
            let w = image.height / 4, h = image.width / 4
            var samples = [UInt16](repeating: 0, count: w * h)
            for y in 0..<h {
                for x in 0..<w {
                    let p = CGPoint(x: crop.maxX - (CGFloat(y) + 0.5) * 4, y: crop.minY + (CGFloat(x) + 0.5) * 4)
                    if left.contains(p) || right.contains(p) { samples[y * w + x] = UInt16(2000).littleEndian }
                }
            }
            let id = UUID()
            let depth = KeyframeDepth(schema: "lidar-depth-mm/1", width: w, height: h,
                                      millimetersLE: samples.withUnsafeBytes { Data($0) }, method: "scene-depth")
            let stamp = FrameEvidence(epochID: epoch, frameTimestamp: time, cameraTransform: pose.columnMajor,
                                      intrinsics: [focal, 0, 0, 0, focal, 0, Float(image.height) / 2, Float(image.width) / 2, 1],
                                      sensorWidth: image.height, sensorHeight: image.width, sensorToUpright: 6,
                                      geometryPath: folder + "/\(id.uuidString).room.json",
                                      depthPath: folder + "/\(id.uuidString).depth.json")
            return Keyframe(original: bytes, evidence: stamp, depth: away ? nil : depth, photoID: id)
        }

        let checklist = RoomScanChecklist(book: book, projectID: pid, roomID: rid, epochID: epoch)
        var time: TimeInterval = 0
        let preview = LivePartPreview(defaults: try settings(), now: { time }, checklist: checklist)
        let context = CIContext()
        func replay(_ sample: Keyframe) async throws -> (String, UIImage, [RadiatorFrontReading]) {
            time = sample.evidence.frameTimestamp
            return try await replayPreview(sample, on: preview, using: context, surfaces: geometry.surfaces)
        }
        func assertJobs(_ ids: [UUID]) throws {
            let jobs = try motor.jobs(roomID: rid)
            XCTAssertEqual(jobs.map(\.photo.id), ids)
            XCTAssertTrue(jobs.allSatisfy { $0.state == .done })
        }

        let (first, _, _) = try await replay(keyframe(full, 0))
        XCTAssertTrue(first.contains("Mangler foto"), first)
        XCTAssertEqual(checklist.progressLabel, "0 af 2 fundne dele dokumenteret")
        XCTAssertEqual(checklist.physicalItems.map(\.name), ["Radiator", "Radiator"])
        let provisionalIDs = checklist.physicalItems.map(\.id)
        XCTAssertEqual(Set(provisionalIDs).count, 2)
        try assertJobs([])
        // Frame the left radiator with surrounding wall, above the floor trim.
        let shutter = try keyframe(CGRect(x: 108, y: 302, width: 151, height: 312), 1)
        try motor.writeSpatial(geometry, at: XCTUnwrap(shutter.evidence.geometryPath))
        try motor.writeSpatial(XCTUnwrap(shutter.depth), at: XCTUnwrap(shutter.evidence.depthPath))
        let metadata = PhotoCaptureMetadata(source: "Rumscanning",
                                            spatial: try MotorPayload(schema: FrameEvidence.schema, value: shutter.evidence))
        try await book.ingest(shutter.original, photoID: shutter.photoID, projectID: pid, roomID: rid, metadata: metadata)
        let capturedVersion = checklist.catalogueVersion
        try await book.resumePhotos()
        XCTAssertNotEqual(checklist.catalogueVersion, capturedVersion)
        preview.refreshDocumentation()
        let saved = try XCTUnwrap(checklist.physicalItems.first { $0.partID != nil })
        XCTAssertEqual(checklist.physicalItems.count, 2, "\(checklist.physicalItems)")
        XCTAssertEqual(checklist.physicalItems.filter { $0.partID == nil }.count, 1)
        XCTAssertEqual(saved.name, "Radiator")
        XCTAssertEqual(saved.status, .readyToMark)
        XCTAssertEqual(saved.action, "Markér dokumenteret")
        XCTAssertTrue(preview.setDocumented(saved))
        XCTAssertEqual(checklist.progressLabel, "1 af 2 fundne dele dokumenteret")

        let (away, _, _) = try await replay(keyframe(CGRect(x: 222, y: 0, width: 272, height: 408), 4, away: true))
        XCTAssertFalse(away.contains("Radiator"), away)
        XCTAssertEqual(checklist.physicalItems.count, 2)
        try assertJobs([shutter.photoID])
        let (back, camera, _) = try await replay(keyframe(CGRect(x: 12, y: 10, width: 482, height: 812), 8))
        let documented = try XCTUnwrap(checklist.physicalItems.first { $0.status == .documented })
        XCTAssertEqual(saved.partID, documented.partID)
        XCTAssertTrue(back.contains(documented.accessibilityLabel), back)
        let missing = try XCTUnwrap(checklist.physicalItems.first { $0.status == .missingPhoto })
        XCTAssertTrue(provisionalIDs.contains(missing.id))
        XCTAssertTrue(back.contains(missing.accessibilityLabel), back)
        XCTAssertEqual(checklist.progressLabel, "1 af 2 fundne dele dokumenteret")
        try assertJobs([shutter.photoID])

        let overlay = XCTAttachment(image: camera)
        overlay.name = "Tjekliste i søgeren – to radiatorer ved genbesøg"
        overlay.lifetime = .keepAlways
        add(overlay)
        try await attachScanChecklist(checklist, preview: preview)

        preview.setMissingOnly(true)
        XCTAssertFalse(checklist.visiblePhysicalItems.contains(documented))
        XCTAssertFalse(preview.overlay.accessibilityValue?.contains(documented.accessibilityLabel) == true)
        XCTAssertTrue(preview.overlay.accessibilityValue?.contains(missing.accessibilityLabel) == true)
        preview.setVisible(false)
        XCTAssertNil(preview.overlay.accessibilityValue)
        XCTAssertEqual(checklist.physicalItems.count, 2)
        preview.setMissingOnly(false)
        XCTAssertEqual(documented.action, "Fjern markering")
        XCTAssertTrue(preview.setDocumented(documented))
        XCTAssertEqual(checklist.physicalItems.first { $0.partID == saved.partID }?.status, .readyToMark)
        XCTAssertEqual(checklist.progressLabel, "0 af 2 fundne dele dokumenteret")
        let job = try XCTUnwrap(motor.jobs(roomID: rid).first)
        XCTAssertEqual(try Data(contentsOf: motor.assetURL(for: job.photo.assetPath)), shutter.original)
        try assertJobs([shutter.photoID])
    }

    private func attachScanChecklist(_ checklist: RoomScanChecklist, preview: LivePartPreview) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let view = RoomScanChecklistSheet(checklist: checklist, setMissingOnly: preview.setMissingOnly,
                                          setDocumented: preview.setDocumented)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(200))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Tjekliste – dokumenteret og mangler foto"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testScanChecklistNeverBorrowsStatusFromAmbiguousOrOtherEpochDetections() async throws {
        let book = FieldBook(demoOnly: true), epoch = UUID(), wall = UUID()
        let motor = try XCTUnwrap(book.motor)
        let pid = try XCTUnwrap(book.projects.last?.id), rid = try XCTUnwrap(book.startRoom(pid))
        let photoID = UUID()
        let original = try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg")))
        func radiator(_ index: Int, x: Float, epoch: UUID) -> Detection {
            Detection(index: index, label: "radiator", confidence: 0.95,
                      box: CGRect(x: 0.1 + Double(index) * 0.4, y: 0.4, width: 0.28, height: 0.27),
                      spatial: SpatialLocation(epochID: epoch, worldMeters: SIMD3(x, 0.4, -2),
                                               method: "scene-depth", wallID: wall))
        }
        let boxes = [radiator(0, x: 0, epoch: epoch), radiator(1, x: 0.26, epoch: epoch)]
        try motor.captureOriginal(original, photoID: photoID, roomID: rid, fileExtension: "jpg",
                                  contentType: "public.jpeg", tasks: [PhotoAnalysis.detectionTask])
        let job = try XCTUnwrap(motor.claim(task: PhotoAnalysis.detectionTask.task))
        try motor.complete(job, result: MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: boxes))
        let reloaded = FieldBook(openMotor: { motor }, legacyDefaults: nil)
        let room = try XCTUnwrap(reloaded.room(pid, rid))
        XCTAssertEqual(room.parts.count, 2)
        let checklist = RoomScanChecklist(book: reloaded, projectID: pid, roomID: rid, epochID: epoch)
        var time: TimeInterval = 0
        let preview = LivePartPreview(defaults: try settings(), now: { time }, checklist: checklist)
        let viewport = CGSize(width: 350, height: 460)
        preview.overlay.frame.size = viewport
        preview.refreshDocumentation()
        let first = try XCTUnwrap(checklist.physicalItems.first { $0.id == room.parts.first?.id })
        XCTAssertTrue(preview.setDocumented(first))

        for detection in [radiator(0, x: 0.13, epoch: epoch), radiator(0, x: 0, epoch: UUID())] {
            time += 4
            let frame = LivePartFrame(timestamp: time, camera: matrix_identity_float4x4, viewport: viewport,
                                      displayTransform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1, ty: 0))
            preview.refresh(frame, analyze: { [LivePartSegment(detection: detection, mask: nil)] }, currentFrame: { frame })
            try await waitUntil { preview.displayed?.timestamp == frame.timestamp }
            XCTAssertEqual(checklist.item(for: detection)?.status, .missingPhoto)
            XCTAssertNil(checklist.item(for: detection)?.partID)
            XCTAssertFalse(preview.overlay.accessibilityValue?.contains("Dokumenteret") == true)
            XCTAssertEqual(checklist.unlocatedItems.count, 1)
            XCTAssertEqual(checklist.progressLabel, "1 af 2 fundne dele dokumenteret")
        }
        XCTAssertEqual(try motor.jobs(roomID: rid).map(\.photo.id), [photoID])
    }

    func testRadiatorReappearsAndKeepsItsCatalogueIDInOneRoomScan() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg"))
        let photo = try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage)
        let epoch = UUID(), roomID = UUID()
        var wallPose = matrix_identity_float4x4
        wallPose.columns.3.z = -2.12
        let wall = ScanSurface(id: UUID(), category: "wall", parentID: nil, confidence: "high",
                               dimensionsMeters: SIMD3(5, 3, 0), transform: wallPose.columnMajor, isCurved: false)
        let geometry = RoomGeometry(schema: "roomplan-surfaces/1", epochID: epoch, roomID: roomID,
                                    updatedAt: Date(), surfaces: [wall])
        let folder = "spatial/\(roomID.uuidString)/\(epoch.uuidString)"
        let origins = [CGPoint(x: 0, y: 272), CGPoint(x: 222, y: 0), CGPoint(x: 16, y: 268)]
        let radiator = CGRect(x: 126, y: 450, width: 104, height: 139)
        let frames = try origins.enumerated().map { index, origin -> Keyframe in
            let crop = CGRect(origin: origin, size: CGSize(width: 272, height: 408))
            let image = try XCTUnwrap(photo.cropping(to: crop))
            let bytes = try XCTUnwrap(UIImage(cgImage: image).jpegData(compressionQuality: 0.96))
            let focal: Float = 400
            var pose = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(0, 0, 1)))
            if index == 1 {
                pose = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3(0, 1, 0))) * pose
            } else {
                // Translating the view of a 2 m plane accounts for the shift between the two crops.
                pose.columns.3.x = 2 * Float(origin.x - origins[0].x) / focal
                pose.columns.3.y = -2 * Float(origin.y - origins[0].y) / focal
            }
            // Only the visible radiator face has synthetic optical-axis depth. Other pixels are unknown.
            let w = image.height / 4, h = image.width / 4
            var samples = [UInt16](repeating: 0, count: w * h)
            for y in 0..<h {
                for x in 0..<w {
                    let p = CGPoint(x: crop.maxX - (CGFloat(y) + 0.5) * 4, y: crop.minY + (CGFloat(x) + 0.5) * 4)
                    if radiator.contains(p) { samples[y * w + x] = UInt16(2000).littleEndian }
                }
            }
            let depth = KeyframeDepth(schema: "lidar-depth-mm/1", width: w, height: h,
                                      millimetersLE: samples.withUnsafeBytes { Data($0) })
            let photoID = UUID()
            let frame = FrameEvidence(epochID: epoch, frameTimestamp: Double(index * 4), cameraTransform: pose.columnMajor,
                                      intrinsics: [focal, 0, 0, 0, focal, 0, Float(image.height) / 2, Float(image.width) / 2, 1],
                                      sensorWidth: image.height, sensorHeight: image.width, sensorToUpright: 6,
                                      geometryPath: folder + "/\(photoID.uuidString).room.json",
                                      depthPath: folder + "/\(photoID.uuidString).depth.json")
            return Keyframe(original: bytes, evidence: frame, depth: depth, photoID: photoID)
        }
        try await checkRevisit(frames, geometry: geometry, caption: "Udsnit af musiklokalet · syntetiske kamerastillinger og dybdemålinger",
                               knownFront: SIMD2(52, 70))
    }

    func testRoomCameraSavesOneMeasuredOriginalWithoutRoomPlan() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func open() -> FieldBook { FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil) }
        let url = try XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg"))
        let photo = try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage)
        let crop = CGRect(x: 0, y: 272, width: 272, height: 408)
        let image = try XCTUnwrap(photo.cropping(to: crop))
        let bytes = try XCTUnwrap(UIImage(cgImage: image).jpegData(compressionQuality: 0.96))
        let radiator = CGRect(x: 126, y: 450, width: 104, height: 139)
        let w = image.height / 4, h = image.width / 4
        let samples = (0..<(w * h)).map { i -> UInt16 in
            let p = CGPoint(x: crop.maxX - (CGFloat(i / w) + 0.5) * 4, y: crop.minY + (CGFloat(i % w) + 0.5) * 4)
            return radiator.contains(p) ? UInt16(2000).littleEndian : 0
        }
        let depth = KeyframeDepth(schema: "lidar-depth-mm/1", width: w, height: h,
                                  millimetersLE: samples.withUnsafeBytes { Data($0) }, method: "scene-depth")
        let pose = simd_float4x4(simd_quatf(angle: -.pi / 2, axis: SIMD3(0, 0, 1)))
        let photoID = UUID(), epoch = UUID()
        let projectID: UUID, roomID: UUID, depthPath: String
        let full = CGRect(x: 0.02, y: 0, width: 0.96, height: 1)

        func frame(epochID: UUID, visible: CGRect) -> FrameEvidence {
            FrameEvidence(epochID: epochID, frameTimestamp: 12, cameraTransform: pose.columnMajor,
                          intrinsics: [400, 0, 0, 0, 400, 0, Float(image.height) / 2, Float(image.width) / 2, 1],
                          sensorWidth: image.height, sensorHeight: image.width, sensorToUpright: 6, geometryPath: nil,
                          visibleImageRect: visible)
        }
        func ingest(_ frame: FrameEvidence, depth: KeyframeDepth?, photoID: UUID,
                    book: FieldBook, projectID: UUID, roomID: UUID) async throws {
            let metadata = PhotoCaptureMetadata(source: PhotoCaptureMetadata.cameraSource,
                                                spatial: try MotorPayload(schema: FrameEvidence.schema, value: frame))
            let sidecar = try depth.map { try JSONEncoder().encode($0) }
            try await book.ingest(bytes, photoID: photoID, projectID: projectID, roomID: roomID,
                                  metadata: metadata, depthSidecar: sidecar)
            try await book.resumePhotos()
        }
        do {
            let book = open()
            let pid = try XCTUnwrap(book.projects.last?.id), rid = try XCTUnwrap(book.startRoom(pid))
            projectID = pid
            roomID = rid
            let motor = try XCTUnwrap(book.motor)
            var evidence = frame(epochID: epoch, visible: full)
            depthPath = evidence.depthPath(roomID: rid, photoID: photoID)
            evidence.depthPath = depthPath
            evidence.depthStatus = "scene-depth"
            let preview = LivePartPreview(defaults: try settings(), now: { evidence.frameTimestamp })
            let (labels, _, readings) = try await replayPreview(
                Keyframe(original: bytes, evidence: evidence, depth: depth), on: preview, using: CIContext(), surfaces: [])
            guard case .estimate(let reading) = readings.first else { return XCTFail(labels) }
            XCTAssertTrue(labels.contains("ca."), labels)
            XCTAssertEqual(reading.widthCM, 52, accuracy: 5)
            XCTAssertEqual(reading.heightCM, 70, accuracy: 5)
            XCTAssertTrue(try motor.jobs(roomID: rid).isEmpty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: try motor.spatialURL(for: depthPath).path))
            try await ingest(evidence, depth: depth, photoID: photoID, book: book, projectID: pid, roomID: rid)
        }

        let reopened = open()
        XCTAssertNil(reopened.storageError)
        let room = try XCTUnwrap(reopened.room(projectID, roomID))
        XCTAssertTrue(room.geometry?.isEmpty ?? true)
        let motor = try XCTUnwrap(reopened.motor)
        let jobs = try motor.jobs(roomID: roomID)
        XCTAssertEqual(jobs.map(\.photo.id), [photoID])
        let job = try XCTUnwrap(jobs.first)
        XCTAssertEqual(job.state, .done, job.error ?? "")
        let originalURL = try motor.assetURL(for: job.photo.assetPath)
        XCTAssertEqual(try Data(contentsOf: originalURL), bytes)
        let projection = try XCTUnwrap(motor.projector(for: job.photo))
        XCTAssertNil(projection.frame.geometryPath)
        XCTAssertEqual(projection.frame.depthStatus, "scene-depth")
        XCTAssertEqual(projection.frame.depthPath, depthPath)
        XCTAssertTrue(projection.surfaces.isEmpty)
        XCTAssertEqual(projection.depth?.millimetersLE, depth.millimetersLE)
        let part = try XCTUnwrap(room.parts.first { $0.kind == "Radiator" })
        let reference = try XCTUnwrap(part.detection)
        let estimate = try XCTUnwrap(reference.detection.lidarFrontEstimate)
        XCTAssertEqual(reference.photoID, photoID)
        XCTAssertEqual(estimate.widthCM, 52, accuracy: 5)
        XCTAssertEqual(estimate.heightCM, 70, accuracy: 5)
        XCTAssertEqual(estimate.depthMethod, "scene-depth")
        XCTAssertEqual(part.widthStatus, "estimated")
        XCTAssertTrue(reopened.updateRoom(projectID, roomID) { room in
            room.changeSource(part.id) { $0.width = 54; $0.widthSource = "Målt med målebånd" }
        })
        let measured = try XCTUnwrap(reopened.room(projectID, roomID)?.allSources.first { $0.id == part.id })
        XCTAssertEqual(measured.widthStatus, "measured")
        XCTAssertEqual(measured.detection?.detection.lidarFrontEstimate, estimate)
        try checkFrontExport(motor, projectID: projectID, roomID: roomID, canonicalID: part.id, sources: [measured])
        try reopened.delete(.photo(projectID, roomID, photoID))
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: try motor.spatialURL(for: depthPath).path))
        XCTAssertTrue(try motor.jobs(roomID: roomID).isEmpty)
        let retained = try XCTUnwrap(reopened.room(projectID, roomID)?.allSources.first { $0.id == part.id })
        XCTAssertNil(retained.detection)
        XCTAssertEqual(retained.width, 54)
        XCTAssertEqual(retained.widthStatus, "measured")

        for clipped in [false, true] {
            let id = UUID()
            var evidence = frame(epochID: UUID(), visible: clipped ? CGRect(x: 0.25, y: 0, width: 0.5, height: 1) : full)
            evidence.depthStatus = clipped ? "scene-depth" : "no-depth-frame"
            if clipped { evidence.depthPath = evidence.depthPath(roomID: roomID, photoID: id) }
            try await ingest(evidence, depth: clipped ? depth : nil, photoID: id, book: reopened,
                             projectID: projectID, roomID: roomID)
            let fallback = try XCTUnwrap(reopened.photoJobs[roomID]?.first { $0.photo.id == id })
            XCTAssertEqual(fallback.state, .done, fallback.error ?? "")
            let detections = try XCTUnwrap(reopened.photoResults[fallback.id]).result.decode([Detection].self)
            let detection = try XCTUnwrap(detections.first { $0.label == "radiator" })
            XCTAssertNil(detection.lidarFrontEstimate)
            XCTAssertEqual(try Data(contentsOf: motor.assetURL(for: fallback.photo.assetPath)), bytes)
        }
    }

    /// Optional local replay of three originals from the same recorded scan. Never bundle field images.
    func testRecordedRoomScanRevisit() async throws {
        let directory = URL.documentsDirectory.appendingPathComponent("UNBUILT-Revisit")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: directory.path), "Intet lokalt sæt med optagne nøglebilleder.")
        func data(_ name: String) throws -> Data { try Data(contentsOf: directory.appendingPathComponent(name)) }
        let decoder = JSONDecoder()
        let geometry = try decoder.decode(RoomGeometry.self, from: data("room.json"))
        let frames = try ["first", "away", "back"].map { name in
            let frame = try decoder.decode(FrameEvidence.self, from: data(name + ".json"))
            let depth = try frame.depthPath.map { _ in try decoder.decode(KeyframeDepth.self, from: data(name + ".depth.json")) }
            let photoID = frame.depthPath.flatMap { path in
                UUID(uuidString: String(URL(fileURLWithPath: path).lastPathComponent.dropLast(".depth.json".count)))
            }
            return Keyframe(original: try data(name + ".jpg"), evidence: frame, depth: depth, photoID: photoID ?? UUID())
        }
        try await checkRevisit(frames, geometry: geometry, caption: "Optagne iPhone-billeder og kamerastillinger · genafspillet med den lokale model")
    }

    private func replayPreview(_ sample: Keyframe, on preview: LivePartPreview, using context: CIContext,
                               surfaces: [ScanSurface]) async throws -> (String, UIImage, [RadiatorFrontReading]) {
        let frame = sample.evidence
        let image = try XCTUnwrap(UIImage(data: sample.original)?.cgImage)
        XCTAssertEqual(image.width, frame.sensorHeight)
        XCTAssertEqual(image.height, frame.sensorWidth)
        let visible = frame.visibleImageRect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let height = 320 * CGFloat(image.height) * visible.height / (CGFloat(image.width) * visible.width)
        let size = CGSize(width: 320, height: height.rounded())
        preview.overlay.frame = CGRect(origin: .zero, size: size)
        let display = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1, ty: 0)
            .concatenating(CGAffineTransform(a: 1 / visible.width, b: 0, c: 0, d: 1 / visible.height,
                                             tx: -visible.minX / visible.width, ty: -visible.minY / visible.height))
        let pose = try XCTUnwrap(simd_float4x4(columnMajor: frame.cameraTransform))
        let stamp = LivePartFrame(timestamp: frame.frameTimestamp, camera: pose, viewport: size, displayTransform: display)
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, frame.sensorWidth, frame.sensorHeight, kCVPixelFormatType_32BGRA,
                                           [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer), kCVReturnSuccess)
        let pixels = try XCTUnwrap(buffer)
        context.render(CIImage(cgImage: image).oriented(.left), to: pixels)
        var readings: [RadiatorFrontReading] = []
        preview.refresh(stamp, analyze: {
            let segments = try await PhotoAnalysis.shared.liveSegments(pixels) {
                SpatialProjector(frame: frame, depth: sample.depth, surfaces: surfaces)
            }
            readings = segments.compactMap(\.radiatorReading)
            return segments
        }, currentFrame: { stamp })
        try await waitUntil(timeout: 45) { preview.displayed?.timestamp == stamp.timestamp }
        let labels = preview.overlay.accessibilityValue ?? ""
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let snapshot = UIGraphicsImageRenderer(size: size, format: format).image { canvas in
            let imageRect = CGRect(x: 0, y: 0, width: 1, height: 1).applying(stamp.uprightToView)
            UIImage(cgImage: image).draw(in: imageRect)
            preview.overlay.layer.render(in: canvas.cgContext)
        }
        return (labels, snapshot, readings)
    }

    private func checkRevisit(_ frames: [Keyframe], geometry: RoomGeometry, caption: String,
                              knownFront: SIMD2<Int>? = nil) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func open() -> FieldBook { FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil) }
        let pid: UUID, rid = geometry.roomID
        XCTAssertNotEqual(frames[0].original, frames[2].original)
        XCTAssertNotEqual(frames[0].evidence.cameraTransform, frames[2].evidence.cameraTransform)
        // Each recorded view stays still while its camera-buffer prediction runs.
        var time: TimeInterval = 0
        let preview = LivePartPreview(defaults: try settings(), now: { time })
        let context = CIContext()
        var panels: [UIImage] = [], counts: [String] = [], report: [String] = []
        var expectedID: String?
        var photoIDs: [UUID] = []
        do {
            let book = open()
            pid = try XCTUnwrap(book.projects.last?.id)
            XCTAssertTrue(book.updateProject(pid) { $0.rooms.append(Room(id: rid, name: "Genbesøg")) })
            try book.saveRoomGeometry(geometry, projectID: pid)
            let motor = try XCTUnwrap(book.motor)
            for (i, sample) in frames.enumerated() {
                let frame = sample.evidence
                XCTAssertEqual(frame.epochID, geometry.epochID)
                XCTAssertEqual(frame.sensorToUpright, CGImagePropertyOrientation.right.rawValue)
                time = frame.frameTimestamp
                let (labels, panel, readings) = try await replayPreview(sample, on: preview, using: context, surfaces: geometry.surfaces)
                XCTAssertEqual(labels.components(separatedBy: ", ").filter { $0.hasPrefix("Radiator") }.count,
                               i == 1 ? 0 : 1, "Billede \(i + 1): \(labels)")
                if let knownFront, i != 1 {
                    guard case .estimate(let measured) = readings.first else { return XCTFail("Liveforslag: " + labels) }
                    XCTAssertTrue(labels.contains(measured.dimensions))
                    XCTAssertEqual(measured.widthCM, knownFront.x, accuracy: 5)
                    XCTAssertEqual(measured.heightCM, knownFront.y, accuracy: 5)
                }
                panels.append(panel)
                XCTAssertEqual(try motor.jobs(roomID: rid).map(\.photo.id), photoIDs)
                let captureReport: String
                if i == 1 {
                    captureReport = "ingen optagelse"
                } else {
                    let photoID = sample.photoID
                    try motor.writeSpatial(geometry, at: XCTUnwrap(frame.geometryPath))
                    if let depth = sample.depth { try motor.writeSpatial(depth, at: XCTUnwrap(frame.depthPath)) }
                    let metadata = PhotoCaptureMetadata(source: "Test · rumscanning", spatial: try MotorPayload(schema: FrameEvidence.schema, value: frame))
                    try await book.ingest(sample.original, photoID: photoID, projectID: pid, roomID: rid, metadata: metadata)
                    photoIDs.append(photoID)
                    let job = try XCTUnwrap(book.photoJobs[rid]?.first { $0.photo.id == photoID })
                    XCTAssertEqual(job.state, .done, job.error ?? "")
                    let detections = try XCTUnwrap(book.photoResults[job.id]).result.decode([Detection].self)
                    let radiators = detections.filter { $0.name == "Radiator" }
                    XCTAssertEqual(radiators.count, 1)
                    for part in radiators {
                        if let knownFront {
                            let estimate = try XCTUnwrap(part.lidarFrontEstimate, labels)
                            XCTAssertEqual(estimate.widthCM, knownFront.x, accuracy: 5)
                            XCTAssertEqual(estimate.heightCM, knownFront.y, accuracy: 5)
                        }
                        XCTAssertEqual(part.viewRay?.epochID, geometry.epochID)
                        if sample.depth != nil {
                            XCTAssertEqual(part.spatial?.method, "scene-depth")
                            XCTAssertNotNil(part.spatial?.wallID)
                        } else {
                            XCTAssertNotNil(part.viewRay?.intersectedWallID)
                        }
                    }
                    captureReport = "foto=\(photoID), job=\(job.id)"
                }
                let room = try XCTUnwrap(book.room(pid, rid))
                let canonical = room.parts.filter { $0.kind == "Radiator" }
                let id = try XCTUnwrap(canonical.first?.id)
                if i == 0 { expectedID = id }
                XCTAssertEqual(canonical.map(\.id), [try XCTUnwrap(expectedID)])
                let sources = room.sources(for: id)
                if knownFront != nil, i == 0 {
                    let estimate = try XCTUnwrap(sources.first?.detection?.detection.lidarFrontEstimate)
                    XCTAssertEqual(sources.first?.width, Double(estimate.widthCM))
                    XCTAssertEqual(sources.first?.widthStatus, "estimated")
                    XCTAssertTrue(book.updateRoom(pid, rid) { room in
                        room.changeSource(id) { part in
                            part.width = 83
                            part.widthSource = "Målt med målebånd"
                        }
                    })
                }
                XCTAssertEqual(Set(sources.compactMap { $0.detection?.photoID }), Set(photoIDs))
                XCTAssertEqual(Set(sources.map(\.id)).count, photoIDs.count)
                counts.append("\(id) · \(canonical.count) radiator · \(sources.count) \(sources.count == 1 ? "billedkilde" : "billedkilder")")
                report.append("Billede \(i + 1), t=\(frame.frameTimestamp), live=[\(labels)], \(captureReport), katalog=\(id), kilder=\(sources.map(\.id))")
            }
        }

        let book = open()
        XCTAssertNil(book.storageError)
        let room = try XCTUnwrap(book.room(pid, rid))
        let canonicalID = try XCTUnwrap(expectedID)
        XCTAssertEqual(room.parts.filter { $0.kind == "Radiator" }.map(\.id), [canonicalID])
        let sources = room.allSources.filter { $0.kind == "Radiator" }
        XCTAssertEqual(sources.count, 2)
        XCTAssertEqual(Set(sources.map(\.id)).count, 2)
        XCTAssertEqual(Set(sources.compactMap { $0.detection?.photoID }), Set(photoIDs))
        XCTAssertTrue(sources.allSatisfy { room.canonicalID(for: $0.id) == canonicalID })
        XCTAssertTrue(room.identity?.decisions.isEmpty ?? true)
        let jobs = try XCTUnwrap(book.photoJobs[rid])
        XCTAssertEqual(jobs.count, 2)
        let motor = try XCTUnwrap(book.motor)
        for (photoID, sample) in zip(photoIDs, [frames[0], frames[2]]) {
            let job = try XCTUnwrap(jobs.first { $0.photo.id == photoID })
            XCTAssertEqual(job.state, .done)
            XCTAssertEqual(try Data(contentsOf: motor.assetURL(for: job.photo.assetPath)), sample.original)
        }
        if knownFront != nil {
            let manual = try XCTUnwrap(sources.first { $0.id == canonicalID })
            XCTAssertEqual(manual.width, 83)
            XCTAssertEqual(manual.widthStatus, "measured")
            let other = try XCTUnwrap(sources.first { $0.id != canonicalID })
            XCTAssertEqual(other.widthStatus, "estimated")
            try await attachMeasuredPart(manual, in: room, projectID: pid, book: book)
            try checkFrontExport(motor, projectID: pid, roomID: rid, canonicalID: canonicalID, sources: sources)
            XCTAssertTrue(book.updateRoom(pid, rid) { room in
                room.changeSource(other.id) { $0.width = nil; $0.widthSource = Part.unspecifiedWidthMethod }
            })
            let reloaded = FieldBook(openMotor: { motor }, legacyDefaults: nil)
            XCTAssertNil(reloaded.storageError)
            let cleared = try XCTUnwrap(reloaded.room(pid, rid)?.allSources.first { $0.id == other.id })
            XCTAssertNil(cleared.width)
            XCTAssertNotNil(cleared.detection?.detection.lidarFrontEstimate)
            try await checkSelectedFrames(frames[0], geometry: geometry, book: reloaded, projectID: pid)
        }
        report.append("Genåbnet katalog: \(canonicalID), \(sources.count) billedkilder fra to originaler, to fuldførte billedjob.")
        let details = XCTAttachment(string: report.joined(separator: "\n"))
        details.name = "Genbesøg – observationer"
        details.lifetime = .keepAlways
        add(details)
        attachRevisit(panels, counts: counts, caption: caption)
    }

    private func attachMeasuredPart(_ part: Part, in room: Room, projectID: UUID, book: FieldBook) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let host = UIHostingController(rootView: PartView(pid: projectID, room: room, part: part)
            .environment(book).environment(Navigation()))
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        func scroller(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
            return view.subviews.lazy.compactMap(scroller).first
        }
        try await waitUntil { scroller(host.view) != nil }
        let scroll = try XCTUnwrap(scroller(host.view))
        scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height - scroll.bounds.height), animated: false)
        // The source thumbnails load asynchronously after scrolling the part card into view.
        try await Task.sleep(for: .milliseconds(200))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let proof = XCTAttachment(image: image)
        proof.name = "Genåbnet del – kontrolmål og to fotoestimater"
        proof.lifetime = .keepAlways
        add(proof)
    }

    private func checkSelectedFrames(_ sample: Keyframe, geometry: RoomGeometry, book: FieldBook, projectID: UUID) async throws {
        let motor = try XCTUnwrap(book.motor), original = sample.evidence, roomID = geometry.roomID
        let folder = "spatial/\(roomID.uuidString)/\(geometry.epochID.uuidString)"
        for scenario in ["clipped", "missing-depth", "another-photo-depth", "changed-depth"] {
            let id = UUID()
            var precedingWidth: Int?
            var frame = FrameEvidence(epochID: original.epochID, frameTimestamp: original.frameTimestamp + 10,
                                      cameraTransform: original.cameraTransform, intrinsics: original.intrinsics,
                                      sensorWidth: original.sensorWidth, sensorHeight: original.sensorHeight,
                                      sensorToUpright: original.sensorToUpright, geometryPath: folder + "/\(id.uuidString).room.json")
            try motor.writeSpatial(geometry, at: XCTUnwrap(frame.geometryPath))
            if scenario == "clipped" || scenario == "changed-depth" {
                var previewDepth = try XCTUnwrap(sample.depth)
                frame.depthPath = folder + "/\(id.uuidString).depth.json"
                try motor.writeSpatial(previewDepth, at: try XCTUnwrap(frame.depthPath))
                if scenario == "clipped" {
                    frame.visibleImageRect = CGRect(x: 0.25, y: 0, width: 0.5, height: 1)
                } else {
                    // The displayed preview is 25% nearer than the saved keyframe.
                    let mm = (0..<(previewDepth.width * previewDepth.height)).map { pixel -> UInt16 in
                        let z = previewDepth.meters(x: pixel % previewDepth.width, y: pixel / previewDepth.width) ?? 0
                        return UInt16((z * 750).rounded()).littleEndian
                    }
                    previewDepth = KeyframeDepth(schema: previewDepth.schema, width: previewDepth.width, height: previewDepth.height,
                                                 millimetersLE: mm.withUnsafeBytes { Data($0) })
                }
                let preview = LivePartPreview(defaults: try settings(), now: { frame.frameTimestamp })
                let before = try motor.jobs(roomID: roomID).count
                let (labels, image, readings) = try await replayPreview(
                    Keyframe(original: sample.original, evidence: frame, depth: previewDepth), on: preview,
                    using: CIContext(), surfaces: geometry.surfaces)
                XCTAssertEqual(try motor.jobs(roomID: roomID).count, before)
                if scenario == "clipped" {
                    XCTAssertEqual(readings, [.clipped])
                    XCTAssertTrue(labels.contains("Få hele radiatoren med"), labels)
                    XCTAssertFalse(labels.contains(" cm"))
                    let proof = XCTAttachment(image: image)
                    proof.name = "Beskåret søger – få hele radiatoren med"
                    proof.lifetime = .keepAlways
                    add(proof)
                } else {
                    guard case .estimate(let nearer) = readings.first else { return XCTFail(labels) }
                    precedingWidth = nearer.widthCM
                }
            } else if scenario == "another-photo-depth" {
                frame.depthPath = original.depthPath
            }
            let metadata = PhotoCaptureMetadata(source: "Test · rumscanning", spatial: try MotorPayload(schema: FrameEvidence.schema, value: frame))
            try await book.ingest(sample.original, photoID: id, projectID: projectID, roomID: roomID, metadata: metadata)
            let job = try XCTUnwrap(book.photoJobs[roomID]?.first { $0.photo.id == id })
            XCTAssertEqual(job.state, .done, job.error ?? "")
            let detections = try XCTUnwrap(book.photoResults[job.id]).result.decode([Detection].self)
            let radiator = try XCTUnwrap(detections.first { $0.label == "radiator" })
            if let precedingWidth {
                let saved = try XCTUnwrap(radiator.lidarFrontEstimate)
                XCTAssertGreaterThan(saved.widthCM, precedingWidth + 6)
                XCTAssertEqual(saved.widthCM, 52, accuracy: 5)
            } else {
                XCTAssertNil(radiator.lidarFrontEstimate, scenario)
            }
            XCTAssertEqual(try Data(contentsOf: motor.assetURL(for: job.photo.assetPath)), sample.original)
        }
    }

    private func checkFrontExport(_ motor: LocalMotor, projectID: UUID, roomID: UUID, canonicalID: String,
                                  sources: [Part]) throws {
        let stage = motor.directory.appendingPathComponent("lidar.partial")
        let snapshot = try motor.beginExport(projectID: projectID, roomID: roomID, staging: stage)
        var fixtures: [String: ExportFixture] = [:]
        let manifest = try ExportPackage.manifest(from: snapshot, registeredBy: "", fixtures: &fixtures)
        let reports = try ExportPackage.reports(manifest, snapshot: snapshot, roomID: roomID)
        let pass = try XCTUnwrap(reports.navigation.first { $0.path.hasSuffix("/dele/" + canonicalID + ".json") })
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(pass.content.utf8)) as? [String: Any])
        let records = try XCTUnwrap(json["sources"] as? [[String: Any]])
        for source in sources {
            let ref = try XCTUnwrap(source.detection), estimate = try XCTUnwrap(ref.detection.lidarFrontEstimate)
            XCTAssertTrue(reports.html.contains(ref.photoSource))
            XCTAssertTrue(reports.csv.contains(estimate.dimensions + " · " + ref.photoSource))
            let record = try XCTUnwrap(records.first { $0["id"] as? String == source.id })
            let detection = try XCTUnwrap(record["detection"] as? [String: Any])
            XCTAssertEqual(detection["photoID"] as? String, ref.photoID.uuidString)
            XCTAssertEqual(detection["boxIndex"] as? Int, ref.detection.index)
            let front = try XCTUnwrap(detection["lidarFrontEstimate"] as? [String: Any])
            XCTAssertEqual(front["widthCM"] as? Int, estimate.widthCM)
            XCTAssertEqual(front["heightCM"] as? Int, estimate.heightCM)
            XCTAssertEqual((record["width"] as? [String: Any])?["status"] as? String, source.widthStatus)
        }
        let zip = try ExportPackage.create(motor: motor, projectID: projectID, roomID: roomID)
        defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
        let attachment = XCTAttachment(contentsOfFile: zip)
        attachment.name = "Radiator med LiDAR-estimater.zip"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func attachRevisit(_ panels: [UIImage], counts: [String], caption: String) {
        let width = panels[0].size.width, height = panels[0].size.height
        let size = CGSize(width: 3 * (width + 12) + 12, height: height + 138)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: size, format: format).image { canvas in
            UIColor.white.setFill()
            canvas.fill(CGRect(origin: .zero, size: size))
            func label(_ text: String, x: CGFloat, y: CGFloat, font: UIFont) {
                (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: UIColor.black])
            }
            label("Radiatoren i samme rumscanning", x: 12, y: 8, font: .boldSystemFont(ofSize: 24))
            label(caption, x: 12, y: 40, font: .systemFont(ofSize: 15))
            for (i, heading) in ["Første blik", "Vendt væk", "Tilbage ved radiatoren"].enumerated() {
                let x = 12 + CGFloat(i) * (width + 12)
                label(heading, x: x, y: 74, font: .boldSystemFont(ofSize: 17))
                panels[i].draw(at: CGPoint(x: x, y: 99))
                label(counts[i], x: x, y: height + 106, font: .systemFont(ofSize: 16))
            }
        }
        let proof = XCTAttachment(image: image)
        proof.name = "Genbesøg – livevisning og katalog"
        proof.lifetime = .keepAlways
        add(proof)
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
    private var sessions = 0
    private var pendingDelivery: ((Result<Data, Error>) -> Void)?

    init(original: Data, videoAvailable: Bool = true, delaysPhoto: Bool = false) {
        self.original = original
        self.videoAvailable = videoAvailable
        self.delaysPhoto = delaysPhoto
    }
    var receivedFrames: Bool { lock.withLock { receiver != nil } }
    var captures: Int { lock.withLock { shots } }
    var starts: Int { lock.withLock { sessions } }

    func start(roomSuggestions: Bool) throws -> Bool {
        lock.withLock { sessions += 1 }
        return roomSuggestions && videoAvailable
    }
    func deliverFrames(to receiver: PhotoCameraFrames?) { lock.withLock { self.receiver = receiver } }

    func point(at sample: CMSampleBuffer?) { lock.withLock { self.sample = sample } }

    func replay() async throws {
        while !Task.isCancelled {
            let (destination, sample) = lock.withLock { (receiver, sample) }
            if let destination, let sample { destination.captureOutput(output, didOutput: sample, from: connection) }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    func capture(rotation: CameraImageRotation, _ completion: @escaping (Result<Data, Error>) -> Void) {
        lock.withLock {
            shots += 1
            if delaysPhoto { pendingDelivery = completion }
        }
        if !delaysPhoto { completion(.success(original)) }
    }

    func deliverPendingPhoto(_ result: Result<Data, Error>, duplicate: Bool = false) {
        let completion = lock.withLock {
            defer { pendingDelivery = nil }
            return pendingDelivery
        }
        completion?(result)
        if duplicate { completion?(result) }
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

    private func replayWindow(_ controller: UIViewController) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return window
    }

    private func open(_ controller: CameraController) throws -> (UIWindow, UIButton) {
        let window = try replayWindow(controller)
        let shutter = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIButton }.first { $0.currentTitle == "Tag foto" })
        return (window, shutter)
    }

    private func photoStatus(_ controller: CameraController) throws -> UILabel {
        try XCTUnwrap(controller.view.subviews.flatMap(\.subviews).compactMap { $0 as? UILabel }
            .first { $0.accessibilityIdentifier == "room-photo-status" })
    }

    func testThreeRoomPhotosInOneSessionWhileAnalysisWaits() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let originals = try ["radiator-door", "radiator-window", "music-room"].map {
            try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: $0, withExtension: "jpg")))
        }
        let roomID: UUID
        var ids: [UUID] = []
        weak var firstMotor: LocalMotor?
        do {
            let first = AsyncStream<Void>.makeStream(), second = AsyncStream<Void>.makeStream()
            defer { first.continuation.finish(); second.continuation.finish() }
            let book = FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil) { job, motor in
                let bytes = try Data(contentsOf: motor.assetURL(for: job.photo.assetPath))
                if bytes == originals[0] {
                    for await _ in first.stream { break }
                } else if bytes == originals[1] {
                    for await _ in second.stream { break }
                }
                return try MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: [Detection]())
            }
            firstMotor = book.motor
            let projectID = try XCTUnwrap(book.projects.last?.id)
            roomID = try XCTUnwrap(book.startRoom(projectID))
            let camera = ReplayPhotoCamera(original: Data(), delaysPhoto: true)
            let live = try replayPreview()
            var finishes = 0
            let controller = CameraController(camera: camera, liveParts: live, roomID: roomID,
                                              closeOnInterruption: true, saveRoomPhoto: { [weak book] photo in
                let book = try XCTUnwrap(book)
                ids.append(photo.id)
                try await book.ingest(photo.bytes, photoID: photo.id, projectID: projectID, roomID: roomID,
                                      metadata: photo.metadata, depthSidecar: photo.depthSidecar)
            }) { result in
                XCTAssertNil(result)
                finishes += 1
            }
            let (window, shutter) = try open(controller)
            defer { window.isHidden = true }
            try await waitFor { camera.receivedFrames && shutter.isEnabled }
            let status = try photoStatus(controller)
            let exit = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIButton }.first { $0.currentTitle == "Annuller" })
            for (index, bytes) in originals.enumerated() {
                shutter.sendActions(for: .touchUpInside)
                shutter.sendActions(for: .touchUpInside)
                try await waitFor { camera.captures == index + 1 }
                XCTAssertFalse(exit.isEnabled)
                XCTAssertEqual(status.text, "Gemmer foto …")
                camera.deliverPendingPhoto(.success(bytes), duplicate: true)
                try await waitFor { shutter.isEnabled && ids.count == index + 1 }
                XCTAssertEqual(status.text, index == 0 ? "1 foto gemt" : "\(index + 1) fotos gemt")
                XCTAssertEqual(exit.currentTitle, "Færdig")
                XCTAssertTrue(camera.receivedFrames)
                XCTAssertEqual(finishes, 0)
            }
            XCTAssertEqual(camera.starts, 1)
            XCTAssertEqual(Set(ids).count, 3)
            XCTAssertEqual(book.photoJobs[roomID]?.map(\.state), [.running, .running, .pending])

            // Replay the final wall through the live video path while stored-photo analysis is held.
            let image = try XCTUnwrap(UIImage(data: originals[2]))
            let backing = UIImageView(image: image)
            backing.frame = controller.view.bounds
            backing.contentMode = .scaleAspectFill
            backing.clipsToBounds = true
            controller.view.insertSubview(backing, belowSubview: live.overlay)
            camera.point(at: try sample(XCTUnwrap(image.cgImage)))
            let stream = Task { try await camera.replay() }
            defer { stream.cancel() }
            try await waitFor({ live.overlay.accessibilityValue?.contains("Radiator") == true }, timeout: 45)
            let screenshot = UIGraphicsImageRenderer(size: controller.view.bounds.size).image { _ in
                controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
            }
            let proof = XCTAttachment(image: screenshot)
            proof.name = "Rumkamera – tre fotos gemt med aktive billedforslag"
            proof.lifetime = .keepAlways
            add(proof)
            exit.sendActions(for: .touchUpInside)
            exit.sendActions(for: .touchUpInside)
            shutter.sendActions(for: .touchUpInside)
            try await waitFor { !camera.receivedFrames }
            XCTAssertEqual(finishes, 1)
            XCTAssertEqual(camera.captures, 3)
            first.continuation.finish()
            second.continuation.finish()
            try await book.resumePhotos()
        }
        // The motor holds an exclusive catalogue lock until the prior session is gone.
        try await waitFor { firstMotor == nil }
        let reopened = FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil)
        XCTAssertNil(reopened.storageError)
        let jobs = try XCTUnwrap(reopened.photoJobs[roomID])
        XCTAssertEqual(jobs.map(\.photo.id), ids)
        let motor = try XCTUnwrap(reopened.motor)
        XCTAssertEqual(try jobs.map { try Data(contentsOf: motor.assetURL(for: $0.photo.assetPath)) }, originals)
    }

    func testRoomSaveRetriesSelectedBytesAfterInterruptionWithoutAnotherShutter() async throws {
        let original = Data([4, 5, 6])
        for closeOnInterruption in [false, true] {
            let camera = ReplayPhotoCamera(original: original, delaysPhoto: true)
            var attempts: [AcquiredPhoto] = []
            var finishes = 0
            let controller = CameraController(camera: camera, liveParts: try replayPreview(), roomID: UUID(),
                                              closeOnInterruption: closeOnInterruption, saveRoomPhoto: { photo in
                attempts.append(photo)
                if attempts.count == 1 { throw MotorError("Ikke nok plads.") }
            }) { result in
                XCTAssertNil(result)
                finishes += 1
            }
            let (window, shutter) = try open(controller)
            defer { window.isHidden = true }
            let status = try photoStatus(controller)
            try await waitFor { shutter.isEnabled }
            shutter.sendActions(for: .touchUpInside)
            try await waitFor { camera.captures == 1 }
            NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
            NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
            camera.deliverPendingPhoto(.success(original), duplicate: true)
            try await waitFor { shutter.currentTitle == "Gem igen" && shutter.isEnabled }
            XCTAssertTrue(status.text?.contains("Ikke nok plads.") == true)
            XCTAssertFalse(status.text?.contains("gemt") == true)
            XCTAssertEqual(finishes, 0)
            XCTAssertEqual(attempts.count, 1)
            shutter.sendActions(for: .touchUpInside)
            try await waitFor { status.text == "1 foto gemt" }
            XCTAssertEqual(attempts.map(\.bytes), [original, original])
            XCTAssertEqual(attempts.first?.id, attempts.last?.id)
            XCTAssertEqual(attempts.first?.metadata, attempts.last?.metadata)
            XCTAssertEqual(camera.captures, 1)
            if !closeOnInterruption {
                try await waitFor { shutter.isEnabled && camera.receivedFrames }
                XCTAssertEqual(finishes, 0)
                let exit = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIButton }.first { $0.currentTitle == "Færdig" })
                exit.sendActions(for: .touchUpInside)
            }
            XCTAssertEqual(finishes, 1)
            XCTAssertFalse(shutter.isEnabled)
        }
    }

    func testCloseupReturnsOnePhotoForApprovalWithoutSavingIt() async throws {
        let original = Data([1, 2, 3])
        let camera = ReplayPhotoCamera(original: original)
        var delivered: [Data] = []
        let controller = CameraController(camera: camera, liveParts: nil, roomID: nil, closeOnInterruption: false,
                                          saveRoomPhoto: { _ in XCTFail("Nærfotoet kræver godkendelse.") }) { result in
            if let photo = try? result?.get() { delivered.append(photo.bytes) }
        }
        let (window, shutter) = try open(controller)
        defer { window.isHidden = true }
        try await waitFor { shutter.isEnabled }
        shutter.sendActions(for: .touchUpInside)
        try await waitFor { !delivered.isEmpty }
        shutter.sendActions(for: .touchUpInside)
        XCTAssertEqual(camera.captures, 1)
        XCTAssertEqual(delivered, [original])
        XCTAssertFalse(shutter.isEnabled)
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
        let listButton = try XCTUnwrap(controller.children.compactMap { $0 as? UIHostingController<LiveFindingsButton> }.first)
        XCTAssertTrue(listButton.rootView.preview === live)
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
        try await book.resumePhotos()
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
            LivePartFrame(timestamp: time, luminance: Array(repeating: light, count: 192), viewport: viewport, imageRect: imageRect)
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
            let controller = CameraController(camera: camera, liveParts: live, roomID: UUID(), closeOnInterruption: true,
                                              saveRoomPhoto: { _ in XCTFail("Intet foto er valgt.") }) { result in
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
        try await book.resumePhotos()
        let parts = try XCTUnwrap(book.room(projectID, roomID)).parts
        XCTAssertEqual(parts.filter { $0.detection?.detection.name == "Radiator" }.count, 2)
        XCTAssertTrue(parts.allSatisfy { $0.detection?.photoID == id })
        XCTAssertTrue(parts.allSatisfy { $0.detection?.detection.lidarFrontEstimate == nil && $0.width == nil })
        XCTAssertEqual(book.photoJobs[roomID]?.count, 1)
    }
}

extension PhotoViewfinderTests {
    private func doorScene() throws -> (original: Data, image: UIImage, door: CMSampleBuffer, away: CMSampleBuffer) {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "christiansborg", withExtension: "jpg"))
        let original = try Data(contentsOf: url)
        let image = try XCTUnwrap(UIImage(data: original))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let white = UIGraphicsImageRenderer(size: image.size, format: format).image {
            UIColor.white.setFill()
            $0.fill(CGRect(origin: .zero, size: image.size))
        }
        return try (original, image, sample(XCTUnwrap(image.cgImage)), sample(XCTUnwrap(white.cgImage)))
    }

    private func replayPreview() throws -> LivePartPreview {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return LivePartPreview(defaults: defaults)
    }

    private func seesOneHandle(_ live: LivePartPreview) -> Bool {
        let captions = live.overlay.accessibilityValue?.components(separatedBy: ", ") ?? []
        let all = live.overflow?.names ?? captions
        return captions.contains("Dørgreb") && all.filter { $0.hasPrefix("Dørgreb") } == ["Dørgreb"]
    }

    private func assertNoCapture(_ motor: LocalMotor, roomID: UUID, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(try motor.jobs(roomID: roomID).isEmpty, file: file, line: line)
        XCTAssertTrue(try motor.observations(roomID: roomID).isEmpty, file: file, line: line)
        let originals = motor.directory.appendingPathComponent("originals")
        if FileManager.default.fileExists(atPath: originals.path) {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: originals.path), [], file: file, line: line)
        }
    }

    private func attachDoorReplay(_ name: String, image: UIImage, first: TimeInterval, warm: TimeInterval,
                                  firstResult: String) {
        let report = String(format: "%@ · %@ · første svar %@ · ét Dørgreb efter %.3f s · ét Dørgreb ved retur efter %.3f s. 0 originalfiler og 0 billedjob før udløser. ",
                            name, UIDevice.current.name, firstResult, first, warm)
            + "Foto: Dietmar Rabich / Wikimedia Commons, Kopenhagen (DK), Christiansborg -- 2017 -- 1485, CC BY-SA 4.0. Beskåret testfoto med søgerens etiketter."
        print(report)
        let attachment = XCTAttachment(image: image)
        attachment.name = name + " – Dørgreb før udløser"
        attachment.lifetime = .keepAlways
        add(attachment)
        let timing = XCTAttachment(string: report)
        timing.name = name + " – svartid og fotokilde"
        timing.lifetime = .keepAlways
        add(timing)
    }

    func testChristiansborgPhotoCameraBeforeShutter() async throws {
        let scene = try doorScene()
        let live = try replayPreview()
        let camera = ReplayPhotoCamera(original: scene.original)
        let book = FieldBook(demoOnly: true), motor = try XCTUnwrap(book.motor)
        let projectID = try XCTUnwrap(book.projects.last?.id), roomID = try XCTUnwrap(book.startRoom(projectID))
        var bytes: Data?
        let controller = CameraController(camera: camera, liveParts: live) { bytes = try? $0?.get() }
        let (window, shutter) = try open(controller)
        defer { window.isHidden = true }
        try await waitFor { camera.receivedFrames && shutter.isEnabled }
        let backing = UIImageView(image: scene.image)
        backing.frame = controller.view.bounds
        backing.contentMode = .scaleAspectFill
        backing.clipsToBounds = true
        controller.view.insertSubview(backing, belowSubview: live.overlay)

        camera.point(at: scene.door)
        let start = CACurrentMediaTime()
        let stream = Task { try await camera.replay() }
        defer { stream.cancel() }
        try await waitFor({ live.displayed != nil }, timeout: 45)
        let firstResult = String(format: "%.3f s (%@)", CACurrentMediaTime() - start, live.overlay.accessibilityValue ?? "")
        try await waitFor({ self.seesOneHandle(live) }, timeout: 45)
        let first = CACurrentMediaTime() - start
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let screenshot = UIGraphicsImageRenderer(bounds: controller.view.bounds, format: format).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        }
        backing.image = nil
        backing.backgroundColor = .white
        camera.point(at: scene.away)
        try await waitFor { live.overlay.accessibilityValue?.contains("Dørgreb") != true }
        XCTAssertEqual(camera.captures, 0)
        try assertNoCapture(motor, roomID: roomID)

        let warmStart = CACurrentMediaTime()
        backing.image = scene.image
        camera.point(at: scene.door)
        try await waitFor({ self.seesOneHandle(live) }, timeout: 20)
        let warm = CACurrentMediaTime() - warmStart
        try assertNoCapture(motor, roomID: roomID)
        attachDoorReplay("Fotokamera", image: screenshot, first: first, warm: warm, firstResult: firstResult)
        shutter.sendActions(for: .touchUpInside)
        try await waitFor { bytes != nil }
        XCTAssertEqual(camera.captures, 1)
        XCTAssertEqual(bytes, scene.original)
        let photoID = UUID()
        try await book.ingest(XCTUnwrap(bytes), photoID: photoID, projectID: projectID, roomID: roomID,
                              metadata: PhotoCaptureMetadata(source: "Kamera"))
        try await book.resumePhotos()
        let jobs = try motor.jobs(roomID: roomID)
        XCTAssertEqual(jobs.count, 1)
        let job = try XCTUnwrap(jobs.first)
        XCTAssertEqual(job.state, .done)
        XCTAssertEqual(try Data(contentsOf: motor.assetURL(for: job.photo.assetPath)), scene.original)
        let boxes = try XCTUnwrap(book.photoResults[job.id]?.result.decode([Detection].self))
        XCTAssertEqual(boxes.filter { $0.name == "Dørgreb" }.count, 1)
    }

    func testChristiansborgTrackedRoomBeforeShutter() async throws {
        let scene = try doorScene()
        let door = try XCTUnwrap(CMSampleBufferGetImageBuffer(scene.door))
        let away = try XCTUnwrap(CMSampleBufferGetImageBuffer(scene.away))
        let live = try replayPreview()
        let book = FieldBook(demoOnly: true), motor = try XCTUnwrap(book.motor)
        let projectID = try XCTUnwrap(book.projects.last?.id), roomID = try XCTUnwrap(book.startRoom(projectID))
        let controller = UIViewController()
        let window = try replayWindow(controller)
        defer { window.isHidden = true }
        let width = min(350, controller.view.bounds.width)
        let size = CGSize(width: width, height: 1.5 * width)
        let imageView = UIImageView(image: scene.image)
        imageView.backgroundColor = .white
        imageView.frame.size = size
        imageView.center = CGPoint(x: controller.view.bounds.midX, y: controller.view.bounds.midY)
        controller.view.addSubview(imageView)
        live.overlay.frame = imageView.bounds
        imageView.addSubview(live.overlay)
        let display = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1, ty: 0)
        let start = CACurrentMediaTime()
        // RoomPlan supplies the pose, frame and projection. Replaying a fixed pose also tests
        // replacing the subject without turning the phone. No ARSession is started.
        let stream = Task { @MainActor in
            var latest: LivePartFrame?
            while !Task.isCancelled {
                let pixels = imageView.image == nil ? away : door
                let frame = LivePartFrame(timestamp: CACurrentMediaTime(), camera: matrix_identity_float4x4,
                                          viewport: size, displayTransform: display, pixels: pixels)
                latest = frame
                live.refresh(frame, pixels: pixels, currentFrame: { latest })
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        defer { stream.cancel(); live.invalidate() }
        try await waitFor({ live.displayed != nil }, timeout: 45)
        let firstResult = String(format: "%.3f s (%@)", CACurrentMediaTime() - start, live.overlay.accessibilityValue ?? "")
        try await waitFor({ self.seesOneHandle(live) }, timeout: 45)
        let first = CACurrentMediaTime() - start
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let screenshot = UIGraphicsImageRenderer(size: size, format: format).image {
            imageView.layer.render(in: $0.cgContext)
        }
        let holdUntil = CACurrentMediaTime() + 1.15
        while CACurrentMediaTime() < holdUntil {
            XCTAssertTrue(seesOneHandle(live), "Stationært greb skal blive stående gennem flere primærsvar.")
            try await Task.sleep(for: .milliseconds(30))
        }
        imageView.image = nil
        try await waitFor { live.overlay.accessibilityValue?.contains("Dørgreb") != true }
        try assertNoCapture(motor, roomID: roomID)
        let warmStart = CACurrentMediaTime()
        imageView.image = scene.image
        try await waitFor({ self.seesOneHandle(live) }, timeout: 20)
        try assertNoCapture(motor, roomID: roomID)
        attachDoorReplay("RoomPlan-replay", image: screenshot, first: first, warm: CACurrentMediaTime() - warmStart,
                         firstResult: firstResult)
    }
}

extension PhotoViewfinderTests {
    func testMiragePhotoCameraAddsSourcedLiveProposal() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let live = LivePartPreview(defaults: defaults)
        let url = try XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg"))
        let original = try Data(contentsOf: url)
        let image = try XCTUnwrap(UIImage(data: original))
        let frame = try sample(XCTUnwrap(image.cgImage))
        let camera = ReplayPhotoCamera(original: original)
        let book = FieldBook(demoOnly: true), motor = try XCTUnwrap(book.motor)
        let projectID = try XCTUnwrap(book.projects.last?.id), roomID = try XCTUnwrap(book.startRoom(projectID))
        var bytes: Data?
        let controller = CameraController(camera: camera, liveParts: live) { bytes = try? $0?.get() }
        let (window, shutter) = try open(controller)
        defer { window.isHidden = true; live.invalidate() }
        try await waitFor { camera.receivedFrames && shutter.isEnabled }
        let backing = UIImageView(image: image)
        backing.frame = controller.view.bounds
        backing.contentMode = .scaleAspectFill
        controller.view.insertSubview(backing, belowSubview: live.overlay)

        func findings() -> [String] {
            live.overflow?.names ?? live.overlay.accessibilityValue?.components(separatedBy: ", ") ?? []
        }

        camera.point(at: frame)
        let start = CACurrentMediaTime()
        let stream = Task { try await camera.replay() }
        defer { stream.cancel() }
        try await waitFor({ findings().contains { $0.hasPrefix("Radiator") } }, timeout: 45)
        let firstYOLO = CACurrentMediaTime() - start
        let baseline = findings()
        XCTAssertFalse(baseline.contains { $0.contains(" · Mirage") })
        defaults.set(true, forKey: MiragePreview.preference)
        let enabledAt = CACurrentMediaTime()
        try await waitFor({ findings().contains { $0.contains(" · Mirage") } }, timeout: 20)
        let firstMirage = CACurrentMediaTime() - enabledAt
        let enabled = findings()
        XCTAssertTrue(enabled.contains { $0.hasPrefix("Radiator") && !$0.contains(" · Mirage") })
        XCTAssertTrue(shutter.isEnabled)
        XCTAssertEqual(camera.captures, 0)
        try assertNoCapture(motor, roomID: roomID)
        let report = String(format: "YOLO %.3f s %@ · Mirage %.3f s %@",
                            firstYOLO, baseline.joined(separator: ", "), firstMirage, enabled.joined(separator: ", "))
        print(report)
        let timing = XCTAttachment(string: report)
        timing.name = "Musiklokale – live modelkilder og svartider"
        timing.lifetime = .keepAlways
        add(timing)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let screenshot = UIGraphicsImageRenderer(bounds: controller.view.bounds, format: format).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        }
        let proof = XCTAttachment(image: screenshot)
        proof.name = "Musiklokale – Mirage i fotosøgeren"
        proof.lifetime = .keepAlways
        add(proof)

        defaults.set(false, forKey: MiragePreview.preference)
        try await waitFor { !findings().contains { $0.contains(" · Mirage") } }
        XCTAssertTrue(findings().contains { $0.hasPrefix("Radiator") })
        shutter.sendActions(for: .touchUpInside)
        try await waitFor { bytes == original }
        XCTAssertEqual(camera.captures, 1)
    }
}

extension LivePartPreviewTests {
    func testLivePreferencesGateInferenceAndDropDisabledInFlightModel() async throws {
        let defaults = try settings()
        defaults.set(false, forKey: LivePartPreferences.yoloEKey)
        defaults.set(true, forKey: MiragePreview.preference)
        var time: TimeInterval = 10
        let live = LivePartPreview(defaults: defaults, now: { time })
        let size = CGSize(width: 350, height: 484)
        func frame() -> LivePartFrame {
            LivePartFrame(timestamp: time, camera: matrix_identity_float4x4, viewport: size,
                          displayTransform: .identity, rotation: .landscapeRight)
        }
        let radiator = Detection(index: 301, label: "radiator", confidence: 0.9,
                                 box: CGRect(x: 0.1, y: 0.4, width: 0.3, height: 0.2))
        let window = Detection(index: -1, label: "window", confidence: 0.8,
                               box: CGRect(x: 0.6, y: 0.2, width: 0.3, height: 0.2),
                               modelRevision: MiragePreview.revision)
        var finishYOLOv8: CheckedContinuation<[Detection], Never>?
        var finishMirage: CheckedContinuation<[Detection], Never>?
        func request(supplement: @escaping @MainActor () async -> [Detection],
                     mirage: @escaping @MainActor () async -> [Detection]) {
            live.refresh(frame(), analyze: {
                XCTFail("Disabled YOLOE ran inference")
                return []
            }, supplement: supplement, mirage: mirage, currentFrame: frame)
        }
        request(supplement: { [] }, mirage: { [] })
        time += 0.35
        request(supplement: { await withCheckedContinuation { finishYOLOv8 = $0 } },
                mirage: { await withCheckedContinuation { finishMirage = $0 } })
        try await waitUntil { finishYOLOv8 != nil && finishMirage != nil }
        defaults.set(false, forKey: MiragePreview.preference)
        request(supplement: { [] }, mirage: { XCTFail("Disabled Mirage ran inference"); return [] })
        defaults.set(true, forKey: MiragePreview.preference)
        request(supplement: { [] }, mirage: { [] })
        finishMirage?.resume(returning: [window])
        finishYOLOv8?.resume(returning: [radiator])
        try await waitUntil { live.overlay.accessibilityValue == "Radiator" }

        let forbidden: @MainActor () async -> [Detection] = {
            XCTFail("Inference ran without any selected models or types")
            return []
        }
        defaults.set("", forKey: LivePartPreferences.typesKey)
        time += 0.5
        request(supplement: forbidden, mirage: forbidden)
        XCTAssertFalse(live.overlay.isAccessibilityElement)

        defaults.removeObject(forKey: LivePartPreferences.typesKey)
        defaults.set(false, forKey: LivePartPreferences.yoloV8Key)
        defaults.set(false, forKey: MiragePreview.preference)
        time += 0.5
        request(supplement: forbidden, mirage: forbidden)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(live.overlay.isAccessibilityElement)
    }

    func testLiveTypeFilterPrecedesCombiningAndRejectsLateHiddenTypes() async throws {
        let defaults = try settings()
        defaults.set("light switch\nradiator", forKey: LivePartPreferences.typesKey)
        let book = FieldBook(demoOnly: true)
        let projectID = try XCTUnwrap(book.projects.last?.id)
        let roomID = try XCTUnwrap(book.startRoom(projectID))
        let epoch = UUID()
        let checklist = RoomScanChecklist(book: book, projectID: projectID, roomID: roomID, epochID: epoch)
        var time: TimeInterval = 10
        let live = LivePartPreview(defaults: defaults, now: { time }, checklist: checklist)
        let size = CGSize(width: 350, height: 484)
        func frame() -> LivePartFrame {
            LivePartFrame(timestamp: time, camera: matrix_identity_float4x4, viewport: size,
                          displayTransform: .identity, rotation: .landscapeRight)
        }
        let box = CGRect(x: 0.1, y: 0.4, width: 0.3, height: 0.2)
        let window = Detection(index: 0, label: "window", confidence: 0.99, box: box,
                               spatial: SpatialLocation(epochID: epoch, worldMeters: SIMD3(0, 0, -2),
                                                        method: "scene-depth", wallID: UUID()))
        let radiator = Detection(index: 301, label: "radiator", confidence: 0.80, box: box)
        let lightSwitch = Detection(index: 1, label: "light switch", confidence: 0.90,
                                    box: CGRect(x: 0.6, y: 0.2, width: 0.2, height: 0.2))
        let initial = [window, lightSwitch].map { LivePartSegment(detection: $0, mask: nil) }
        live.refresh(frame(), analyze: { initial }, currentFrame: frame)
        try await waitUntil { checklist.unlocatedItems.map(\.name) == ["Lyskontakt"] }
        var pending: CheckedContinuation<[LivePartSegment], Never>?
        time += 0.35
        live.refresh(frame(), analyze: { await withCheckedContinuation { pending = $0 } },
                     supplement: { [radiator] }, currentFrame: frame)
        try await waitUntil { pending != nil && checklist.unlocatedItems.map(\.name) == ["Lyskontakt", "Radiator"] }
        XCTAssertFalse(checklist.physicalItems.contains { $0.name == "Vindue" })
        XCTAssertTrue(live.overlay.accessibilityValue?.contains("Radiator") == true)

        // Change the selection during inference, before another frame observes it.
        defaults.set("light switch", forKey: LivePartPreferences.typesKey)
        pending?.resume(returning: [LivePartSegment(detection: radiator, mask: nil)])
        try await waitUntil { checklist.unlocatedItems.map(\.name) == ["Lyskontakt"] }
        XCTAssertFalse(live.overlay.accessibilityValue?.contains("Radiator") == true)
        XCTAssertTrue(live.overlay.accessibilityValue?.contains("Lyskontakt") == true)
    }

    func testMirageSingleFlightDropsLateFramesAndPreservesOrdinaryProposals() async throws {
        let defaults = try settings()
        var time: TimeInterval = 10
        let live = LivePartPreview(defaults: defaults, now: { time })
        let size = CGSize(width: 350, height: 484)
        var pose = matrix_identity_float4x4
        func stamp() -> LivePartFrame {
            LivePartFrame(timestamp: time, camera: pose, viewport: size, displayTransform: .identity,
                          rotation: .landscapeRight)
        }

        let radiator = Detection(index: 0, label: "radiator", confidence: 0.9,
                                 box: CGRect(x: 0.1, y: 0.4, width: 0.3, height: 0.2))
        let repeatedRadiator = Detection(index: -1, label: radiator.label, confidence: 0.6, box: radiator.box,
                                         modelRevision: MiragePreview.revision)
        let window = Detection(index: -2, label: "window", confidence: 0.5,
                               box: CGRect(x: 0.6, y: 0.2, width: 0.3, height: 0.2),
                               modelRevision: MiragePreview.revision)
        var continuation: CheckedContinuation<[Detection], Error>?
        var requests = 0
        func tick(_ interval: TimeInterval) async {
            time += interval
            live.refresh(stamp(), analyze: { [LivePartSegment(detection: radiator, mask: nil)] }, mirage: {
                requests += 1
                return try await withCheckedThrowingContinuation { continuation = $0 }
            }, currentFrame: { stamp() })
            await Task.yield()
        }
        func captions() -> String { live.overlay.accessibilityValue ?? "" }

        await tick(0)
        await tick(0.35)
        XCTAssertEqual(requests, 0)
        try await waitUntil { captions() == "Radiator" }

        defaults.set(true, forKey: MiragePreview.preference)
        await tick(0.1)
        try await waitUntil { continuation != nil }
        for _ in 0..<6 {
            await tick(0.25)
            XCTAssertEqual(captions(), "Radiator")
        }
        XCTAssertEqual(requests, 1)
        // The reply itself must check the latest pose, even before the next refresh.
        pose.columns.3.x += 0.3
        continuation?.resume(returning: [window])
        continuation = nil
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(captions(), "Radiator")

        await tick(0.1)
        await tick(0.35)
        try await waitUntil { continuation != nil }
        continuation?.resume(returning: [repeatedRadiator, window])
        continuation = nil
        try await waitUntil { captions().contains("Vindue · Mirage") }
        XCTAssertEqual(captions(), "Radiator, Vindue · Mirage")

        defaults.set(false, forKey: MiragePreview.preference)
        await tick(0.1)
        XCTAssertEqual(captions(), "Radiator")
        defaults.set(true, forKey: MiragePreview.preference)
        await tick(0.35)
        try await waitUntil { continuation != nil }
        live.setVisible(false)
        live.setVisible(true)
        continuation?.resume(returning: [window])
        continuation = nil
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(captions(), "")
    }
}

extension PhotoViewfinderTests {
    func testMirageTrackedRoomShowsWindowAfterStableAim() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let book = FieldBook(demoOnly: true), motor = try XCTUnwrap(book.motor)
        let projectID = try XCTUnwrap(book.projects.last?.id), roomID = try XCTUnwrap(book.startRoom(projectID))
        let checklist = RoomScanChecklist(book: book, projectID: projectID, roomID: roomID, epochID: UUID())
        let live = LivePartPreview(defaults: defaults, checklist: checklist)
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "kitchen", withExtension: "jpg"))
        let image = try XCTUnwrap(UIImage(contentsOfFile: url.path))
        let pixels = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample(XCTUnwrap(image.cgImage))))
        let controller = UIViewController()
        let window = try replayWindow(controller)
        defer { window.isHidden = true; live.invalidate() }
        let size = CGSize(width: 310, height: 600)
        let viewport = UIView(frame: CGRect(origin: .zero, size: size))
        viewport.center = CGPoint(x: controller.view.bounds.midX, y: controller.view.bounds.midY)
        viewport.clipsToBounds = true
        controller.view.addSubview(viewport)
        // The narrow tracked view is aimed at the window. Keep the rest of the sensor image for inference.
        let visible = CGRect(x: 0.235, y: 0.12, width: 0.165, height: 0.425)
        let crop = CGAffineTransform(a: 1 / visible.width, b: 0, c: 0, d: 1 / visible.height,
                                     tx: -visible.minX / visible.width, ty: -visible.minY / visible.height)
        let display = CameraImageRotation.portrait.uprightToSensor.inverted().concatenating(crop)
        let backing = UIImageView(image: image)
        backing.frame = CGRect(x: -visible.minX * size.width / visible.width,
                               y: -visible.minY * size.height / visible.height,
                               width: size.width / visible.width, height: size.height / visible.height)
        viewport.addSubview(backing)
        live.overlay.frame = viewport.bounds
        viewport.addSubview(live.overlay)

        var latest: LivePartFrame?
        let stream = Task { @MainActor in
            while !Task.isCancelled {
                let frame = LivePartFrame(timestamp: CACurrentMediaTime(), camera: matrix_identity_float4x4,
                                          viewport: size, displayTransform: display, pixels: pixels)
                latest = frame
                live.refresh(frame, pixels: pixels, currentFrame: { latest })
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        defer { stream.cancel() }
        try await waitFor({ live.displayed != nil }, timeout: 45)
        try await Task.sleep(for: .milliseconds(650))
        let baseline = live.overlay.accessibilityValue ?? "Ingen fund"
        XCTAssertFalse(baseline.contains("Vindue · Mirage"))
        defaults.set(true, forKey: MiragePreview.preference)
        let start = CACurrentMediaTime()
        try await waitFor({ live.overlay.accessibilityValue?.contains("Vindue · Mirage") == true }, timeout: 15)
        let shown = live.overlay.accessibilityValue ?? ""
        let report = String(format: "RoomPlan-replay · %@ → %@ · Mirage %.3f s", baseline, shown, CACurrentMediaTime() - start)
        print(report)
        XCTAssertFalse(checklist.unlocatedItems.contains { $0.name == "Vindue" })
        XCTAssertFalse(checklist.physicalItems.contains { $0.name == "Vindue" })
        try assertNoCapture(motor, roomID: roomID)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let screenshot = UIGraphicsImageRenderer(size: size, format: format).image {
            viewport.layer.render(in: $0.cgContext)
        }
        let proof = XCTAttachment(image: screenshot)
        proof.name = "RoomPlan-replay – Mirage-vindue i søgeren"
        proof.lifetime = .keepAlways
        add(proof)
        let timing = XCTAttachment(string: report + " · Foto: Modern Kitchen, Pbroks13, CC BY-SA 3.0. "
            + "Beskåret testfoto med søgeretiket. https://commons.wikimedia.org/w/index.php?oldid=1250632065")
        timing.name = "RoomPlan-replay – kilder og svartid"
        timing.lifetime = .keepAlways
        add(timing)
    }
}
