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
