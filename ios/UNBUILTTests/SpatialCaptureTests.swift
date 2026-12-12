import ImageIO
import AVFoundation
import CoreImage
import UIKit
import XCTest
@testable import UNBUILT
import simd
#if !targetEnvironment(simulator)
import ARKit
#endif

final class SpatialCaptureTests: XCTestCase {
    let epoch = UUID()

    @MainActor
    func testNewPhotoRoomRequestsStillCameraOnceAndReturnsToTheSameRoom() {
        let projectID = UUID(), roomID = UUID()
        let roomPath: [Route] = [.project(projectID), .scan(projectID, roomID)]
        for available in [false, true] {
            for authorization: AVAuthorizationStatus in [.authorized, .notDetermined, .denied, .restricted] {
                let navigation = Navigation()
                navigation.push(.project(projectID))
                let canOpen = PhotoAcquisition.canOpenCamera(available: available, authorization: authorization)
                navigation.openNewRoomWithPhoto(projectID: projectID, roomID: roomID, canOpenCamera: canOpen)
                XCTAssertEqual(navigation.path, roomPath)
                XCTAssertFalse(navigation.takeRoomCameraRequest(projectID: projectID, roomID: UUID()))
                XCTAssertEqual(navigation.takeRoomCameraRequest(projectID: projectID, roomID: roomID),
                               available && [.authorized, .notDetermined].contains(authorization))
                XCTAssertFalse(navigation.takeRoomCameraRequest(projectID: projectID, roomID: roomID))
                XCTAssertEqual(navigation.path, roomPath)
            }
        }
        let navigation = Navigation()
        navigation.push(.project(projectID))
        navigation.openNewRoomWithPhoto(projectID: projectID, roomID: roomID, canOpenCamera: true)
        _ = navigation.path.popLast()
        navigation.push(.scan(projectID, roomID))
        XCTAssertFalse(navigation.takeRoomCameraRequest(projectID: projectID, roomID: roomID))
    }

    @MainActor
    func testNewRoomOpensScannerOnlyWhenCameraCanStartAndReturnsToSavedRoom() {
        let projectID = UUID(), roomID = UUID()
        let roomPath: [Route] = [.project(projectID), .scan(projectID, roomID)]
        for supported in [false, true] {
            for authorization: AVAuthorizationStatus in [.notDetermined, .authorized, .denied, .restricted] {
                let navigation = Navigation()
                navigation.push(.project(projectID))
                let canOpen = RoomScannerSheet.canOpen(supported: supported, authorization: authorization)
                navigation.openNewRoom(projectID: projectID, roomID: roomID, startScanner: canOpen)
                if supported && [.notDetermined, .authorized].contains(authorization) {
                    XCTAssertEqual(navigation.path, roomPath + [.roomScanner(projectID, roomID)])
                    _ = navigation.path.popLast()
                }
                XCTAssertEqual(navigation.path, roomPath)
                navigation.push(.part(projectID, roomID, "M-001"))
                _ = navigation.path.popLast()
                XCTAssertEqual(navigation.path, roomPath)
            }
        }
    }

    private func transform(_ x: Float = 0, _ y: Float = 0, _ z: Float = 0) -> [Float] {
        var pose = matrix_identity_float4x4
        pose.columns.3 = SIMD4(x, y, z, 1)
        return pose.columnMajor
    }
    private func makeFrame(geometryPath: String = "") -> FrameEvidence {
        FrameEvidence(epochID: epoch, frameTimestamp: 12, cameraTransform: transform(1, 2, 3),
                      intrinsics: [50, 0, 0, 0, 50, 0, 50, 40, 1],
                      sensorWidth: 100, sensorHeight: 80, sensorToUpright: 6, geometryPath: geometryPath)
    }
    private func surface(_ category: String, _ id: UUID, _ parent: UUID? = nil, width: Float = 4,
                         x: Float = 1, confidence: String = "high") -> ScanSurface {
        ScanSurface(id: id, category: category, parentID: parent, confidence: confidence,
                    dimensionsMeters: SIMD3(width, 3, 0), transform: transform(x, 2, 0.9), isCurved: false)
    }
    private func detection(_ label: String, box: CGRect = CGRect(x: 0.15, y: 0.6, width: 0.2, height: 0.2)) -> Detection {
        Detection(index: 0, label: label, confidence: 0.9, box: box)
    }

    func testPortraitDetectionUsesAlignedSensorDepthAndTranslatedCamera() throws {
        var mm = [UInt16](repeating: 0, count: 100 * 80)
        for y in 53...68 { for x in 60...80 { mm[y * 100 + x] = UInt16(2000).littleEndian } }
        let depth = KeyframeDepth(schema: "lidar-depth-mm/1", width: 100, height: 80,
                                  millimetersLE: mm.withUnsafeBytes { Data($0) })
        let wall = UUID()
        let projector = SpatialProjector(frame: makeFrame(), depth: depth, surfaces: [surface("wall", wall)])
        let result = try XCTUnwrap(projector.location(for: detection("radiator")))
        XCTAssertEqual(result.worldMeters.x, 1.8, accuracy: 0.001)
        XCTAssertEqual(result.worldMeters.y, 1.2, accuracy: 0.001)
        XCTAssertEqual(result.worldMeters.z, 1, accuracy: 0.001)
        XCTAssertEqual(result.wallID, wall)
        XCTAssertEqual(result.epochID, epoch)
        XCTAssertEqual(result.method, "scene-depth")
        XCTAssertNil(projector.location(for: detection("radiator", box: CGRect(x: 0.6, y: 0.1, width: 0.15, height: 0.15))))
    }

    func testLandscapeViewCropAndSavedPixelsUseTheSameOffCenterDepth() throws {
        let viewport = CGSize(width: 120, height: 60)
        let geometry = try XCTUnwrap(CameraViewGeometry(interfaceOrientation: .landscapeLeft, viewport: viewport))
        XCTAssertEqual(geometry.rotation.angle, 180)
        XCTAssertEqual(geometry.rotation.rawValue, CGImagePropertyOrientation.down.rawValue)
        let stamp = LivePartFrame(timestamp: 12, camera: matrix_identity_float4x4, viewport: viewport,
                                  displayTransform: CGAffineTransform(a: -1, b: 0, c: 0, d: -1.6, tx: 1, ty: 1.3),
                                  rotation: geometry.rotation)
        let stillImageRect = geometry.aspectFilledImageRect(sensorSize: CGSize(width: 100, height: 80))
        let arImageRect = CGRect(x: 0, y: 0, width: 1, height: 1).applying(stamp.uprightToView)
        XCTAssertEqual(arImageRect.minX, stillImageRect.minX, accuracy: 0.0001)
        XCTAssertEqual(arImageRect.minY, stillImageRect.minY, accuracy: 0.0001)
        XCTAssertEqual(arImageRect.width, stillImageRect.width, accuracy: 0.0001)
        XCTAssertEqual(arImageRect.height, stillImageRect.height, accuracy: 0.0001)
        XCTAssertEqual(stamp.visibleImageRect.minY, 0.1875, accuracy: 0.0001)
        XCTAssertEqual(stamp.visibleImageRect.maxY, 0.8125, accuracy: 0.0001)
        let box = CGRect(x: 0.22, y: 0.20, width: 0.16, height: 0.10)
        XCTAssertTrue(stamp.visibleImageRect.contains(box))
        let landmark = CGPoint(x: box.midX, y: box.midY).applying(stamp.uprightToView)
        XCTAssertEqual(landmark.x, 36, accuracy: 0.0001)
        XCTAssertEqual(landmark.y, 6, accuracy: 0.0001)

        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 100, 80, kCVPixelFormatType_32BGRA,
                                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer), kCVReturnSuccess)
        let pixels = try XCTUnwrap(buffer)
        let context = CIContext()
        let accent = CIImage(color: .red).cropped(to: CGRect(x: 62, y: 16, width: 16, height: 8))
        let sensor = accent.composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 80)))
        context.render(sensor, to: pixels)
        let upright = stamp.rotation.uprightImage(pixels)
        XCTAssertEqual(upright.extent.size, CGSize(width: 100, height: 80))
        let jpeg = try XCTUnwrap(context.jpegRepresentation(of: upright, colorSpace: CGColorSpaceCreateDeviceRGB(), options: [:]))
        let savedImage = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let saved = try XCTUnwrap(CGImageSourceCreateImageAtIndex(savedImage, 0, nil))
        let color = try XCTUnwrap(saved.cropping(to: CGRect(x: 30, y: 20, width: 1, height: 1)))
        var rgba = [UInt8](repeating: 0, count: 4)
        try rgba.withUnsafeMutableBytes { bytes in
            let rgb = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                              bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            rgb.draw(color, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        XCTAssertGreaterThan(Int(rgba[0]), 200)
        XCTAssertLessThan(Int(rgba[1]), 70)
        XCTAssertEqual(try DetectorFrame(camera: pixels, rotation: stamp.rotation).content,
                       CGRect(x: 0, y: 64, width: 640, height: 512))

        var mm = [UInt16](repeating: 0, count: 100 * 80)
        for y in 53...68 { for x in 60...80 { mm[y * 100 + x] = UInt16(2000).littleEndian } }
        let depth = KeyframeDepth(schema: "lidar-depth-mm/1", width: 100, height: 80,
                                  millimetersLE: mm.withUnsafeBytes { Data($0) })
        let frame = FrameEvidence(epochID: epoch, frameTimestamp: stamp.timestamp, cameraTransform: transform(1, 2, 3),
                                  intrinsics: [50, 0, 0, 0, 50, 0, 50, 40, 1], sensorWidth: 100, sensorHeight: 80,
                                  sensorToUpright: stamp.rotation.rawValue, geometryPath: "",
                                  visibleImageRect: stamp.visibleImageRect)
        let projector = SpatialProjector(frame: frame, depth: depth, surfaces: [])
        let position = try XCTUnwrap(projector.location(for: detection("radiator", box: box)))
        XCTAssertEqual(position.worldMeters.x, 1.8, accuracy: 0.001)
        XCTAssertEqual(position.worldMeters.y, 1.2, accuracy: 0.001)
        XCTAssertEqual(position.worldMeters.z, 1, accuracy: 0.001)
    }

    func testAbsentDepthCanUseOnlyUnambiguousMatchingStructuralSurface() throws {
        let wall = UUID(), door = UUID()
        let surfaces = [surface("wall", wall), surface("door", door, wall, width: 0.9)]
        let observedDoor = detection("door", box: CGRect(x: 0.08, y: 0.39, width: 0.84, height: 0.22))
        let projector = SpatialProjector(frame: makeFrame(), depth: nil, surfaces: surfaces)
        XCTAssertNil(projector.location(for: detection("radiator")))
        let calibrated = try XCTUnwrap(projector.viewRay(for: detection("radiator")))
        XCTAssertEqual(calibrated.originMeters, SIMD3(1, 2, 3))
        XCTAssertEqual(simd_length(calibrated.directionUnit), 1, accuracy: 0.001)
        XCTAssertEqual(calibrated.intersectedWallID, wall)
        XCTAssertEqual(try XCTUnwrap(calibrated.wallIntersectionMeters).z, 0.9, accuracy: 0.001)
        XCTAssertNil(projector.location(for: detection("window")))
        let result = try XCTUnwrap(projector.location(for: observedDoor))
        XCTAssertEqual(result.wallID, wall)
        XCTAssertEqual(result.surfaceID, door)
        XCTAssertEqual(result.worldMeters.z, 0.9, accuracy: 0.001)
        XCTAssertEqual(result.method, "roomplan-surface")
        let ambiguous = SpatialProjector(frame: makeFrame(), depth: nil, surfaces: surfaces + [surface("door", UUID(), wall, width: 0.9)])
        XCTAssertNil(ambiguous.location(for: observedDoor))
        XCTAssertNil(projector.location(for: detection("door", box: CGRect(x: 0.45, y: 0.45, width: 0.06, height: 0.06))))
    }

    @MainActor
    func testRoomCameraDepthFollowsTheDurableCapture() async throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: directory) }
        func open() -> FieldBook { FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil) }
        let original = try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg")))
        let depth = KeyframeDepth(schema: "lidar-depth-mm/1", width: 1, height: 1,
                                  millimetersLE: Data([208, 7]), method: "scene-depth")
        let sidecar = try JSONEncoder().encode(depth)
        func metadata(roomID: UUID, id: UUID, geometryPath: String? = nil) throws -> (PhotoCaptureMetadata, String) {
            var frame = FrameEvidence(epochID: epoch, frameTimestamp: 12, cameraTransform: transform(),
                                      intrinsics: [50, 0, 0, 0, 50, 0, 50, 40, 1],
                                      sensorWidth: 100, sensorHeight: 80, sensorToUpright: 6, geometryPath: geometryPath)
            let path = frame.depthPath(roomID: roomID, photoID: id)
            frame.depthPath = path
            frame.depthStatus = "scene-depth"
            let source = geometryPath == nil ? PhotoCaptureMetadata.cameraSource : PhotoCaptureMetadata.roomScanSource
            return (PhotoCaptureMetadata(source: source,
                                         spatial: try MotorPayload(schema: FrameEvidence.schema, value: frame)), path)
        }

        let projectID: UUID, roomID: UUID, depthPath: String
        let id = UUID()
        let blocked = directory.appendingPathComponent("originals/.\(id.uuidString).partial")
        do {
            let book = open()
            let pid = try XCTUnwrap(book.projects.last?.id), rid = try XCTUnwrap(book.startRoom(pid))
            projectID = pid
            roomID = rid
            let motor = try XCTUnwrap(book.motor)
            let (capture, path) = try metadata(roomID: rid, id: id)
            depthPath = path
            // Block file publication after the motor has committed the original to its capture journal.
            try files.createDirectory(at: blocked, withIntermediateDirectories: true)
            do {
                try await book.ingest(original, photoID: id, projectID: pid, roomID: rid,
                                      fileExtension: "jpg", metadata: capture, depthSidecar: sidecar)
                XCTFail("Den blokerede original kunne ikke publiceres.")
            } catch {
                XCTAssertTrue(try motor.captureExists(photoID: id))
                XCTAssertEqual(book.pendingCaptures, [PendingCapture(photoID: id, roomID: rid)])
                XCTAssertTrue(try motor.jobs(roomID: rid).isEmpty)
                XCTAssertFalse(files.fileExists(atPath: try motor.spatialURL(for: path).path))
                XCTAssertFalse(files.fileExists(atPath: directory.appendingPathComponent("originals/\(id.uuidString).jpg").path))
            }
            do {
                try await book.ingest(original, photoID: id, projectID: pid, roomID: rid,
                                      fileExtension: "jpg", metadata: capture, depthSidecar: sidecar + Data([32]))
                XCTFail("En anden dybdefil kunne ikke overtage den afbrudte optagelse.")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("different capture is awaiting registration"))
            }
        }
        let reopened = open()
        XCTAssertNil(reopened.storageError)
        let staged = PendingCapture(photoID: id, roomID: roomID)
        XCTAssertEqual(reopened.pendingCaptures, [staged])
        try await reopened.retryPendingCaptures()
        XCTAssertEqual(reopened.pendingCaptures, [staged])
        XCTAssertTrue(reopened.updateRoom(projectID, roomID) { $0.name = "Depot" })
        let motor = try XCTUnwrap(reopened.motor)
        let otherRoom = try XCTUnwrap(reopened.startRoom(projectID))
        let otherID = UUID()
        let otherPath = "spatial/\(otherRoom.uuidString)/\(epoch.uuidString)/\(otherID.uuidString).room.json"
        let (other, otherDepth) = try metadata(roomID: otherRoom, id: otherID, geometryPath: otherPath)
        let geometryBytes = try JSONEncoder().encode(RoomGeometry(schema: "roomplan-surfaces/1", epochID: epoch,
                                                                   roomID: otherRoom, updatedAt: Date(), surfaces: []))
        try await reopened.ingest(original, photoID: otherID, projectID: projectID, roomID: otherRoom,
                                  metadata: other, depthSidecar: sidecar, geometrySidecar: geometryBytes)
        XCTAssertEqual(try Data(contentsOf: motor.spatialURL(for: otherPath)), geometryBytes)
        XCTAssertEqual(try Data(contentsOf: motor.spatialURL(for: otherDepth)), sidecar)
        try await reopened.resumePhotos()
        XCTAssertEqual(reopened.photoJobs[otherRoom]?.map(\.state), [.done])
        XCTAssertEqual(reopened.pendingCaptures, [staged])
        XCTAssertNil(reopened.storageError)

        try files.removeItem(at: blocked)
        try await reopened.retryPendingCaptures()
        try await reopened.retryPendingCaptures()
        XCTAssertTrue(reopened.pendingCaptures.isEmpty)
        try await reopened.resumePhotos()
        XCTAssertEqual(reopened.room(projectID, roomID)?.name, "Depot")
        XCTAssertEqual(reopened.photoJobs[roomID]?.map(\.photo.id), [id])
        XCTAssertEqual(reopened.photoJobs[otherRoom]?.map(\.attempt), [1])
        let jobs = try motor.jobs(roomID: roomID)
        XCTAssertEqual(jobs.count, 1)
        let recovered = try XCTUnwrap(jobs.first)
        XCTAssertEqual(recovered.photo.id, id)
        XCTAssertEqual(recovered.state, .done, recovered.error ?? "")
        XCTAssertEqual(try Data(contentsOf: motor.assetURL(for: recovered.photo.assetPath)), original)
        XCTAssertEqual(try Data(contentsOf: motor.spatialURL(for: depthPath)), sidecar)

        // A stale catalogue revision rejects the shutter before any original is staged.
        _ = try motor.saveCatalogue(reopened.projects, imagePackReady: reopened.imagePackReady, expectedRevision: reopened.revision)
        let staleID = UUID()
        let geometryPath = "spatial/\(roomID.uuidString)/\(epoch.uuidString)/\(staleID.uuidString).room.json"
        let (stale, stalePath) = try metadata(roomID: roomID, id: staleID, geometryPath: geometryPath)
        let geometry = RoomGeometry(schema: "roomplan-surfaces/1", epochID: epoch, roomID: roomID,
                                    updatedAt: Date(), surfaces: [])
        do {
            try await reopened.ingest(original, photoID: staleID, projectID: projectID, roomID: roomID,
                                      metadata: stale, depthSidecar: sidecar, geometrySidecar: JSONEncoder().encode(geometry))
            XCTFail("Et forældet katalog kunne ikke tage imod fotoet.")
        } catch {
            XCTAssertTrue((error as? MotorError)?.isRevisionConflict == true)
            XCTAssertFalse(try motor.captureExists(photoID: staleID))
            XCTAssertFalse(files.fileExists(atPath: try motor.spatialURL(for: stalePath).path))
            XCTAssertFalse(files.fileExists(atPath: try motor.spatialURL(for: geometryPath).path))
        }
    }

    @MainActor
    func testRealYOLOResultCarriesPerDetectionSpatialEvidenceThroughCatalogue() async throws {
        let book = FieldBook(demoOnly: true)
        let projectID = try XCTUnwrap(book.projects.last?.id)
        let roomID = try XCTUnwrap(book.startRoom(projectID))
        let motor = try XCTUnwrap(book.motor)
        let wall = ScanSurface(id: UUID(), category: "wall", parentID: nil, confidence: "high",
                               dimensionsMeters: SIMD3(8, 6, 0), transform: transform(0, 0, -2.12), isCurved: false)
        try book.saveRoomGeometry(RoomGeometry(schema: "roomplan-surfaces/1", epochID: epoch, roomID: roomID,
                                               updatedAt: Date(), surfaces: [wall]), projectID: projectID)
        let reference = try XCTUnwrap(book.room(projectID, roomID)?.geometry?.first)
        let photoID = UUID()
        let depthPath = "spatial/\(roomID.uuidString)/\(epoch.uuidString)/\(photoID.uuidString).depth.json"
        let samples = [UInt16](repeating: UInt16(2000).littleEndian, count: 100 * 80)
        let depth = KeyframeDepth(schema: "lidar-depth-mm/1", width: 100, height: 80,
                                  millimetersLE: samples.withUnsafeBytes { Data($0) })
        try motor.writeSpatial(depth, at: depthPath)
        let url = try XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg"))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let width = Float(image.width), height = Float(image.height)
        let frame = FrameEvidence(epochID: epoch, frameTimestamp: 4, cameraTransform: transform(),
                                  intrinsics: [width, 0, 0, 0, width, 0, width / 2, height / 2, 1],
                                  sensorWidth: image.width, sensorHeight: image.height, sensorToUpright: 1,
                                  geometryPath: reference.assetPath, depthPath: depthPath)
        let metadata = PhotoCaptureMetadata(source: "Test", spatial: try MotorPayload(schema: FrameEvidence.schema, value: frame))
        try await book.ingest(Data(contentsOf: url), photoID: photoID, projectID: projectID, roomID: roomID, metadata: metadata)
        let job = try XCTUnwrap(book.photoJobs[roomID]?.first)
        XCTAssertEqual(job.state, .done, job.error ?? "")
        let result = try XCTUnwrap(book.photoResults[job.id]).result.decode([Detection].self)
        XCTAssertTrue(result.allSatisfy { $0.viewRay?.epochID == epoch })
        let locations = result.filter { $0.label == "radiator" }.compactMap(\.spatial)
        XCTAssertGreaterThanOrEqual(locations.count, 2)
        XCTAssertTrue(locations.allSatisfy { $0.epochID == epoch && $0.wallID == wall.id && $0.method == "scene-depth" })
        let xs = locations.map { $0.worldMeters.x }
        XCTAssertGreaterThan((xs.max() ?? 0) - (xs.min() ?? 0), 0.5)
        let parts = try XCTUnwrap(book.room(projectID, roomID)).parts.compactMap(\.detection)
        XCTAssertEqual(parts.filter { $0.detection.label == "radiator" }.compactMap { $0.detection.spatial }, locations)
    }

    @MainActor
    private func scanAndReopen(_ capture: (FieldBook, UUID, UUID) throws -> Void) throws -> (saved: Room, reopened: Room) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func open() -> FieldBook { FieldBook(openMotor: { try LocalMotor(directory: directory) }, legacyDefaults: nil) }
        let pid: UUID, saved: Room
        do {
            let book = open()
            pid = try XCTUnwrap(book.projects.last?.id)
            let rid = try XCTUnwrap(book.startRoom(pid))
            try capture(book, pid, rid)
            saved = try XCTUnwrap(book.room(pid, rid))
        }
        let reopened = open()
        XCTAssertNil(reopened.storageError)
        return (saved, try XCTUnwrap(reopened.room(pid, saved.id)))
    }

    private func scan(_ roomID: UUID, _ surfaces: [ScanSurface], epochID: UUID? = nil) -> RoomGeometry {
        RoomGeometry(schema: "roomplan-surfaces/1", epochID: epochID ?? epoch, roomID: roomID, updatedAt: Date(), surfaces: surfaces)
    }

    @MainActor
    func testOnlyFinalOpeningsSurviveMovementRemovalAndLowerConfidence() throws {
        let moved = UUID(), removed = UUID(), uncertain = UUID(), wall = UUID()
        let (room, restored) = try scanAndReopen { book, pid, rid in
            try book.saveRoomGeometry(scan(rid, []), projectID: pid, stage: .live)
            let revision = book.revision
            let draft = scan(rid, [surface("door", moved, width: 0.83), surface("window", removed),
                                   surface("window", uncertain)])
            try book.saveRoomGeometry(draft, projectID: pid, stage: .live)
            XCTAssertEqual(book.revision, revision)
            XCTAssertTrue(try XCTUnwrap(book.room(pid, rid)).allSources.isEmpty)

            let final = scan(rid, [surface("wall", wall), surface("door", moved, wall, width: 0.92, x: 2),
                                   surface("window", uncertain, wall, confidence: "low")])
            try book.saveRoomGeometry(final, projectID: pid, stage: .final, revertingTo: draft)
        }
        XCTAssertEqual(room.allSources.compactMap { $0.geometry?.surfaceID }, [moved])
        let door = try XCTUnwrap(room.parts.first)
        XCTAssertEqual(door.geometry?.wallID, wall)
        XCTAssertEqual(door.geometry?.worldMeters.x, 2)
        XCTAssertEqual(door.width, 92)
        XCTAssertEqual(door.widthState, .estimated)
        XCTAssertEqual(restored.allSources, [door])
    }

    @MainActor
    func testPhotoKeepsItsOwnCalibrationWhenFinalRoomHasNoOpenings() throws {
        let wall = UUID(), door = UUID(), photoID = UUID()
        let (saved, restored) = try scanAndReopen { book, pid, rid in
            let motor = try XCTUnwrap(book.motor)
            let draft = scan(rid, [surface("wall", wall), surface("door", door, wall, width: 0.9)])
            try book.saveRoomGeometry(draft, projectID: pid, stage: .live)
            let path = "spatial/\(rid.uuidString)/\(epoch.uuidString)/\(photoID.uuidString).room.json"
            let frame = try MotorPayload(schema: FrameEvidence.schema, value: makeFrame(geometryPath: path))
            let metadata = PhotoCaptureMetadata(source: PhotoCaptureMetadata.roomScanSource, spatial: frame)
            let original = try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "music-room", withExtension: "jpg")))
            try motor.captureOriginal(original, photoID: photoID, roomID: rid, fileExtension: "jpg", contentType: "public.jpeg",
                                      metadata: MotorPayload(schema: "field-photo/1", value: metadata),
                                      tasks: [PhotoAnalysis.detectionTask], geometrySidecar: JSONEncoder().encode(draft))
            try book.saveRoomGeometry(scan(rid, [surface("wall", wall)]), projectID: pid, stage: .final, revertingTo: draft)
            // A photo analysis may complete after the room snapshot has been replaced.
            let job = try XCTUnwrap(motor.claim(task: PhotoAnalysis.detectionTask.task))
            let seen = detection("door", box: CGRect(x: 0.08, y: 0.39, width: 0.84, height: 0.22))
            try motor.complete(job, result: MotorPayload(schema: PhotoAnalysis.detectionsSchema, value: [seen]))
            XCTAssertEqual(try Data(contentsOf: motor.assetURL(for: job.photo.assetPath)), original)
        }
        XCTAssertTrue(saved.allSources.isEmpty)
        XCTAssertEqual(restored.allSources.count, 1)
        let photo = try XCTUnwrap(restored.parts.first?.detection)
        XCTAssertEqual(photo.photoID, photoID)
        XCTAssertEqual(photo.detection.spatial?.surfaceID, door)
        XCTAssertEqual(photo.detection.spatial?.epochID, epoch)
    }

    @MainActor
    func testInterruptedScanRecoversOnlyLatestDraftOnLaunch() throws {
        let window = UUID()
        let (saved, restored) = try scanAndReopen { book, pid, rid in
            try book.saveRoomGeometry(scan(rid, [surface("door", UUID())]), projectID: pid, stage: .live)
            try book.saveRoomGeometry(scan(rid, [surface("window", window, width: 1.2)]), projectID: pid, stage: .live)
        }
        XCTAssertTrue(saved.allSources.isEmpty)
        XCTAssertEqual(restored.geometry?.map(\.epochID), [epoch])
        XCTAssertEqual(restored.allSources.compactMap { $0.geometry?.surfaceID }, [window])
        XCTAssertEqual(restored.parts.first?.width, 120)
    }

    @MainActor
    func testStopRegistersSavedDraftOnceAndPreservesEarlierEpochDecisions() throws {
        let door = UUID(), prior = UUID()
        let (stopped, restored) = try scanAndReopen { book, pid, rid in
            let earlier = scan(rid, [surface("door", door), surface("door", UUID(), x: 4),
                                     surface("window", UUID())], epochID: prior)
            try book.saveRoomGeometry(earlier, projectID: pid)
            let ids = try XCTUnwrap(book.room(pid, rid)).parts.map(\.id)
            guard ids.count == 3 else { return XCTFail("Forventede tre åbninger i den tidligere scanning.") }
            XCTAssertTrue(book.updateRoom(pid, rid) {
                $0.changeSource(ids[0]) { $0.width = 87; $0.widthSource = "Målt med laser" }
                $0.decide(PartPair(ids[0], ids[1]), .same)
                $0.excludeSource(ids[2], excluded: true)
            })
            let old = try XCTUnwrap(book.room(pid, rid)).allSources
            let draft = scan(rid, [surface("door", door, width: 0.9)])
            try book.saveRoomGeometry(draft, projectID: pid, stage: .live)
            XCTAssertEqual(book.room(pid, rid)?.allSources, old)
            try book.registerSavedOpenings(draft, projectID: pid)
            let room = try XCTUnwrap(book.room(pid, rid))
            XCTAssertEqual(room.allSources.filter { $0.geometry?.epochID == prior }, old)
            XCTAssertEqual(room.canonicalID(for: ids[1]), ids[0])
            XCTAssertNil(room.canonicalID(for: ids[2]))
        }
        XCTAssertEqual(stopped.allSources.filter { $0.geometry?.epochID == epoch }.map(\.width), [90])
        XCTAssertEqual(restored.allSources, stopped.allSources)
        XCTAssertEqual(restored.identity, stopped.identity)
    }

    @MainActor
    func testFailedFinalSaveRecoversUnpublishedDraftOnLaunch() throws {
        let window = UUID()
        let (saved, restored) = try scanAndReopen { book, pid, rid in
            let motor = try XCTUnwrap(book.motor)
            let draft = scan(rid, [surface("window", window)])
            try book.saveRoomGeometry(draft, projectID: pid, stage: .live)
            _ = try motor.saveCatalogue(book.projects, imagePackReady: book.imagePackReady, expectedRevision: book.revision)
            let final = scan(rid, [surface("door", UUID())])
            XCTAssertThrowsError(try book.saveRoomGeometry(final, projectID: pid, stage: .final, revertingTo: draft))
        }
        XCTAssertTrue(saved.allSources.isEmpty)
        XCTAssertEqual(restored.allSources.compactMap { $0.geometry?.surfaceID }, [window])
    }

    @MainActor
    func testRepeatedGeometryUpdatesPreserveTheOpeningIDAndWidthProvenanceAcrossReopen() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        func open() -> FieldBook { FieldBook(openMotor: { try LocalMotor(directory: dir) }, legacyDefaults: nil) }
        var book: FieldBook? = open()
        let projectID = try XCTUnwrap(book?.projects.last?.id)
        let roomID = try XCTUnwrap(book?.startRoom(projectID))
        let wall = UUID(), door = UUID()
        func geometry(_ width: Float) -> RoomGeometry {
            RoomGeometry(schema: "roomplan-surfaces/1", epochID: epoch, roomID: roomID, updatedAt: Date(),
                         surfaces: [surface("wall", wall), surface("door", door, wall, width: width)])
        }
        try book?.saveRoomGeometry(geometry(0.9), projectID: projectID)
        let first = try XCTUnwrap(book?.room(projectID, roomID)?.parts.first)
        XCTAssertEqual(first.width, 90)
        XCTAssertEqual(first.widthSource, "Estimat · RoomPlan")
        try book?.saveRoomGeometry(geometry(0.91), projectID: projectID)
        XCTAssertEqual(book?.room(projectID, roomID)?.parts.first?.width, 91)
        _ = book?.updateRoom(projectID, roomID) {
            $0.parts[0].name = "Dør til gården"
            $0.parts[0].width = 89
            $0.parts[0].widthSource = "Målt med målebånd"
        }
        try book?.saveRoomGeometry(geometry(0.92), projectID: projectID)
        book = nil
        let reopened = open()
        let room = try XCTUnwrap(reopened.room(projectID, roomID))
        XCTAssertEqual(room.parts.map(\.id), [first.id])
        XCTAssertEqual(room.parts.first?.width, 89)
        XCTAssertEqual(room.parts.first?.name, "Dør til gården")
        XCTAssertEqual(room.parts.first?.geometry?.surfaceID, door)
        XCTAssertEqual(room.geometry?.count, 1)
        let url = try XCTUnwrap(reopened.motor).spatialURL(for: XCTUnwrap(room.geometry?.first?.assetPath))
        let saved = try JSONDecoder().decode(RoomGeometry.self, from: Data(contentsOf: url))
        XCTAssertEqual(saved.surfaces.last?.dimensionsMeters.x, 0.92)
    }

    @MainActor
    func testFailedGeometryProjectionKeepsTheLastLiveSnapshot() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let motor = try LocalMotor(directory: dir)
        let book = FieldBook(openMotor: { motor }, legacyDefaults: nil)
        let projectID = try XCTUnwrap(book.projects.last?.id)
        let roomID = try XCTUnwrap(book.startRoom(projectID))
        let door = UUID()
        let live = RoomGeometry(schema: "roomplan-surfaces/1", epochID: epoch, roomID: roomID,
                                updatedAt: Date(), surfaces: [surface("door", door, width: 0.9)])
        try book.saveRoomGeometry(live, projectID: projectID)
        let reference = try XCTUnwrap(book.room(projectID, roomID)?.geometry?.first)
        _ = try motor.saveCatalogue(book.projects, imagePackReady: book.imagePackReady, expectedRevision: book.revision)
        let final = RoomGeometry(schema: live.schema, epochID: epoch, roomID: roomID,
                                 updatedAt: Date(), surfaces: [surface("door", door, width: 0.95)])

        XCTAssertThrowsError(try book.saveRoomGeometry(final, projectID: projectID, revertingTo: live))
        let stored = try JSONDecoder().decode(RoomGeometry.self, from: Data(contentsOf: motor.spatialURL(for: reference.assetPath)))
        XCTAssertEqual(stored.epochID, epoch)
        XCTAssertEqual(stored.updatedAt, live.updatedAt)
        XCTAssertEqual(stored.surfaces.first?.id, door)
        XCTAssertEqual(stored.surfaces.first?.dimensionsMeters.x, 0.9)
        XCTAssertEqual(book.room(projectID, roomID)?.parts.first?.width, 90)
    }
}

final class SpatialCaptureDeviceTests: XCTestCase {
    @MainActor
    func testLiveRoomFramePersistsAndRunsDetection() async throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Kræver fysisk LiDAR-kamera.")
        #else
        XCTAssertTrue(RoomScannerSheet.supported, "Testen kræver en iPhone med LiDAR.")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let originalsURL = dir.appendingPathComponent("originals")
        func originals() throws -> [URL] {
            guard FileManager.default.fileExists(atPath: originalsURL.path) else { return [] }
            return try FileManager.default.contentsOfDirectory(at: originalsURL, includingPropertiesForKeys: nil)
        }
        let projectID: UUID, roomID: UUID, epochID: UUID, id: UUID
        let liveReport: String, shutterTime: TimeInterval, shutterGeometry: CameraViewGeometry
        weak var firstMotor: LocalMotor?
        do {
            let book = FieldBook(openMotor: { try LocalMotor(directory: dir) }, legacyDefaults: nil)
            projectID = try XCTUnwrap(book.projects.last?.id)
            roomID = try XCTUnwrap(book.startRoom(projectID))
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let scanner = RoomScanner(book: book, projectID: projectID, roomID: roomID, previewDefaults: defaults)
            defer { scanner.stop() }
            epochID = scanner.epochID
            firstMotor = book.motor
            try await scanner.start()
            let preview = try XCTUnwrap(scanner.captureView)
            XCTAssertTrue(preview.isModelEnabled)
            XCTAssertTrue(preview.captureSession.arSession === scanner.arSession)
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive })
            let window = try XCTUnwrap(scene.windows.first { $0.isKeyWindow })
            let host = UIView(frame: window.bounds)
            window.addSubview(host)
            defer { host.removeFromSuperview() }
            preview.frame = host.bounds
            host.addSubview(preview)
            let overlay = scanner.liveParts.overlay
            overlay.frame = host.bounds
            host.addSubview(overlay)
            let deadline = Date().addingTimeInterval(45)
            while Date() < deadline {
                if scanner.ended { throw MotorError(scanner.status) }
                if let frame = scanner.arSession?.currentFrame, case .normal = frame.camera.trackingState,
                   scanner.normalTracking, scanner.liveParts.displayed != nil, scanner.surfaceCount > 0 { break }
                try await Task.sleep(for: .milliseconds(200))
            }
            XCTAssertNotNil(scanner.arSession?.currentFrame, "Ret telefonen mod en oplyst væg og bevæg den langsomt. " + scanner.status)
            let shown = try XCTUnwrap(scanner.liveParts.displayed, "Hold sigtet roligt et øjeblik, mens modellen finder delene.")
            XCTAssertEqual(shown.viewport, host.bounds.size)
            liveReport = "Kameraforslag ved \(shown.timestamp): \(overlay.accessibilityValue ?? "")."
            XCTAssertEqual(book.room(projectID, roomID)?.geometry?.first?.epochID, epochID)
            XCTAssertFalse(scanner.isSaving)
            XCTAssertEqual(scanner.savedPhotos, 0)
            let motor = try XCTUnwrap(book.motor)
            XCTAssertTrue(try motor.jobs(roomID: roomID).isEmpty)
            XCTAssertTrue(try motor.observations(roomID: roomID).isEmpty)
            XCTAssertTrue(try originals().isEmpty)
            scanner.liveParts.setVisible(false)
            XCTAssertNil(scanner.liveParts.displayed)
            XCTAssertGreaterThan(scanner.surfaceCount, 0, "Få mindst én flade med i opmålingen.")
            let frame = try XCTUnwrap(scanner.arSession?.currentFrame)
            shutterTime = frame.timestamp
            shutterGeometry = try XCTUnwrap(CameraViewGeometry(view: preview))
            let shutter = try scanner.capture(frame)
            XCTAssertTrue(scanner.isSaving)
            scanner.finish()
            scanner.finish()
            XCTAssertEqual(scanner.phase, .waitingForPhoto)
            XCTAssertTrue(scanner.arSession === preview.captureSession.arSession)
            id = try await shutter.value
            XCTAssertEqual(scanner.savedPhotos, 1)
            XCTAssertEqual(book.photoJobs[roomID]?.map(\.photo.id), [id])
            let finishDeadline = Date().addingTimeInterval(22)
            while !scanner.ended && Date() < finishDeadline { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertEqual(scanner.phase, .completed, scanner.status)
            XCTAssertNil(scanner.captureView)
            XCTAssertNil(scanner.arSession)
            try await book.resumePhotos()
        }
        // RoomPlan can still have delegate callbacks queued when its view closes.
        let releaseDeadline = Date().addingTimeInterval(3)
        while firstMotor != nil && Date() < releaseDeadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(firstMotor)
        let reopened = FieldBook(openMotor: { try LocalMotor(directory: dir) }, legacyDefaults: nil)
        XCTAssertNil(reopened.storageError)
        let jobs = try XCTUnwrap(reopened.photoJobs[roomID])
        XCTAssertEqual(jobs.map(\.photo.id), [id])
        let job = try XCTUnwrap(jobs.first)
        XCTAssertEqual(try originals().map(\.lastPathComponent), [URL(fileURLWithPath: job.photo.assetPath).lastPathComponent])
        XCTAssertEqual(job.task, PhotoAnalysis.detectionTask.task)
        XCTAssertEqual(job.state, .done, job.error ?? "")
        let observation = try XCTUnwrap(reopened.photoResults[job.id])
        XCTAssertEqual(observation.result.schema, PhotoAnalysis.detectionsSchema)
        let detections = try observation.result.decode([Detection].self)
        let motor = try XCTUnwrap(reopened.motor)
        let projector = try XCTUnwrap(motor.projector(for: job.photo))
        let frame = projector.frame
        XCTAssertEqual(frame.epochID, epochID)
        XCTAssertEqual(frame.frameTimestamp, shutterTime)
        XCTAssertEqual(frame.cameraTransform.count, 16)
        XCTAssertTrue(frame.cameraTransform.allSatisfy(\.isFinite))
        XCTAssertEqual(frame.intrinsics.count, 9)
        XCTAssertGreaterThan(frame.intrinsics[0], 0)
        XCTAssertGreaterThan(frame.frameTimestamp, 0)
        XCTAssertEqual(frame.sensorToUpright, shutterGeometry.rotation.rawValue)
        let depthReport: String
        if let depth = projector.depth {
            XCTAssertEqual(depth.millimetersLE.count, depth.width * depth.height * 2)
            depthReport = "\(depth.width)×\(depth.height) (\(frame.depthStatus ?? "ukendt"))"
        } else {
            XCTAssertFalse(projector.surfaces.isEmpty, "Scanningen gav hverken dybdekort eller målte RoomPlan-flader.")
            depthReport = frame.depthStatus ?? "ingen dybdefil"
        }
        let original = try motor.assetURL(for: job.photo.assetPath)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(original as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        XCTAssertEqual(properties?[kCGImagePropertyOrientation as String] as? Int ?? 1, 1)
        XCTAssertEqual(image.width, shutterGeometry.interfaceOrientation.isPortrait ? frame.sensorHeight : frame.sensorWidth)
        XCTAssertEqual(image.height, shutterGeometry.interfaceOrientation.isPortrait ? frame.sensorWidth : frame.sensorHeight)
        let reference = try XCTUnwrap(reopened.room(projectID, roomID)?.geometry?.first)
        XCTAssertEqual(reference.epochID, frame.epochID)
        XCTAssertEqual(reopened.room(projectID, roomID)?.geometry?.count, 1)
        let shutterPath = try XCTUnwrap(frame.geometryPath)
        XCTAssertTrue(shutterPath.hasSuffix(id.uuidString + ".room.json"))
        XCTAssertNotEqual(reference.assetPath, shutterPath)
        let decoder = JSONDecoder()
        let live = try decoder.decode(RoomGeometry.self, from: Data(contentsOf: motor.spatialURL(for: shutterPath)))
        let final = try decoder.decode(RoomGeometry.self, from: Data(contentsOf: motor.spatialURL(for: reference.assetPath)))
        XCTAssertEqual(final.epochID, live.epochID)
        XCTAssertEqual(final.roomID, live.roomID)
        XCTAssertGreaterThan(final.updatedAt, live.updatedAt)
        XCTAssertFalse(final.surfaces.isEmpty)
        let report = XCTAttachment(string: "\(liveReport) ARKit \(frame.sensorWidth)×\(frame.sensorHeight), dybde \(depthReport), gemt original \(image.width)×\(image.height), YOLO-resultater \(detections.count), RoomPlan-flader \(projector.surfaces.count).")
        report.name = "Fysisk kamera til lokalt katalog"
        report.lifetime = .keepAlways
        add(report)
        #endif
    }
}
