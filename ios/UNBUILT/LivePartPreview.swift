import simd
import SwiftUI
import UIKit

struct LivePartSegment {
    let detection: Detection
    /// Foreground runs in the upright image, normalized with origin at the top left.
    let mask: CGPath?
    var radiatorReading: RadiatorFrontReading?

    var caption: String {
        radiatorReading.map { detection.name + " · " + $0.text } ?? detection.name
    }
}

struct LivePartFrame {
    private enum Scene {
        case tracked(simd_float4x4)
        case luminance([UInt8])
    }

    let timestamp: TimeInterval
    let viewport: CGSize
    let uprightToView: CGAffineTransform
    private let scene: Scene

    var visibleImageRect: CGRect {
        CGRect(origin: .zero, size: viewport).applying(uprightToView.inverted())
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    init(timestamp: TimeInterval, camera: simd_float4x4, viewport: CGSize, displayTransform: CGAffineTransform) {
        self.timestamp = timestamp
        self.viewport = viewport
        scene = .tracked(camera)
        // Undo the .right rotation before using ARKit's sensor-to-view transform.
        uprightToView = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 1)
            .concatenating(displayTransform)
            .concatenating(CGAffineTransform(scaleX: viewport.width, y: viewport.height))
    }

    init(timestamp: TimeInterval, luminance: [UInt8], viewport: CGSize, portraitImageRect: CGRect) {
        self.timestamp = timestamp
        self.viewport = viewport
        scene = .luminance(luminance)
        uprightToView = CGAffineTransform(a: portraitImageRect.width, b: 0, c: 0, d: portraitImageRect.height,
                                          tx: portraitImageRect.minX, ty: portraitImageRect.minY)
    }

    func stillMatches(_ current: Self, now: TimeInterval) -> Bool {
        guard current.timestamp >= timestamp, current.viewport == viewport,
              current.uprightToView == uprightToView else { return false }
        switch (scene, current.scene) {
        case let (.tracked(camera), .tracked(latest)):
            guard now - timestamp < 0.9,
                  simd_distance(camera.columns.3.xyz, latest.columns.3.xyz) < 0.10 else { return false }
            let rotation = simd_quatf(camera)
            let currentRotation = simd_quatf(latest)
            return abs(simd_dot(rotation.vector, currentRotation.vector)) > cos(5 * Float.pi / 360)
        case let (.luminance(first), .luminance(latest)):
            // A cold model may take time. Accept its answer while fresh frames still show the same subject.
            guard now - current.timestamp < 0.65, first.count == latest.count, !first.isEmpty else { return false }
            var difference = 0, changed = 0
            for (a, b) in zip(first, latest) {
                let delta = abs(Int(a) - Int(b))
                difference += delta
                if delta > 32 { changed += 1 }
            }
            return difference < first.count * 12 && changed * 12 < first.count
        default:
            return false
        }
    }
}

/// A single preview prediction may run at a time. Nothing in this path can create a photo or a job.
@MainActor
final class LivePartPreview: ObservableObject {
    @Published private(set) var overflow: LiveFindings?
    @Published private(set) var isVisible: Bool
    let overlay = LivePartOverlay()
    private let defaults: UserDefaults
    private let now: () -> TimeInterval
    private static let preference = "showLiveBuildingPartSuggestions"
    private var work: Task<Void, Never>?
    private var pending: LivePartFrame?
    private(set) var displayed: LivePartFrame?
    private var lastRequest = -Double.infinity

    init(defaults: UserDefaults = .standard, now: @escaping () -> TimeInterval = CACurrentMediaTime) {
        self.defaults = defaults
        self.now = now
        isVisible = defaults.object(forKey: Self.preference) as? Bool ?? true
    }

    func setVisible(_ value: Bool) {
        isVisible = value
        defaults.set(value, forKey: Self.preference)
        if !value { invalidate() }
    }

    func invalidate() {
        work?.cancel()
        pending = nil
        displayed = nil
        clearDisplay()
    }

    private func clearDisplay() {
        overlay.clear()
        if overflow != nil { overflow = nil }
    }

    func refresh(_ frame: LivePartFrame, analyze: @escaping @MainActor () async throws -> [LivePartSegment],
                 currentFrame: @escaping () -> LivePartFrame?) {
        guard isVisible else { return }
        let time = now()
        if let displayed, !displayed.stillMatches(frame, now: time) {
            self.displayed = nil
            clearDisplay()
        }
        if let pending, !pending.stillMatches(frame, now: time) { work?.cancel() }
        guard work == nil, frame.timestamp - lastRequest >= 0.25, frame.stillMatches(frame, now: time) else { return }
        lastRequest = frame.timestamp
        pending = frame
        work = Task { [weak self] in
            defer { self?.work = nil; self?.pending = nil }
            guard !Task.isCancelled, let parts = try? await analyze(), !Task.isCancelled,
                  let self, isVisible, let current = currentFrame(), frame.stillMatches(current, now: now()) else { return }
            displayed = frame
            let findings = overlay.show(parts, frame: frame)
            if overflow != findings { overflow = findings }
        }
    }
}

struct LiveFindings: Identifiable, Equatable {
    let count: Int
    let names: [String]
    var id: [String] { names }
}

/// Both camera views use the same read-only snapshot. An open list stays still while reading.
struct LiveFindingsButton: View {
    @ObservedObject var preview: LivePartPreview
    @State private var snapshot: LiveFindings?

    var body: some View {
        ZStack {
            if let findings = preview.overflow {
                Button("Alle fund (\(findings.count))") { snapshot = preview.overflow }
                    .buttonStyle(.borderedProminent).tint(.black.opacity(0.82))
                    .accessibilityIdentifier("live-findings")
                    .accessibilityHint("Viser listen fra kamerabilledet ved tryk.")
            }
        }
        .sheet(item: $snapshot) { findings in
            NavigationStack {
                List(findings.names, id: \.self) { Text($0) }
                    .navigationTitle("Fund ved åbning (\(findings.count))")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { snapshot = nil } } }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

struct LivePartControls: View {
    @ObservedObject var preview: LivePartPreview
    let savedPhotos: Int
    let surfaceCount: Int
    let ended: Bool

    private var counts: some View {
        Text("\(savedPhotos) fotos · \(surfaceCount) flader").font(.footnote).monospacedDigit()
    }

    @ViewBuilder private var visibility: some View {
        if !ended {
            Toggle("Vis billedforslag", isOn: Binding(get: { preview.isVisible }, set: preview.setVisible))
                .frame(minHeight: 44)
                .accessibilityHint("Viser genkendte bygningsdele i kamerabilledet.")
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) { counts; visibility }.fixedSize()
            VStack { counts; visibility }
        }
    }
}

final class LivePartOverlay: UIView {
    private struct Mark {
        let part: LivePartSegment
        let label: CGRect
    }

    private var marks: [Mark] = []
    private var frameInfo: LivePartFrame?
    private var font: UIFont { .preferredFont(forTextStyle: .caption1) }

    init() {
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        accessibilityLabel = "Billedforslag i kameraet"
        accessibilityTraits = .image
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { nil }

    func clear() {
        guard frameInfo != nil else { return }
        marks = []
        frameInfo = nil
        isAccessibilityElement = false
        accessibilityValue = nil
        setNeedsDisplay()
    }

    func show(_ segments: [LivePartSegment], frame: LivePartFrame) -> LiveFindings? {
        frameInfo = frame
        marks = []
        let viewport = CGRect(origin: .zero, size: frame.viewport)
        // Give radiator measurements and framing guidance room before ordinary object names.
        let prioritized = segments.filter { $0.radiatorReading != nil } + segments.filter { $0.radiatorReading == nil }
        var visible: [Detection] = []
        for part in prioritized {
            let outline = part.mask?.boundingBoxOfPath ?? part.detection.box
            let box = outline.applying(frame.uprightToView).intersection(viewport)
            guard !box.isNull, !box.isEmpty else { continue }
            visible.append(part.detection)
            guard marks.count < 6, part.radiatorReading == .clipped || (box.width >= 12 && box.height >= 8) else { continue }
            let size = (part.caption as NSString).boundingRect(
                with: CGSize(width: max(1, viewport.width - 16), height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil).size
            let width = ceil(size.width) + 12, height = ceil(size.height) + 6
            guard width + 4 <= viewport.width, height + 4 <= viewport.height else { continue }
            let x = min(max(2, box.minX), viewport.maxX - width - 2)
            let positions = [box.minY, box.maxY - height, box.midY - height / 2]
            let candidates = positions.map { CGRect(x: x, y: min(max(2, $0), viewport.maxY - height - 2), width: width, height: height) }
            guard let label = candidates.first(where: { candidate in
                !marks.contains { $0.label.insetBy(dx: -3, dy: -3).intersects(candidate) }
            }) else { continue }
            marks.append(Mark(part: part, label: label))
        }
        // One focus target lets VoiceOver inspect the current suggestions on demand.
        let readings = marks.filter { $0.part.radiatorReading != nil }.map(\.part.caption)
        let names = Detection.countedNames(marks.filter { $0.part.radiatorReading == nil }.map(\.part.detection))
        let summary = (readings + names).joined(separator: ", ")
        isAccessibilityElement = !marks.isEmpty
        if accessibilityValue != summary { accessibilityValue = summary }
        setNeedsDisplay()
        guard visible.count > marks.count else { return nil }
        return LiveFindings(count: visible.count, names: Detection.countedNames(visible))
    }

    override func draw(_ rect: CGRect) {
        guard let frameInfo, bounds.size == frameInfo.viewport, let context = UIGraphicsGetCurrentContext() else { return }
        let transform = frameInfo.uprightToView
        let accent = UIColor(red: 0.42, green: 0.94, blue: 0.80, alpha: 1)
        for mark in marks {
            context.saveGState()
            if let mask = mark.part.mask {
                context.concatenate(transform)
                context.addPath(mask)
                context.setFillColor(accent.withAlphaComponent(0.27).cgColor)
                context.fillPath()
            } else {
                context.setStrokeColor(accent.cgColor)
                context.setLineDash(phase: 0, lengths: [5, 4])
                context.stroke(mark.part.detection.box.applying(transform), width: 1.5)
            }
            context.restoreGState()
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
        for mark in marks {
            UIColor(white: 0.06, alpha: 0.88).setFill()
            UIBezierPath(roundedRect: mark.label, cornerRadius: 5).fill()
            (mark.part.caption as NSString).draw(with: mark.label.insetBy(dx: 6, dy: 3),
                                                options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                attributes: attributes, context: nil)
        }
    }
}
