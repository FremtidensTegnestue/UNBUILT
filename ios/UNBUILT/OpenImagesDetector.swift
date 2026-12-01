import CoreGraphics
import CoreML
import Foundation

/// Shared RGB input and transform back into the upright, uncropped original.
struct DetectorFrame {
    let input: MLFeatureValue
    let content: CGRect

    init(_ image: CGImage) throws {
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
        input = try MLFeatureValue(cgImage: frame, pixelsWide: side, pixelsHigh: side,
                                   pixelFormatType: kCVPixelFormatType_32BGRA, options: nil)
        content = CGRect(origin: CGPoint(x: left, y: top), size: fitted)
    }

    func originalBox(left: Double, top: Double, right: Double, bottom: Double) -> CGRect? {
        guard left.isFinite, top.isFinite, right.isFinite, bottom.isFinite, right > left, bottom > top else { return nil }
        let raw = CGRect(x: (left - content.minX) / content.width, y: (top - content.minY) / content.height,
                         width: (right - left) / content.width, height: (bottom - top) / content.height)
        let box = raw.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        return box.isNull || box.isEmpty ? nil : box
    }
}

/// The Core ML pipeline applies per-class NMS before returning boxes and their class scores.
struct OpenImagesDetector {
    static let revision = "yolov8m-oiv7/1"
    private let model: MLModel
    private let labels: [Int: String]

    init(_ model: MLModel) throws {
        guard let metadata = model.modelDescription.metadata[.creatorDefinedKey] as? [String: String],
              let json = metadata["unbuilt.labels"],
              let labels = try? JSONDecoder().decode([Int: String].self, from: Data(json.utf8)),
              !labels.isEmpty, let catalogue = BuildingPartCatalogue.shared,
              labels.values.allSatisfy({ catalogue.names[$0] != nil }) else {
            throw MotorError("Fotomodellens typekatalog kunne ikke læses.")
        }
        self.model = model
        self.labels = labels
    }

    func detections(_ frame: DetectorFrame) throws -> [Detection] {
        let input = try MLDictionaryFeatureProvider(dictionary: ["image": frame.input, "confidenceThreshold": 0.40, "iouThreshold": 0.45])
        let output = try model.prediction(from: input)
        guard let scores = output.featureValue(for: "confidence")?.multiArrayValue,
              let boxes = output.featureValue(for: "coordinates")?.multiArrayValue,
              scores.dataType == .float32, scores.shape.count == 2, scores.shape[1].intValue > 0,
              boxes.shape == [scores.shape[0], 4] else {
            throw MotorError("Fotomodellen gav et ukendt resultat.")
        }
        let rowCount = scores.shape[0].intValue, classCount = scores.shape[1].intValue
        let detections = scores.withUnsafeBytes { bytes -> [Detection] in
            let values = bytes.bindMemory(to: Float.self)
            let rowStride = scores.strides[0].intValue, classStride = scores.strides[1].intValue
            return (0..<rowCount).compactMap { row in
                let start = row * rowStride
                var winner = 0
                for index in 1..<classCount where values[start + index * classStride] > values[start + winner * classStride] {
                    winner = index
                }
                let score = Double(values[start + winner * classStride])
                guard (0.40...1).contains(score), let label = labels[winner] else { return nil }
                // Coordinates are normalized centers/sizes in the padded 640px input.
                func pixel(_ column: Int) -> Double { boxes[[NSNumber(value: row), NSNumber(value: column)]].doubleValue * 640 }
                let x = pixel(0), y = pixel(1), w = pixel(2), h = pixel(3)
                guard let box = frame.originalBox(left: x - w / 2, top: y - h / 2, right: x + w / 2, bottom: y + h / 2) else { return nil }
                // YOLOE keeps its original model row in 0..<300.
                return Detection(index: 300 + row, label: label, confidence: score, box: box, modelRevision: Self.revision)
            }
        }
        return detections.sorted { $0.confidence != $1.confidence ? $0.confidence > $1.confidence : $0.index < $1.index }
    }
}

extension PhotoAnalysis {
    static func combine(_ primary: [LivePartSegment], additional: [Detection]) -> [LivePartSegment] {
        var segments = primary
        for candidate in additional {
            let duplicate = segments.contains { $0.detection.overlapsProposal(candidate) }
            if !duplicate { segments.append(LivePartSegment(detection: candidate, mask: nil)) }
        }
        return segments
    }
}

extension Detection {
    func overlapsProposal(_ other: Detection) -> Bool {
        let overlap = box.intersection(other.box)
        guard !overlap.isNull, !overlap.isEmpty else { return false }
        let area = overlap.width * overlap.height
        let first = box.width * box.height, second = other.box.width * other.box.height
        let iou = area / (first + second - area)
        guard label == other.label else { return iou >= 0.75 }
        if iou >= 0.45 { return true }

        // A fitting and its backplate may be returned as two boxes for one handle or switch.
        switch label {
        case "door handle", "light switch", "electrical outlet":
            let small = min(first, second)
            return area / small >= 0.90 && small / max(first, second) >= 0.25
        default:
            return false
        }
    }
}
