import Accelerate
import CoreImage
import CoreML
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import Vision
import UIKit

struct PhotoCaptureMetadata: Codable, Equatable {
    let source: String
    var capturedAt = Date()
    var wall: String?
    var position: String?
    /// Versioned pose, intrinsics and room geometry supplied by the capture session.
    var spatial: MotorPayload?
}

struct Detection: Codable, Hashable {
    let index: Int
    let label: String
    let confidence: Double
    /// Coordinates relative to the upright original, with the origin at the top left.
    let box: CGRect
    var spatial: SpatialLocation?
    var viewRay: DetectionRay?
    var projectionVersion: Int?
    var lidarFrontEstimate: RadiatorFrontEstimate?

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

    var name: String { BuildingPartCatalogue.shared?.names[label] ?? label }

    static func countedNames(_ detections: [Self]) -> [String] {
        Dictionary(grouping: detections, by: \.name).sorted { $0.key < $1.key }.map { name, items in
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
}

actor PhotoAnalysis {
    static let shared = PhotoAnalysis()
    static let detectionTask = PhotoTask(task: "detect.building-parts", revision: "yoloe-26s-seg/2", supersedes: "yoloe-26s-seg/1")
    static let ocrTask = PhotoTask(task: "read.nameplate", revision: "apple-vision/3")
    static let detectionsSchema = "building-part-boxes/1"
    static let textSchema = "nameplate-lines/1"
    private var detector: MLModel?
    private var surfaceModel: MLModel?

    private func loadDetector() throws -> MLModel {
        if let detector { return detector }
        guard let url = Bundle.main.url(forResource: "BuildingParts", withExtension: "mlmodelc") else {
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
              metadata["unbuilt.revision"] == Self.detectionTask.revision else {
            throw MotorError("Billedmodel og typekatalog passer ikke sammen.")
        }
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
        _ = try loadSurfaceModel()
    }

    func drain(_ motor: LocalMotor) throws {
        for task in [Self.detectionTask, Self.ocrTask, SurfaceModel.task] {
            while let job = try motor.claim(task: task.task, revision: task.revision, supersedes: task.supersedes) {
                do {
                    guard job.revision == task.revision else {
                        throw MotorError("Analyseversionen " + job.revision + " er ikke tilgængelig.")
                    }
                    let url = try motor.assetURL(for: job.photo.assetPath)
                    let result: MotorPayload
                    if job.task == Self.detectionTask.task {
                        let projector = try motor.projector(for: job.photo)
                        let items = try detections(url, projector: projector)
                        result = try MotorPayload(schema: Self.detectionsSchema, value: items)
                    } else if job.task == SurfaceModel.task.task {
                        let surface = try SurfaceModel.analyze(job, url: url, model: loadSurfaceModel())
                        result = try MotorPayload(schema: SurfaceEvidence.schema, value: surface)
                    } else {
                        result = try MotorPayload(schema: Self.textSchema, value: textLines(url))
                    }
                    try motor.complete(job, result: result)
                } catch {
                    do {
                        try motor.fail(job, error: error.localizedDescription)
                    } catch {
                        // Deleting an original or a source crop also removes its running claim.
                        if try motor.jobs(roomID: job.photo.roomID).contains(where: { $0.id == job.id }) {
                            throw error
                        }
                    }
                }
            }
        }
    }

    private func detections(_ url: URL, projector: SpatialProjector?) throws -> [Detection] {
        let segments = try analyze(OriginalImage.thumbnail(url, maxSize: 640), preview: false,
                                   measureRadiators: projector?.depth != nil)
        return segments.map { segment in
            guard let projector else { return segment.detection }
            var item = projector.calibrated(segment.detection)
            if case .estimate(let result) = projector.radiatorFront(segment) { item.lidarFrontEstimate = result }
            return item
        }
    }

    static let previewMaskLimit = 12
    private let cameraContext = CIContext(options: [.cacheIntermediates: false])

    /// The portrait-locked rear camera provides landscape sensor pixels. Keep one sensor buffer
    /// only while processing, and render at model resolution instead of copying a full AR frame.
    func liveSegments(_ buffer: CVPixelBuffer, calibration: (() -> SpatialProjector)? = nil) throws -> [LivePartSegment] {
        try Task.checkCancellation()
        let upright = CIImage(cvPixelBuffer: buffer).oriented(.right)
        let scale = 640 / max(upright.extent.width, upright.extent.height)
        let small = upright.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let bounds = CGRect(x: 0, y: 0, width: small.extent.width.rounded(), height: small.extent.height.rounded())
        guard let image = cameraContext.createCGImage(small, from: bounds) else {
            throw MotorError("Kamerabilledet kunne ikke læses.")
        }
        try Task.checkCancellation()
        var segments = try analyze(image, preview: true, measureRadiators: calibration != nil)
        let radiatorIndices = segments.indices.prefix(Self.previewMaskLimit).filter { segments[$0].detection.label == "radiator" }
        if let calibration, !radiatorIndices.isEmpty {
            try Task.checkCancellation()
            let projector = calibration()
            for index in radiatorIndices {
                segments[index].radiatorReading = projector.radiatorFront(segments[index])
            }
        }
        return segments
    }

    private func analyze(_ image: CGImage, preview: Bool, measureRadiators: Bool) throws -> [LivePartSegment] {
        let model = try loadDetector()
        guard let labels = BuildingPartCatalogue.shared?.labels else { throw MotorError("Typekataloget mangler.") }
        let size = CGSize(width: image.width, height: image.height)
        let side = 640
        let scale = CGFloat(side) / max(size.width, size.height)
        let fitted = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let left = floor((CGFloat(side) - fitted.width) / 2)
        let top = floor((CGFloat(side) - fitted.height) / 2)
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw MotorError("Kunne ikke forberede fotoet.")
        }
        context.setFillColor(gray: 114.0 / 255, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.draw(image, in: CGRect(origin: CGPoint(x: left, y: CGFloat(side) - top - fitted.height), size: fitted))
        guard let frame = context.makeImage() else { throw MotorError("Kunne ikke læse billedrammen.") }
        let input = try MLFeatureValue(cgImage: frame, pixelsWide: side, pixelsHigh: side,
                                       pixelFormatType: kCVPixelFormatType_32BGRA, options: nil)
        let result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": input]))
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
            let raw = CGRect(x: (x - left) / fitted.width, y: (y - top) / fitted.height,
                             width: (right - x) / fitted.width, height: (bottom - y) / fitted.height)
            let box = raw.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard !box.isEmpty, !box.isNull else { continue }
            detections.append(Detection(index: row, label: labels[label], confidence: score, box: box))
        }
        guard preview || (measureRadiators && detections.contains { $0.label == "radiator" }) else {
            return detections.map { LivePartSegment(detection: $0, mask: nil) }
        }
        guard let prototypes = arrays.first(where: { $0.shape.map(\.intValue) == [1, 32, 160, 160] && $0.dataType == .float32 }) else {
            return detections.map { LivePartSegment(detection: $0, mask: nil) }
        }
        let content = CGRect(origin: CGPoint(x: left, y: top), size: fitted)
        return try prototypes.withUnsafeBytes { bytes in
            let values = bytes.bindMemory(to: Float.self)
            let strides = prototypes.strides.map(\.intValue)
            return try detections.enumerated().map { position, detection in
                try Task.checkCancellation()
                if preview && position >= Self.previewMaskLimit { return LivePartSegment(detection: detection, mask: nil) }
                let measure = measureRadiators && detection.label == "radiator"
                if !preview && !measure { return LivePartSegment(detection: detection, mask: nil) }
                let row = NSNumber(value: detection.index)
                let coefficients = (6..<38).map { rows[[0, row, NSNumber(value: $0)]].floatValue }
                let mask = Self.mask(box: detection.box, content: content, values: values,
                                     strides: strides, coefficients: coefficients)
                return LivePartSegment(detection: detection, mask: mask.isEmpty ? nil : mask)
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

    private func textLines(_ url: URL) throws -> [RecognizedLine] {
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
