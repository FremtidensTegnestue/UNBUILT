import CoreGraphics
import simd
import XCTest
@testable import UNBUILT

final class RadiatorFrontTests: XCTestCase {
    /// A vertical 80 × 50 cm panel, offset from the optical axis. Rasterize the depth by ray
    /// intersection independently of the estimator, at half the native camera resolution.
    private func fixture(orientation: UInt32 = 6, yaw: Float = 0,
                         sample: (Float, Float, Float) -> Float? = { _, _, z in z })
        -> (LivePartSegment, FrameEvidence, KeyframeDepth) {
        let w = 480, h = 320, f: Float = 410, cx: Float = 235, cy: Float = 157
        let roll: Float = switch orientation { case 6: -.pi / 2; case 8: .pi / 2; case 3: .pi; default: 0 }
        let pose = simd_float4x4(simd_quatf(angle: roll, axis: SIMD3(0, 0, 1)))
        let center = SIMD3<Float>(-0.09, 0.12, -2)
        let across = SIMD3<Float>(cos(yaw), 0, sin(yaw)), up = SIMD3<Float>(0, 1, 0)
        let normal = simd_cross(across, up)
        let mask = CGMutablePath()
        for (i, uv) in [SIMD2<Float>(-1, 1), SIMD2(1, 1), SIMD2(1, -1), SIMD2(-1, -1)].enumerated() {
            let camera = (pose.inverse * SIMD4(center + uv.x * 0.4 * across + uv.y * 0.25 * up, 1)).xyz
            let x = CGFloat((cx + f * camera.x / -camera.z) / Float(w))
            let y = CGFloat((cy - f * camera.y / -camera.z) / Float(h))
            let upright: CGPoint = switch orientation {
            case 3: CGPoint(x: 1 - x, y: 1 - y)
            case 6: CGPoint(x: 1 - y, y: x)
            case 8: CGPoint(x: y, y: 1 - x)
            default: CGPoint(x: x, y: y)
            }
            if i == 0 { mask.move(to: upright) } else { mask.addLine(to: upright) }
        }
        mask.closeSubpath()
        let frame = FrameEvidence(epochID: UUID(), frameTimestamp: 12, cameraTransform: pose.columnMajor,
                                  intrinsics: [f, 0, 0, 0, f, 0, cx, cy, 1], sensorWidth: w, sensorHeight: h,
                                  sensorToUpright: orientation, geometryPath: "")
        let dw = w / 2, dh = h / 2
        var mm = [UInt16](repeating: 0, count: dw * dh)
        for y in 0..<dh {
            for x in 0..<dw {
                let ray = SIMD3((Float(x * 2 + 1) - cx) / f, (cy - Float(y * 2 + 1)) / f, -1)
                let direction = (pose * SIMD4(ray, 0)).xyz
                let z = simd_dot(normal, center) / simd_dot(normal, direction)
                let relative = direction * z - center
                let u = simd_dot(relative, across) / 0.8 + 0.5, v = relative.y / 0.5 + 0.5
                if (0...1).contains(u), (0...1).contains(v), let measured = sample(u, v, z) {
                    mm[y * dw + x] = UInt16((measured * 1000).rounded()).littleEndian
                }
            }
        }
        let depth = KeyframeDepth(schema: "lidar-depth-mm/1", width: dw, height: dh,
                                  millimetersLE: mm.withUnsafeBytes { Data($0) }, method: "scene-depth")
        let part = Detection(index: 1, label: "radiator", confidence: 0.92, box: mask.boundingBoxOfPath)
        return (LivePartSegment(detection: part, mask: mask), frame, depth)
    }

    func testPhysicalFrontIsRecoveredInEachSensorOrientationAndAtModerateYaw() throws {
        for orientation: UInt32 in [1, 3, 6, 8] {
            for yaw: Float in [0, .pi / 8] {
                let (part, frame, depth) = fixture(orientation: orientation, yaw: yaw)
                let result = SpatialProjector(frame: frame, depth: depth, surfaces: []).radiatorFront(part)
                guard case .estimate(let dimensions) = result else {
                    XCTFail("Missing estimate at orientation \(orientation), yaw \(yaw): \(String(describing: result))")
                    continue
                }
                XCTAssertEqual(dimensions.widthCM, 80, accuracy: 3)
                XCTAssertEqual(dimensions.heightCM, 50, accuracy: 3)
                XCTAssertEqual(dimensions.depthMethod, "scene-depth")
            }
        }
    }

    func testFramingAgainstBothImageAndActualPreviewPrecedesDepthQuality() {
        let (part, original, depth) = fixture()
        var frame = original
        let viewport = CGSize(width: 240, height: 480)
        let cropped = LivePartFrame(timestamp: 12, camera: matrix_identity_float4x4, viewport: viewport,
                                  displayTransform: CGAffineTransform(a: 0, b: 1, c: -2, d: 0, tx: 1.4, ty: 0))
        frame.visibleImageRect = cropped.visibleImageRect
        XCTAssertFalse(cropped.visibleImageRect.contains(part.detection.box))
        XCTAssertEqual(SpatialProjector(frame: frame, depth: depth, surfaces: []).radiatorFront(part), .clipped)
        for box in [CGRect(x: 0, y: 0.2, width: 0.5, height: 0.3), CGRect(x: 0.6, y: 0.4, width: 0.4, height: 0.3)] {
            let cut = LivePartSegment(detection: Detection(index: 1, label: "radiator", confidence: 0.9, box: box), mask: nil)
            XCTAssertEqual(SpatialProjector(frame: original, depth: nil, surfaces: []).radiatorFront(cut), .clipped)
        }
    }

    func testRejectsObliqueViewMissingBordersAndInconsistentDepth() {
        let (angled, tilted, angledDepth) = fixture(yaw: .pi / 3)
        XCTAssertEqual(SpatialProjector(frame: tilted, depth: angledDepth, surfaces: []).radiatorFront(angled), .oblique)
        let cases: [(Float, Float, Float) -> Float?] = [
            { u, _, z in u > 0.16 ? z : nil },                  // entire left edge is unsupported
            { u, v, z in (0.25...0.75).contains(u) && (0.2...0.8).contains(v) ? z : nil },
            { u, v, z in (Int(u * 15) + Int(v * 15)).isMultiple(of: 2) ? z + 0.3 : z }
        ]
        for samples in cases {
            let (part, frame, depth) = fixture(sample: samples)
            let reading = SpatialProjector(frame: frame, depth: depth, surfaces: []).radiatorFront(part)
            if case .estimate = reading { XCTFail("Unreliable depth produced dimensions") }
        }
        let (part, frame, depth) = fixture()
        let projector = SpatialProjector(frame: frame, depth: depth, surfaces: [])
        XCTAssertEqual(SpatialProjector(frame: frame, depth: nil, surfaces: []).radiatorFront(part), .missingDepth)
        XCTAssertEqual(projector.radiatorFront(LivePartSegment(detection: part.detection, mask: nil)), .unclearFront)
        let b = part.detection.box
        let partial = CGPath(rect: b.insetBy(dx: b.width * 0.2, dy: b.height * 0.2), transform: nil)
        XCTAssertEqual(projector.radiatorFront(LivePartSegment(detection: part.detection, mask: partial)), .unclearFront)
        let split = CGMutablePath()
        split.addRect(CGRect(x: b.minX, y: b.minY, width: b.width * 0.44, height: b.height))
        split.addRect(CGRect(x: b.minX + b.width * 0.56, y: b.minY, width: b.width * 0.44, height: b.height))
        XCTAssertEqual(projector.radiatorFront(LivePartSegment(detection: part.detection, mask: split)), .unclearFront)
        let door = Detection(index: 1, label: "door", confidence: 0.9, box: b)
        XCTAssertNil(projector.radiatorFront(LivePartSegment(detection: door, mask: part.mask)))
    }

    func testWallDepthCannotSubstituteForRadiatorFront() {
        let (part, frame, front) = fixture()
        let mm = [UInt16](repeating: UInt16(2000).littleEndian, count: front.width * front.height)
        let wallOnly = KeyframeDepth(schema: front.schema, width: front.width, height: front.height,
                                     millimetersLE: mm.withUnsafeBytes { Data($0) }, method: "smoothed-scene-depth")
        XCTAssertEqual(SpatialProjector(frame: frame, depth: wallOnly, surfaces: []).radiatorFront(part), .unclearFront)
        var wallPose = matrix_identity_float4x4
        wallPose.columns.3.z = -2
        let wall = ScanSurface(id: UUID(), category: "wall", parentID: nil, confidence: "high",
                               dimensionsMeters: SIMD3(5, 3, 0), transform: wallPose.columnMajor, isCurved: false)
        XCTAssertEqual(SpatialProjector(frame: frame, depth: front, surfaces: [wall]).radiatorFront(part), .unclearFront)
    }
}
