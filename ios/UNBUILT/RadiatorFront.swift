import CoreGraphics
import Foundation
import simd

/// Dimensions of the visible front, stored inside the detection from the measured keyframe.
struct RadiatorFrontEstimate: Codable, Hashable {
    let widthCM: Int
    let heightCM: Int
    let depthMethod: String

    var dimensions: String { "ca. \(widthCM) × \(heightCM) cm" }
}

enum RadiatorFrontReading: Equatable {
    case estimate(RadiatorFrontEstimate)
    case clipped, unclearFront, missingDepth, unreliableDepth, oblique

    var text: String {
        switch self {
        case .estimate(let result): result.dimensions
        case .clipped: "Få hele radiatoren med"
        case .unclearFront: "Find radiatorens kanter"
        case .missingDepth: "Afvent LiDAR-dybde"
        case .unreliableDepth: "Gå tættere på radiatoren"
        case .oblique: "Hold kameraet foran radiatoren"
        }
    }
}

extension SpatialProjector {
    /// Sample a bounded grid in the instance mask. The mask supplies the silhouette, while
    /// high-confidence native depth must independently support the front plane and its four edges.
    func radiatorFront(_ segment: LivePartSegment) -> RadiatorFrontReading? {
        guard segment.detection.label == "radiator" else { return nil }
        let box = segment.detection.box
        let image = CGRect(x: 0, y: 0, width: 1, height: 1)
        let visible = image.intersection(frame.visibleImageRect ?? image)
        guard !visible.isNull,
              visible.insetBy(dx: 0.01 * visible.width, dy: 0.01 * visible.height).contains(box) else { return .clipped }
        guard let mask = segment.mask, !mask.isEmpty else { return .unclearFront }
        let bounds = mask.boundingBoxOfPath
        guard bounds.width >= 0.8 * box.width, bounds.height >= 0.8 * box.height else { return .unclearFront }
        guard let depth else { return .missingDepth }
        guard depth.schema == "lidar-depth-mm/1", depth.width > 0, depth.height > 0,
              depth.width <= 4096, depth.height <= 4096, frame.sensorWidth > 0, frame.sensorHeight > 0,
              abs((Double(depth.width) / Double(depth.height)) / (Double(frame.sensorWidth) / Double(frame.sensorHeight)) - 1) < 0.01,
              let pose = simd_float4x4(columnMajor: frame.cameraTransform),
              (0..<3).allSatisfy({ abs(simd_length_squared(pose[$0].xyz) - 1) < 0.01 }),
              abs(simd_determinant(pose) - 1) < 0.01,
              frame.intrinsics.count == 9, frame.intrinsics.allSatisfy(\.isFinite),
              (0...Float(frame.sensorWidth)).contains(frame.intrinsics[6]),
              (0...Float(frame.sensorHeight)).contains(frame.intrinsics[7])
        else { return .unreliableDepth }
        let rotates = [6, 8].contains(frame.sensorToUpright)
        let columns = min(36, Int(bounds.width * CGFloat(rotates ? depth.height : depth.width)))
        let rows = min(36, Int(bounds.height * CGFloat(rotates ? depth.width : depth.height)))
        guard min(columns, rows) >= 12 else { return .unreliableDepth }
        let dx = bounds.width / CGFloat(columns), dy = bounds.height / CGFloat(rows)
        guard let bitmap = Self.frontMask(mask, bounds: bounds, columns: columns, rows: rows) else { return .unclearFront }
        var samples: [FrontSample] = []
        for y in 0..<rows {
            for x in 0..<columns where bitmap[y * columns + x] != 0 {
                let point = CGPoint(x: bounds.minX + (CGFloat(x) + 0.5) * dx,
                                    y: bounds.minY + (CGFloat(y) + 0.5) * dy)
                guard let sensor = Self.sensorPoint(point, orientation: frame.sensorToUpright),
                      let ray = ray(point) else { return .unreliableDepth }
                let z = depth.meters(x: Int(sensor.x * CGFloat(depth.width)), y: Int(sensor.y * CGFloat(depth.height)))
                samples.append(FrontSample(ray: ray, depth: z))
            }
        }
        guard samples.count * 2 >= columns * rows else { return .unclearFront }
        let measured = samples.filter { $0.depth != nil }
        guard measured.count * 4 >= samples.count * 3,
              let initial = FrontPlane(samples: measured) else { return .unreliableDepth }
        let inliers = measured.filter(initial.supports)
        guard inliers.count * 5 >= measured.count * 4, let plane = FrontPlane(samples: inliers),
              let centerRay = ray(CGPoint(x: bounds.midX, y: bounds.midY)) else { return .unreliableDepth }
        let normal = simd_normalize(plane.coefficients)
        let worldNormal = (pose * SIMD4(normal, 0)).xyz
        let up = SIMD3<Float>(0, 1, 0)
        // World alignment is gravity. Reject a side/top face and severely foreshortened views.
        guard abs(simd_dot(normal, simd_normalize(centerRay))) >= 0.84,
              abs(simd_dot(worldNormal, up)) <= 0.26 else { return .oblique }
        let centerWorld = (pose * SIMD4(centerRay / simd_dot(plane.coefficients, centerRay), 1)).xyz
        let onWall = surfaces.contains { wall in
            guard wall.category == "wall", wall.confidence != "low", let matrix = wall.matrix,
                  abs(simd_dot(worldNormal, matrix.columns.2.xyz)) > 0.95,
                  let distance = wall.distance(to: centerWorld) else { return false }
            return distance < 0.025
        }
        guard !onWall, !hasContinuousBackdrop(around: bounds, plane: plane, depth: depth, cell: CGSize(width: dx, height: dy))
        else { return .unclearFront }
        let horizontal = simd_normalize(simd_cross(up, worldNormal))
        let vertical = simd_normalize(simd_cross(worldNormal, horizontal))
        func coordinates(_ ray: SIMD3<Float>) -> SIMD2<Float> {
            let world = (pose * SIMD4(ray / simd_dot(plane.coefficients, ray), 0)).xyz
            return SIMD2(simd_dot(world, horizontal), simd_dot(world, vertical))
        }

        let points = samples.map { coordinates($0.ray) }
        guard points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return .unreliableDepth }
        // Thin pipes and valve tips need not belong to the rectangular front.
        func range(_ axis: Int) -> ClosedRange<Float> {
            let sorted = points.map { $0[axis] }.sorted()
            let trim = sorted.count / 50
            return sorted[trim]...sorted[sorted.count - 1 - trim]
        }
        let xs = range(0), ys = range(1)
        let low = SIMD2(xs.lowerBound, ys.lowerBound)
        let span = SIMD2(xs.upperBound - low.x, ys.upperBound - low.y)
        guard span.x > 0, span.y > 0 else { return .unclearFront }
        // Each fifth of the face must have support, including separated sections of every edge.
        var interior = Set<Int>()
        var edges = Array(repeating: Set<Int>(), count: 4)
        for (sample, point) in zip(samples, points) where plane.supports(sample) {
            let uv = (point - low) / span
            guard uv.x >= -0.07, uv.x <= 1.07, uv.y >= -0.07, uv.y <= 1.07 else { continue }
            let x = min(4, max(0, Int(uv.x * 5))), y = min(4, max(0, Int(uv.y * 5)))
            interior.insert(y * 5 + x)
            if uv.x <= 0.08 { edges[0].insert(y) }
            if uv.x >= 0.92 { edges[1].insert(y) }
            if uv.y <= 0.08 { edges[2].insert(x) }
            if uv.y >= 0.92 { edges[3].insert(x) }
        }
        guard interior.count >= 24, edges.allSatisfy({ $0.count >= 4 }) else { return .unclearFront }
        // The extents above use cell centres. Include one cell footprint across the two ends.
        guard let right = ray(CGPoint(x: bounds.midX + dx, y: bounds.midY)),
              let down = ray(CGPoint(x: bounds.midX, y: bounds.midY + dy)) else { return .unreliableDepth }
        let center = coordinates(centerRay)
        let size = span + abs(coordinates(right) - center) + abs(coordinates(down) - center)
        guard let width = Int(exactly: (100 * size.x).rounded()), let height = Int(exactly: (100 * size.y).rounded()),
              width > 0, height > 0 else { return .unclearFront }
        return .estimate(RadiatorFrontEstimate(widthCM: width, heightCM: height, depthMethod: depth.method ?? "scene-depth"))
    }

    /// LiDAR can smooth a thin radiator into its wall. Exterior samples can veto that reading,
    /// but never contribute to the dimensions. Missing background depth supplies no evidence.
    private func hasContinuousBackdrop(around box: CGRect, plane: FrontPlane, depth: KeyframeDepth, cell: CGSize) -> Bool {
        let dx = max(0.07 * box.width, 2 * cell.width), dy = max(0.07 * box.height, 2 * cell.height)
        var coplanarEdges = 0
        for side in 0..<4 {
            var coplanar = 0, valid = 0
            for step in 0..<5 {
                let t = (CGFloat(step) + 0.5) / 5
                let point: CGPoint = switch side {
                case 0: CGPoint(x: box.minX - dx, y: box.minY + t * box.height)
                case 1: CGPoint(x: box.maxX + dx, y: box.minY + t * box.height)
                case 2: CGPoint(x: box.minX + t * box.width, y: box.minY - dy)
                default: CGPoint(x: box.minX + t * box.width, y: box.maxY + dy)
                }
                guard let sensor = Self.sensorPoint(point, orientation: frame.sensorToUpright),
                      let ray = ray(point), (0..<1).contains(sensor.x), (0..<1).contains(sensor.y),
                      let z = depth.meters(x: Int(sensor.x * CGFloat(depth.width)), y: Int(sensor.y * CGFloat(depth.height)))
                else { continue }
                valid += 1
                if plane.supports(FrontSample(ray: ray, depth: z)) { coplanar += 1 }
            }
            if valid >= 3, coplanar * 5 >= valid * 4 { coplanarEdges += 1 }
        }
        return coplanarEdges >= 3
    }

    private static func frontMask(_ path: CGPath, bounds: CGRect, columns: Int, rows: Int) -> [UInt8]? {
        var bitmap = [UInt8](repeating: 0, count: columns * rows)
        bitmap.withUnsafeMutableBytes { data in
            guard let context = CGContext(data: data.baseAddress, width: columns, height: rows, bitsPerComponent: 8,
                                          bytesPerRow: columns, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.setShouldAntialias(false)
            // Quartz puts device y = 0 in the last bitmap row; the mask uses top-left coordinates.
            context.translateBy(x: 0, y: CGFloat(rows))
            context.scaleBy(x: CGFloat(columns) / bounds.width, y: -CGFloat(rows) / bounds.height)
            context.translateBy(x: -bounds.minX, y: -bounds.minY)
            context.addPath(path)
            context.setFillColor(gray: 1, alpha: 1)
            context.fillPath()
        }
        // Isolated valve tips can fall outside the front. A mask split into substantial pieces
        // (for example by furniture) cannot establish that the complete front is visible.
        let count = bitmap.filter { $0 != 0 }.count
        guard count * 2 >= bitmap.count else { return nil }
        for start in bitmap.indices where bitmap[start] != 0 {
            var connected = [start], index = 0
            bitmap[start] = 0
            while index < connected.count {
                let i = connected[index], row = i / columns
                index += 1
                for next in [i - 1, i + 1, i - columns, i + columns] where bitmap.indices.contains(next) && bitmap[next] != 0 {
                    if abs(next - i) == 1 && next / columns != row { continue }
                    bitmap[next] = 0
                    connected.append(next)
                }
            }
            if connected.count * 10 >= count * 9 {
                var front = [UInt8](repeating: 0, count: bitmap.count)
                for i in connected { front[i] = 1 }
                return front
            }
        }
        return nil
    }
}

private struct FrontSample {
    let ray: SIMD3<Float>
    let depth: Float?
}

private struct FrontPlane {
    /// For an optical-axis depth z and a calibrated ray r, dot(coefficients, r) = 1/z.
    let coefficients: SIMD3<Float>

    init?(samples: [FrontSample]) {
        let data = samples.compactMap { sample -> SIMD3<Float>? in
            guard let z = sample.depth, z >= 0.15, z <= 8 else { return nil }
            return SIMD3(sample.ray.x, sample.ray.y, 1 / z)
        }
        guard data.count >= 30 else { return nil }
        let mean = data.reduce(.zero, +) / Float(data.count)
        var xx: Float = 0, yy: Float = 0, xy: Float = 0, xz: Float = 0, yz: Float = 0
        for point in data {
            let d = point - mean
            xx += d.x * d.x
            yy += d.y * d.y
            xy += d.x * d.y
            xz += d.x * d.z
            yz += d.y * d.z
        }
        let determinant = xx * yy - xy * xy
        guard determinant > 1e-8 else { return nil }
        let a = (xz * yy - yz * xy) / determinant, b = (yz * xx - xz * xy) / determinant
        coefficients = SIMD3(a, b, a * mean.x + b * mean.y - mean.z)
    }

    func supports(_ sample: FrontSample) -> Bool {
        guard let z = sample.depth, z >= 0.15, z <= 8 else { return false }
        let residual = abs(1 / simd_dot(coefficients, sample.ray) - z)
        return residual < min(0.045, max(0.018, 0.012 * z))
    }
}
