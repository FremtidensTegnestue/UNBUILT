import Foundation
import simd

/// Column-major ARKit transforms map camera coordinates (+x right, +y up, -z forward) to world metres.
struct FrameEvidence: Codable {
    static let schema = "arkit-keyframe/1"
    let epochID: UUID
    let frameTimestamp: TimeInterval
    let cameraTransform: [Float]
    let intrinsics: [Float]
    let sensorWidth: Int
    let sensorHeight: Int
    /// EXIF transform applied to sensor pixels when writing the upright JPEG.
    let sensorToUpright: UInt32
    let geometryPath: String?
    var depthPath: String?
    var depthStatus: String?
    var frameSemantics: UInt?
    /// Portion of the upright image visible in the viewfinder at capture time.
    var visibleImageRect: CGRect?

    func depthPath(roomID: UUID, photoID: UUID) -> String {
        "spatial/\(roomID.uuidString)/\(epochID.uuidString)/\(photoID.uuidString).depth.json"
    }
}

/// A calibrated line of sight. A wall intersection describes its backdrop, never the object's measured position.
struct DetectionRay: Codable, Hashable {
    let epochID: UUID
    let originMeters: SIMD3<Float>
    let directionUnit: SIMD3<Float>
    var intersectedWallID: UUID?
    var wallIntersectionMeters: SIMD3<Float>?
    /// A finite wall-local bounding rectangle in world metres, starting along the horizontal edge.
    var wallCorners: [SIMD3<Float>]?
}

struct SpatialLocation: Codable, Hashable {
    let epochID: UUID
    let worldMeters: SIMD3<Float>
    let method: String
    var wallID: UUID?
    var surfaceID: UUID?
    var wallLabel: String { wallID.map { "Væg " + $0.uuidString.prefix(6) } ?? "" }
}

struct ScanSurface: Codable {
    let id: UUID
    let category: String
    let parentID: UUID?
    let confidence: String
    let dimensionsMeters: SIMD3<Float>
    let transform: [Float]
    let isCurved: Bool
    var polygon: [SIMD3<Float>] = []
    var curve: ScanCurve?

    var center: SIMD3<Float>? { matrix?.columns.3.xyz }
    var matrix: simd_float4x4? { simd_float4x4(columnMajor: transform) }

    /// Distance to a finite, vertical RoomPlan surface. Curved walls need a different intersection model.
    func distance(to point: SIMD3<Float>) -> Float? {
        guard !isCurved, let matrix else { return nil }
        let local = (matrix.inverse * SIMD4(point, 1)).xyz
        guard abs(local.x) <= dimensionsMeters.x / 2 + 0.05,
              abs(local.y) <= dimensionsMeters.y / 2 + 0.05 else { return nil }
        return abs(local.z)
    }
}

struct ScanCurve: Codable {
    let centerMeters: SIMD2<Float>
    let radiusMeters: Float
    let startRadians: Double
    let endRadians: Double
}

struct RoomGeometry: Codable {
    enum Stage { case live, final }

    let schema: String
    let epochID: UUID
    let roomID: UUID
    let updatedAt: Date
    let surfaces: [ScanSurface]
}

struct RoomGeometryReference: Codable, Equatable {
    let epochID: UUID
    let assetPath: String
}

/// Row-major native depth pixels, high-confidence optical-axis depths only. Zero denotes missing depth.
struct KeyframeDepth: Codable {
    let schema: String
    let width: Int
    let height: Int
    let millimetersLE: Data
    var method: String?

    func meters(x: Int, y: Int) -> Float? {
        guard x >= 0, x < width, y >= 0, y < height,
              width > 0, height > 0, width <= 4096, height <= 4096,
              millimetersLE.count == width * height * 2 else { return nil }
        let i = (y * width + x) * 2
        let mm = Int(millimetersLE[i]) + 256 * Int(millimetersLE[i + 1])
        return mm > 0 ? Float(mm) / 1000 : nil
    }
}

extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}

extension simd_float4x4 {
    init?(columnMajor values: [Float]) {
        guard values.count == 16, values.allSatisfy(\.isFinite) else { return nil }
        func column(_ i: Int) -> SIMD4<Float> { SIMD4(values[i], values[i + 1], values[i + 2], values[i + 3]) }
        self.init(columns: (column(0), column(4), column(8), column(12)))
    }
    var columnMajor: [Float] { (0..<4).flatMap { i in [self[i].x, self[i].y, self[i].z, self[i].w] } }
}

struct SpatialProjector {
    static let version = 2
    let frame: FrameEvidence
    let depth: KeyframeDepth?
    let surfaces: [ScanSurface]

    func calibrated(_ detection: Detection) -> Detection {
        var result = detection
        result.viewRay = viewRay(for: detection) ?? detection.viewRay
        result.spatial = detection.spatial ?? location(for: detection)
        result.projectionVersion = Self.version
        return result
    }

    /// Inverse of the physical rotation applied to the saved image. Coordinates use a top-left origin.
    static func sensorPoint(_ point: CGPoint, orientation: UInt32) -> CGPoint? {
        CameraImageRotation(rawValue: orientation).map { point.applying($0.uprightToSensor) }
    }

    func ray(_ point: CGPoint) -> SIMD3<Float>? {
        let k = frame.intrinsics
        guard k.count == 9, k[0] > 0, k[4] > 0, let sensor = Self.sensorPoint(point, orientation: frame.sensorToUpright)
        else { return nil }
        return SIMD3((Float(sensor.x) * Float(frame.sensorWidth) - k[6]) / k[0],
                     -(Float(sensor.y) * Float(frame.sensorHeight) - k[7]) / k[4], -1)
    }

    func viewRay(for detection: Detection) -> DetectionRay? {
        let center = CGPoint(x: detection.box.midX, y: detection.box.midY)
        guard let pose = simd_float4x4(columnMajor: frame.cameraTransform), let sensorRay = ray(center) else { return nil }
        let origin = pose.columns.3.xyz
        let direction = simd_normalize((pose * SIMD4(sensorRay, 0)).xyz)
        var nearest: (id: UUID, distance: Float)?
        for surface in surfaces where surface.category == "wall" && surface.confidence != "low" && !surface.isCurved {
            guard let matrix = surface.matrix else { continue }
            let normal = matrix.columns.2.xyz
            let denominator = simd_dot(normal, direction)
            guard abs(denominator) > 0.2 else { continue }
            let distance = simd_dot(normal, matrix.columns.3.xyz - origin) / denominator
            guard distance > 0.15, distance < 10, distance < nearest?.distance ?? .infinity,
                  surface.distance(to: origin + distance * direction) != nil else { continue }
            nearest = (surface.id, distance)
        }
        let wall = nearest.flatMap { hit in surfaces.first { $0.id == hit.id } }
        return DetectionRay(epochID: frame.epochID, originMeters: origin, directionUnit: direction,
                            intersectedWallID: nearest?.id, wallIntersectionMeters: nearest.map { origin + $0.distance * direction },
                            wallCorners: wall.flatMap { footprint(detection.box, on: $0, pose: pose) })
    }

    private func footprint(_ box: CGRect, on surface: ScanSurface, pose: simd_float4x4) -> [SIMD3<Float>]? {
        guard let matrix = surface.matrix else { return nil }
        let inverse = matrix.inverse
        let origin = (inverse * pose.columns.3).xyz
        var left = Float.infinity, right = -Float.infinity, bottom = Float.infinity, top = -Float.infinity
        for x in [box.minX, box.maxX] {
            for y in [box.minY, box.maxY] {
                guard let r = ray(CGPoint(x: x, y: y)) else { return nil }
                let d = (inverse * (pose * SIMD4(r, 0))).xyz
                guard abs(d.z) > 0.1 else { return nil }
                let t = -origin.z / d.z
                guard t > 0.15, t < 12 else { return nil }
                let hit = origin + t * d
                left = min(left, hit.x); right = max(right, hit.x)
                bottom = min(bottom, hit.y); top = max(top, hit.y)
            }
        }
        let half = surface.dimensionsMeters / 2
        left = max(-half.x, left); right = min(half.x, right)
        bottom = max(-half.y, bottom); top = min(half.y, top)
        guard left < right, bottom < top else { return nil }
        return [SIMD2(left, bottom), SIMD2(right, bottom), SIMD2(right, top), SIMD2(left, top)].map {
            (matrix * SIMD4($0.x, $0.y, 0, 1)).xyz
        }
    }

    /// Reproject a candidate opening and require overlap with the actual upright detection.
    private func silhouetteAgrees(_ surface: ScanSurface, cameraFromWorld: simd_float4x4, box: CGRect) -> Bool {
        guard let matrix = surface.matrix, let rotation = CameraImageRotation(rawValue: frame.sensorToUpright) else { return false }
        let k = frame.intrinsics
        let sensorToUpright = rotation.uprightToSensor.inverted()
        var corners: [CGPoint] = []
        for signX: Float in [-0.5, 0.5] {
            for signY: Float in [-0.5, 0.5] {
                let local = SIMD4(surface.dimensionsMeters.x * signX, surface.dimensionsMeters.y * signY, 0, 1)
                let camera = cameraFromWorld * (matrix * local)
                guard -camera.z > 0.1 else { return false }
                let u = (k[0] * camera.x / -camera.z + k[6]) / Float(frame.sensorWidth)
                let v = (k[7] - k[4] * camera.y / -camera.z) / Float(frame.sensorHeight)
                corners.append(CGPoint(x: CGFloat(u), y: CGFloat(v)).applying(sensorToUpright))
            }
        }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return false }
        let projected = CGRect(x: left, y: top, width: right - left, height: bottom - top)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        let intersection = projected.intersection(box)
        guard !intersection.isNull, !projected.isNull else { return false }
        let overlap = intersection.width * intersection.height
        let union = projected.width * projected.height + box.width * box.height - overlap
        return union > 0 && overlap / union >= 0.25
    }

    func location(for detection: Detection) -> SpatialLocation? {
        let box = detection.box
        let center = CGPoint(x: box.midX, y: box.midY)
        guard let pose = simd_float4x4(columnMajor: frame.cameraTransform), let direction = ray(center) else { return nil }
        let origin = pose.columns.3.xyz
        let worldDirection = (pose * SIMD4(direction, 0)).xyz
        let candidateSurfaces = surfaces.filter { $0.category == detection.label && $0.confidence != "low" }

        // A ray may supply component geometry only when a matching RoomPlan door/window bounds the hit.
        let structuralHits: [(surface: ScanSurface, depth: Float)] = candidateSurfaces.compactMap { surface in
            guard let matrix = surface.matrix, !surface.isCurved,
                  silhouetteAgrees(surface, cameraFromWorld: pose.inverse, box: box) else { return nil }
            let normal = matrix.columns.2.xyz
            let denominator = simd_dot(normal, worldDirection)
            guard abs(denominator) > 0.2 else { return nil }
            let distance = simd_dot(normal, matrix.columns.3.xyz - origin) / denominator
            guard distance > 0.15, distance < 8, surface.distance(to: origin + distance * worldDirection) != nil
            else { return nil }
            return (surface, distance)
        }.sorted { $0.depth < $1.depth }

        if let distance = reliableDepth(in: box) {
            let position = origin + distance * worldDirection
            let matching = structuralHits.filter { abs($0.depth - distance) < 0.18 }
            let structural = matching.count == 1 ? matching[0].surface : nil
            let wall = surfaces.compactMap { surface -> (UUID, Float)? in
                guard surface.category == "wall", surface.confidence != "low",
                      let d = surface.distance(to: position), d < 0.35 else { return nil }
                return (surface.id, d)
            }.min { $0.1 < $1.1 }
            return SpatialLocation(epochID: frame.epochID, worldMeters: position, method: depth?.method ?? "scene-depth",
                                   wallID: structural?.parentID ?? wall?.0, surfaceID: structural?.id)
        }
        guard detection.label == "door" || detection.label == "window", structuralHits.count == 1,
              let hit = structuralHits.first else { return nil }
        return SpatialLocation(epochID: frame.epochID, worldMeters: origin + hit.depth * worldDirection,
                               method: "roomplan-surface", wallID: hit.surface.parentID, surfaceID: hit.surface.id)
    }

    private func reliableDepth(in box: CGRect) -> Float? {
        guard let depth, depth.schema == "lidar-depth-mm/1" else { return nil }
        guard let center = Self.sensorPoint(CGPoint(x: box.midX, y: box.midY), orientation: frame.sensorToUpright),
              let centerDepth = depth.meters(x: Int(center.x * CGFloat(depth.width)), y: Int(center.y * CGFloat(depth.height))) else { return nil }
        var values: [Float] = []
        var pixels = Set<Int>()
        for x in 0..<5 {
            for y in 0..<5 {
                let upright = CGPoint(x: box.minX + box.width * (0.25 + 0.125 * Double(x)),
                                      y: box.minY + box.height * (0.25 + 0.125 * Double(y)))
                guard let sensor = Self.sensorPoint(upright, orientation: frame.sensorToUpright) else { continue }
                let sx = Int(sensor.x * CGFloat(depth.width)), sy = Int(sensor.y * CGFloat(depth.height))
                guard pixels.insert(sy * depth.width + sx).inserted, let z = depth.meters(x: sx, y: sy) else { continue }
                values.append(z)
            }
        }
        guard values.count >= 5, values.count * 2 >= pixels.count else { return nil }
        values.sort()
        let middle = values[values.count / 2]
        let scatter = values[3 * values.count / 4] - values[values.count / 4]
        let tolerance = max(0.10, middle * 0.05)
        return scatter < tolerance && abs(centerDepth - middle) < tolerance ? middle : nil
    }
}

extension LocalMotor {
    func spatialURL(for path: String) throws -> URL {
        let components = path.components(separatedBy: "/")
        guard components.count == 4, components[0] == "spatial",
              UUID(uuidString: components[1]) != nil, UUID(uuidString: components[2]) != nil,
              components[3] == "room.json" || [".depth.json", ".room.json"].contains(where: { suffix in
                  components[3].hasSuffix(suffix) && UUID(uuidString: String(components[3].dropLast(suffix.count))) != nil
              }) else {
            throw MotorError("Ugyldig sti til rummet.")
        }
        return directory.appendingPathComponent(path)
    }

    func writeSpatial<T: Encodable>(_ value: T, at path: String) throws {
        try writeSpatialData(JSONEncoder().encode(value), at: path)
    }

    func writeSpatialData(_ data: Data, at path: String) throws {
        let url = try spatialURL(for: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    func projector(for photo: MotorPhoto) throws -> SpatialProjector? {
        guard photo.metadata?.schema == "field-photo/1",
              let metadata = try photo.metadata?.decode(PhotoCaptureMetadata.self),
              let spatial = metadata.spatial, spatial.schema == FrameEvidence.schema else { return nil }
        let frame = try spatial.decode(FrameEvidence.self)
        let decoder = JSONDecoder()
        var surfaces: [ScanSurface] = []
        if let path = frame.geometryPath {
            let geometry = try decoder.decode(RoomGeometry.self, from: Data(contentsOf: spatialURL(for: path)))
            guard geometry.epochID == frame.epochID, geometry.roomID == photo.roomID,
                  geometry.schema == "roomplan-surfaces/1" else { throw MotorError("Rumgeometrien tilhører en anden scanning.") }
            surfaces = geometry.surfaces
        } else if metadata.source != PhotoCaptureMetadata.cameraSource {
            throw MotorError("Scanningen mangler et koordinatsystem.")
        }
        let expected = frame.depthPath(roomID: photo.roomID, photoID: photo.id)
        let depth: KeyframeDepth? = try frame.depthPath.flatMap { path in
            guard path.caseInsensitiveCompare(expected) == .orderedSame else { return nil }
            return try decoder.decode(KeyframeDepth.self, from: Data(contentsOf: spatialURL(for: path)))
        }
        return SpatialProjector(frame: frame, depth: depth, surfaces: surfaces)
    }
}

extension FieldBook {
    /// Live snapshots provide calibration and crash recovery. RoomPlan can still move or discard openings.
    @MainActor
    func saveRoomGeometry(_ geometry: RoomGeometry, projectID: UUID, stage: RoomGeometry.Stage = .final,
                          revertingTo previous: RoomGeometry? = nil) throws {
        guard let motor, let room = room(projectID, geometry.roomID) else { throw MotorError("Rummet kunne ikke åbnes.") }
        let reference = RoomGeometryReference(epochID: geometry.epochID,
            assetPath: "spatial/\(room.id.uuidString)/\(geometry.epochID.uuidString)/room.json")
        try motor.writeSpatial(geometry, at: reference.assetPath)
        if stage == .live, room.geometry?.contains(reference) == true { return }
        do {
            try projectGeometry(reference, surfaces: stage == .live ? [] : geometry.surfaces, room: room, projectID: projectID)
        } catch {
            if let previous { try motor.writeSpatial(previous, at: reference.assetPath) }
            throw error
        }
    }

    /// On launch no scan is active. The last durable snapshot is authoritative even after an interruption.
    func restoreRoomGeometry() throws {
        guard let motor else { return }
        for project in projects {
            for room in project.rooms {
                for reference in room.geometry ?? [] {
                    let bytes = try Data(contentsOf: motor.spatialURL(for: reference.assetPath))
                    let geometry = try JSONDecoder().decode(RoomGeometry.self, from: bytes)
                    guard geometry.schema == "roomplan-surfaces/1", geometry.roomID == room.id,
                          geometry.epochID == reference.epochID else {
                        throw MotorError("Den gemte geometri tilhører en anden rumscanning.")
                    }
                    try registerSavedOpenings(geometry, projectID: project.id)
                }
            }
        }
    }

    func registerSavedOpenings(_ geometry: RoomGeometry, projectID: UUID) throws {
        guard let room = room(projectID, geometry.roomID),
              let reference = room.geometry?.first(where: { $0.epochID == geometry.epochID }) else {
            throw MotorError("Den gemte geometri tilhører en anden rumscanning.")
        }
        try projectGeometry(reference, surfaces: geometry.surfaces, room: room, projectID: projectID)
    }

    private func projectGeometry(_ reference: RoomGeometryReference, surfaces: [ScanSurface], room: Room, projectID: UUID) throws {
        var parts = room.allSources
        var next = Int(nextPartID(prefix: "G").dropFirst(2)) ?? 1
        let deleted = Set(room.deletedSurfaces ?? [])
        for surface in surfaces where surface.category == "door" || surface.category == "window" {
            guard surface.confidence != "low", let center = surface.center,
                  !deleted.contains(RoomSurfaceID(epochID: reference.epochID, surfaceID: surface.id)) else { continue }
            let location = SpatialLocation(epochID: reference.epochID, worldMeters: center, method: "roomplan-center",
                                          wallID: surface.parentID, surfaceID: surface.id)
            let width = (Double(surface.dimensionsMeters.x) * 1000).rounded() / 10
            if let index = parts.firstIndex(where: { $0.geometry?.epochID == reference.epochID && $0.geometry?.surfaceID == surface.id }) {
                if parts[index].wall == parts[index].geometry?.wallLabel { parts[index].wall = location.wallLabel }
                parts[index].geometry = location
                parts[index].geometryCategory = surface.category
                if parts[index].widthSource == "Estimat · RoomPlan" { parts[index].width = width }
            } else {
                let name = surface.category == "door" ? "Dør" : "Vindue"
                parts.append(Part(id: String(format: "G-%03d", next), name: name,
                                  wall: location.wallLabel,
                                  position: "", kind: name, typeSource: "Rumforslag · RoomPlan", width: width,
                                  widthSource: "Estimat · RoomPlan", condition: "Ikke vurderet", geometry: location, geometryCategory: surface.category))
                next += 1
            }
        }
        let references = room.geometry ?? []
        guard parts != room.allSources || !references.contains(reference) else { return }
        guard updateRoom(projectID, room.id, { updated in
            updated.replaceSources(parts)
            if !references.contains(reference) { updated.geometry = references + [reference] }
        }) else { throw MotorError(storageError ?? "Rumgeometrien kunne ikke gemmes.") }
    }
}
