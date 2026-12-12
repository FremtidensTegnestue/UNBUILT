import Accelerate
import CoreML
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import Vision
import UIKit

struct PhotoCaptureMetadata: Codable, Equatable {
    static let cameraSource = "Kamera"
    static let roomScanSource = "Rumscanning"
    let source: String
    var capturedAt = Date()
    var wall: String?
    var position: String?
    /// Versioned pose and intrinsics, with optional depth and RoomPlan geometry.
    var spatial: MotorPayload?
}

struct Detection: Codable, Hashable {
    let index: Int
    let label: String
    let confidence: Double
    /// Coordinates relative to the upright original, with the origin at the top left.
    let box: CGRect
    var modelRevision: String?
    var spatial: SpatialLocation?
    var viewRay: DetectionRay?
    var projectionVersion: Int?
    var lidarFrontEstimate: RadiatorFrontEstimate?
    /// Optional observation on a new, saved instance. Older analyses have no colour evidence.
    var photoColor: String?

    /// The original serde_json catalogue round-trip can change a normalized coordinate by one ULP.
    func matchesLegacyBox(_ other: Detection) -> Bool {
        label == other.label && abs(box.minX - other.box.minX) < 1e-9 &&
            abs(box.minY - other.box.minY) < 1e-9 && abs(box.width - other.box.width) < 1e-9 &&
            abs(box.height - other.box.height) < 1e-9
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(index)
        hasher.combine(label)
        hasher.combine(confidence)
        hasher.combine(box.minX)
        hasher.combine(box.minY)
        hasher.combine(box.width)
        hasher.combine(box.height)
    }

    var typeSource: String {
        guard let modelRevision else { return "Billedforslag · YOLOE" } // Original YOLOE observations
        switch modelRevision.split(separator: "/").first {
        case "yoloe-26s-seg": return "Billedforslag · YOLOE"
        case "yolov8m-oiv7": return "Billedforslag · YOLOv8"
        default: return "Billedforslag"
        }
    }

    var name: String { BuildingPartCatalogue.shared?.names[label] ?? label }

    var isMirage: Bool { modelRevision == MiragePreview.revision }
    var previewName: String { isMirage ? name + " · Mirage" : name }

    static func countedNames(_ detections: [Self]) -> [String] {
        Dictionary(grouping: detections, by: \.previewName).sorted { $0.key < $1.key }.map { name, items in
            items.count == 1 ? name : "\(name) (\(items.count))"
        }
    }
}

/// Row order is the class index compiled into BuildingParts.mlpackage.
struct BuildingPartCatalogue {
    let labels: [String]
    let names: [String: String]
    let checksum: String

    static let shared: Self? = {
        guard let url = Bundle.main.url(forResource: "BuildingParts", withExtension: "tsv"),
              let data = try? Data(contentsOf: url), let tsv = String(data: data, encoding: .utf8) else { return nil }
        let lines = tsv.split(separator: "\n")
        guard lines.first == "id\tname" else { return nil }
        var labels: [String] = [], names: [String: String] = [:]
        for line in lines.dropFirst() {
            let fields = line.split(separator: "\t")
            guard fields.count == 2 else { return nil }
            let label = String(fields[0])
            guard names[label] == nil else { return nil }
            labels.append(label)
            names[label] = String(fields[1])
        }
        let checksum = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return Self(labels: labels, names: names, checksum: checksum)
    }()
}

struct DetectionReference: Codable, Hashable {
    let photoID: UUID
    var detection: Detection
    var jobID: Int64?

    var photoSource: String { "Foto " + photoID.uuidString + " · detektion " + String(detection.index) }
}

struct RecognizedLine: Codable, Equatable {
    let text: String
    let confidence: Double
    let box: CGRect
}

extension Part {
    // A close-up can also document an unreadable plate. Its ID alone does not confirm OCR.
    func confirmsPlate(photoID: UUID, lines: [RecognizedLine]) -> Bool {
        plateConfirmationPhotoID == photoID && plateAnswer != Part.unreadablePlateAnswer &&
            !lines.isEmpty && plateAnswer == lines.map(\.text).joined(separator: "\n")
    }
}

enum OriginalImage {
    static func type(_ data: Data) throws -> UTType {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0, let type = CGImageSourceGetType(source),
              let imageType = UTType(type as String), imageType.conforms(to: .image) else {
            throw MotorError("Filen kunne ikke åbnes som et billede.")
        }
        return imageType
    }

    static func thumbnail(_ url: URL, maxSize: Int) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxSize
              ] as CFDictionary) else { throw MotorError("Originalfotoet kunne ikke læses.") }
        return image
    }

    /// Render upright pixels directly. CGImage.cropping can select stored (sideways)
    /// pixels from a lazily rotated HEIC. The rect is in top-left image coordinates.
    static func render(_ image: CGImage, rect: CGRect, width: Int, height: Int) -> CGContext? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard !rect.isEmpty, bounds.contains(rect), width > 0, height > 0,
              let color = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: color,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.scaleBy(x: CGFloat(width) / rect.width, y: CGFloat(height) / rect.height)
        context.translateBy(x: -rect.minX, y: rect.maxY - bounds.height)
        context.draw(image, in: bounds)
        return context
    }
}

/// A coarse description of the visible surface in this exposure. No correction for lighting.
enum PhotoColor {
    static func candidates(_ detections: [Detection], in frame: DetectorFrame) -> Set<Int> {
        let opaque: Set<String> = ["door", "garage door", "radiator", "cabinet", "bathtub", "sink", "toilet", "urinal"]
        // YOLOE already ranks by confidence. Avoid extra masks for small or uncertain parts.
        return Set(detections.lazy.filter { item in
            item.modelRevision == PhotoAnalysis.previewRevision && item.confidence >= 0.70 &&
                opaque.contains(item.label) && item.box.width * frame.content.width >= 48 &&
                item.box.height * frame.content.height >= 48
        }.prefix(8).map(\.index))
    }

    static func suggestion(in frame: DetectorFrame, box: CGRect, mask: CGPath?) -> String? {
        guard !box.isEmpty, CGRect(x: 0, y: 0, width: 1, height: 1).contains(box),
              let mask, !mask.isEmpty, let pixels = frame.input.imageBufferValue,
              CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(pixels)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(pixels)
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        var votes: [String: Int] = [:], brightness: [Int] = []
        // Leave a margin at the edges. Shadow, glare and unclassified pixels inside the
        // instance still count against agreement. The frame includes letterbox padding.
        let side = 16
        for y in 1...side {
            // Stagger the grid so that repeated ribs do not all sample the same shadow.
            let shift: CGFloat = y.isMultiple(of: 2) ? -0.25 : 0.25
            for x in 1...side {
                let point = CGPoint(x: box.minX + (CGFloat(x) + shift) * box.width / CGFloat(side + 1),
                                    y: box.minY + CGFloat(y) * box.height / CGFloat(side + 1))
                guard mask.contains(point) else { continue }
                let row = Int(frame.content.minY + point.y * frame.content.height)
                let col = Int(frame.content.minX + point.x * frame.content.width)
                guard (0..<height).contains(row), (0..<width).contains(col) else { return nil }
                let offset = row * stride + col * 4
                let r = Int(bytes[offset + 2]), g = Int(bytes[offset + 1]), b = Int(bytes[offset])
                brightness.append(max(r, g, b))
                if let color = shade(red: r, green: g, blue: b) { votes[color, default: 0] += 1 }
            }
        }
        let count = brightness.count
        guard count >= side * side / 2, let winner = votes.first(where: { $0.value * 100 >= 85 * count }) else { return nil }
        brightness.sort()
        guard brightness[9 * count / 10] - brightness[count / 10] <= 44 else { return nil }
        return winner.key
    }

    private static func shade(red: Int, green: Int, blue: Int) -> String? {
        let high = max(red, green, blue), low = min(red, green, blue)
        if low >= 200, high < 250, high - low <= 15 { return "Hvid" }
        // Only use the warm sector of HSV. Leave ambiguous hues and saturations open.
        guard red > green, green > blue else { return nil }
        let saturation = Double(red - blue) / Double(red)
        let hue = 60 * Double(green - blue) / Double(red - blue)
        if (140...245).contains(red), (0.14...0.28).contains(saturation), (28...50).contains(hue) { return "Creme" }
        if (95...175).contains(red), (0.45...0.75).contains(saturation), (20...40).contains(hue) { return "Brun" }
        return nil
    }
}

actor PhotoAnalysis {
    static let shared = PhotoAnalysis()
    static let previewRevision = "yoloe-26s-seg/2"
    static let detectionTask = PhotoTask(task: "detect.building-parts", revision: "yoloe-26s+yolov8m-oiv7/2",
                                         supersedes: ["yoloe-26s+yolov8m-oiv7/1", previewRevision, "yoloe-26s-seg/1"])
    static let ocrTask = PhotoTask(task: "read.nameplate", revision: "apple-vision/3")
    static let detectionsSchema = "building-part-boxes/1"
    static let textSchema = "nameplate-lines/1"
    private var detector: MLModel?
    private var surfaceModel: MLModel?

    static func loadModel(_ resource: String, revision: String) throws -> MLModel {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "mlmodelc") else {
            throw MotorError("Billedmodellen mangler på telefonen.")
        }
        let configuration = MLModelConfiguration()
        #if targetEnvironment(simulator)
        configuration.computeUnits = .cpuOnly
        #else
        configuration.computeUnits = .cpuAndNeuralEngine
        #endif
        let model = try MLModel(contentsOf: url, configuration: configuration)
        guard let catalogue = BuildingPartCatalogue.shared,
              let metadata = model.modelDescription.metadata[.creatorDefinedKey] as? [String: String],
              metadata["unbuilt.catalogue.sha256"] == catalogue.checksum,
              metadata["unbuilt.revision"] == revision else {
            throw MotorError("Billedmodel og typekatalog passer ikke sammen.")
        }
        return model
    }

    private func loadDetector() throws -> MLModel {
        if let detector { return detector }
        let model = try Self.loadModel("BuildingParts", revision: Self.previewRevision)
        detector = model
        return model
    }

    private func loadSurfaceModel() throws -> MLModel {
        if let surfaceModel { return surfaceModel }
        let model = try SurfaceModel.load()
        surfaceModel = model
        return model
    }

    func checkAvailability() throws {
        _ = try loadDetector()
        try PhotoPartsInference.shared.checkAvailability()
        _ = try loadSurfaceModel()
    }

    static func analyze(_ job: PhotoJob, using motor: LocalMotor) async throws -> MotorPayload {
        let url = try motor.assetURL(for: job.photo.assetPath)
        if job.task == detectionTask.task {
            let projector = try motor.projector(for: job.photo)
            let frame = try DetectorFrame(OriginalImage.thumbnail(url, maxSize: 640))
            let primary = try await shared.analyze(frame, preview: false, measureRadiators: projector?.depth != nil)
            let additional = try PhotoPartsInference.shared.detections(frame)
            let items = detections(combine(primary, additional: additional), projector: projector)
            return try MotorPayload(schema: detectionsSchema, value: items)
        } else if job.task == SurfaceModel.task.task {
            let surface = try await shared.surface(job, url: url)
            return try MotorPayload(schema: SurfaceEvidence.schema, value: surface)
        } else {
            return try MotorPayload(schema: textSchema, value: textLines(url))
        }
    }

    private func surface(_ job: PhotoJob, url: URL) throws -> SurfaceEvidence {
        try SurfaceModel.analyze(job, url: url, model: loadSurfaceModel())
    }

    private static func detections(_ segments: [LivePartSegment], projector: SpatialProjector?) -> [Detection] {
        return segments.map { segment in
            guard let projector else { return segment.detection }
            var item = projector.calibrated(segment.detection)
            if case .estimate(let result) = projector.radiatorFront(segment) { item.lidarFrontEstimate = result }
            return item
        }
    }

    static let previewMaskLimit = 12
    static let previewSpatialLimit = 24

    func liveSegments(_ buffer: CVPixelBuffer, rotation: CameraImageRotation = .portrait,
                      calibration: (() -> SpatialProjector)? = nil, allowedLabels: Set<String>? = nil) throws -> [LivePartSegment] {
        let frame = try DetectorFrame(camera: buffer, rotation: rotation)
        try Task.checkCancellation()
        var segments = try analyze(frame, preview: true, measureRadiators: calibration != nil, allowedLabels: allowedLabels)
        if let calibration, !segments.isEmpty {
            try Task.checkCancellation()
            let projector = calibration()
            for index in segments.indices.prefix(Self.previewSpatialLimit) {
                segments[index].detection = projector.calibrated(segments[index].detection)
                guard index < Self.previewMaskLimit, segments[index].detection.label == "radiator" else { continue }
                segments[index].radiatorReading = projector.radiatorFront(segments[index])
            }
        }
        return segments
    }

    private func analyze(_ frame: DetectorFrame, preview: Bool, measureRadiators: Bool,
                         allowedLabels: Set<String>? = nil) throws -> [LivePartSegment] {
        let model = try loadDetector()
        guard let labels = BuildingPartCatalogue.shared?.labels else { throw MotorError("Typekataloget mangler.") }
        let result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": frame.input]))
        let arrays = result.featureNames.compactMap { result.featureValue(for: $0)?.multiArrayValue }
        guard let rows = arrays.first(where: { $0.shape.map(\.intValue) == [1, 300, 38] }) else {
            throw MotorError("Billedmodellen gav et ukendt resultat.")
        }
        var detections: [Detection] = []
        var proposals = Set<SIMD4<Double>>()
        for row in 0..<300 {
            func value(_ col: Int) -> Double { rows[[0, NSNumber(value: row), NSNumber(value: col)]].doubleValue }
            let score = value(4)
            guard score >= 0.45, score <= 1, let label = Int(exactly: value(5)),
                  labels.indices.contains(label) else { continue }
            let x = value(0), y = value(1), right = value(2), bottom = value(3)
            guard x.isFinite, y.isFinite, right.isFinite, bottom.isFinite, right > x, bottom > y else { continue }
            // YOLOE ranks (proposal, class) pairs by score. Two labels can share the
            // exact same four coordinates and mask coefficients; keep the winning label.
            guard proposals.insert(SIMD4(x, y, right, bottom)).inserted else { continue }
            guard allowedLabels?.contains(labels[label]) ?? true else { continue }
            guard let box = frame.originalBox(left: x, top: y, right: right, bottom: bottom) else { continue }
            detections.append(Detection(index: row, label: labels[label], confidence: score,
                                        box: box, modelRevision: Self.previewRevision))
        }
        let colorRows = preview ? [] : PhotoColor.candidates(detections, in: frame)
        guard preview || !colorRows.isEmpty || (measureRadiators && detections.contains { $0.label == "radiator" }) else {
            return detections.map { LivePartSegment(detection: $0, mask: nil) }
        }
        guard let prototypes = arrays.first(where: { $0.shape.map(\.intValue) == [1, 32, 160, 160] && $0.dataType == .float32 }) else {
            return detections.map { LivePartSegment(detection: $0, mask: nil) }
        }
        return try prototypes.withUnsafeBytes { bytes in
            let values = bytes.bindMemory(to: Float.self)
            let strides = prototypes.strides.map(\.intValue)
            return try detections.enumerated().map { position, detection in
                try Task.checkCancellation()
                if preview && position >= Self.previewMaskLimit { return LivePartSegment(detection: detection, mask: nil) }
                let measure = measureRadiators && detection.label == "radiator"
                let sampleColor = !preview && colorRows.contains(detection.index)
                if !preview && !measure && !sampleColor { return LivePartSegment(detection: detection, mask: nil) }
                let row = NSNumber(value: detection.index)
                let coefficients = (6..<38).map { rows[[0, row, NSNumber(value: $0)]].floatValue }
                let mask = Self.mask(box: detection.box, content: frame.content, values: values,
                                     strides: strides, coefficients: coefficients)
                var item = detection
                if sampleColor { item.photoColor = PhotoColor.suggestion(in: frame, box: item.box, mask: mask) }
                return LivePartSegment(detection: item, mask: mask.isEmpty ? nil : mask)
            }
        }
    }

    /// Combine the 32 YOLOE prototypes inside the instance box. A positive logit is a
    /// foreground cell (sigmoid > 0.5). Runs are stored in normalized upright image space.
    private static func mask(box: CGRect, content: CGRect, values: UnsafeBufferPointer<Float>,
                             strides: [Int], coefficients: [Float]) -> CGPath {
        let path = CGMutablePath()
        let cell: CGFloat = 640 / 160
        let x0 = max(0, Int(floor((content.minX + box.minX * content.width) / cell)))
        let y0 = max(0, Int(floor((content.minY + box.minY * content.height) / cell)))
        let x1 = min(160, Int(ceil((content.minX + box.maxX * content.width) / cell)))
        let y1 = min(160, Int(ceil((content.minY + box.maxY * content.height) / cell)))
        guard x0 < x1, y0 < y1, let base = values.baseAddress else { return path }
        for y in y0..<y1 {
            var logits = [Float](repeating: 0, count: x1 - x0)
            logits.withUnsafeMutableBufferPointer { buffer in
                let sums = buffer.baseAddress!
                for (channel, var weight) in coefficients.enumerated() {
                    let source = base + channel * strides[1] + y * strides[2] + x0 * strides[3]
                    vDSP_vsma(source, strides[3], &weight, sums, 1, sums, 1, vDSP_Length(buffer.count))
                }
            }
            var x = 0
            while x < logits.count {
                guard logits[x] > 0 else { x += 1; continue }
                let start = x
                repeat { x += 1 } while x < logits.count && logits[x] > 0
                let run = CGRect(x: (CGFloat(x0 + start) * cell - content.minX) / content.width,
                                 y: (CGFloat(y) * cell - content.minY) / content.height,
                                 width: CGFloat(x - start) * cell / content.width, height: cell / content.height)
                path.addRect(run.intersection(box))
            }
        }
        return path
    }

    private static func textLines(_ url: URL) throws -> [RecognizedLine] {
        let image = try OriginalImage.thumbnail(url, maxSize: 3600)
        let request = VNRecognizeTextRequest()
        request.revision = VNRecognizeTextRequestRevision3
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let available = try request.supportedRecognitionLanguages()
        let preferred = available.filter { $0.hasPrefix("da") } + available.filter { $0 == "en-US" }
        if !preferred.isEmpty { request.recognitionLanguages = preferred }
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let box = observation.boundingBox
            return RecognizedLine(text: candidate.string, confidence: Double(candidate.confidence),
                                  box: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height))
        }
    }
}
