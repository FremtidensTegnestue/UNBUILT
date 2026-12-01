import CoreML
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

    static let labels = ["radiator", "door", "window", "sink", "toilet", "light fixture", "electrical outlet", "cabinet"]
    static let names = ["Radiator", "Dør", "Vindue", "Vask", "Toilet", "Lampe", "Stikkontakt", "Skab"]
    var name: String { Self.labels.firstIndex(of: label).map { Self.names[$0] } ?? label }
}

struct DetectionReference: Codable, Hashable {
    let photoID: UUID
    var detection: Detection
    var jobID: Int64?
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
    static let detectionTask = PhotoTask(task: "detect.building-parts", revision: "yoloe-26s-seg/1")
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
        #endif
        let model = try MLModel(contentsOf: url, configuration: configuration)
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
            while let job = try motor.claim(task: task.task) {
                do {
                    guard job.revision == task.revision else {
                        throw MotorError("Analyseversionen " + job.revision + " er ikke tilgængelig.")
                    }
                    let url = try motor.assetURL(for: job.photo.assetPath)
                    let result: MotorPayload
                    if job.task == Self.detectionTask.task {
                        var items = try detections(url)
                        if let projector = try motor.projector(for: job.photo) {
                            for index in items.indices {
                                items[index] = projector.calibrated(items[index])
                            }
                        }
                        result = try MotorPayload(schema: Self.detectionsSchema, value: items)
                    } else if job.task == SurfaceModel.task.task {
                        let surface = try SurfaceModel.analyze(job, url: url, model: loadSurfaceModel())
                        result = try MotorPayload(schema: SurfaceEvidence.schema, value: surface)
                    } else {
                        result = try MotorPayload(schema: Self.textSchema, value: textLines(url))
                    }
                    try motor.complete(job, result: result)
                } catch {
                    try motor.fail(job, error: error.localizedDescription)
                }
            }
        }
    }

    private func detections(_ url: URL) throws -> [Detection] {
        let model = try loadDetector()
        let image = try OriginalImage.thumbnail(url, maxSize: 640)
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
        guard let rows = result.featureNames.compactMap({ result.featureValue(for: $0)?.multiArrayValue })
            .first(where: { $0.shape.map(\.intValue) == [1, 300, 38] }) else {
            throw MotorError("Billedmodellen gav et ukendt resultat.")
        }
        var detections: [Detection] = []
        for row in 0..<300 {
            func value(_ col: Int) -> Double { rows[[0, NSNumber(value: row), NSNumber(value: col)]].doubleValue }
            let score = value(4)
            guard score >= 0.45, score <= 1, let label = Int(exactly: value(5)),
                  Detection.labels.indices.contains(label) else { continue }
            let x = value(0), y = value(1)
            let raw = CGRect(x: (x - left) / fitted.width, y: (y - top) / fitted.height,
                             width: (value(2) - x) / fitted.width, height: (value(3) - y) / fitted.height)
            let box = raw.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard !box.isEmpty, !box.isNull else { continue }
            detections.append(Detection(index: row, label: Detection.labels[label], confidence: score, box: box))
        }
        return detections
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
