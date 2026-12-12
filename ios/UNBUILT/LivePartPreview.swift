import CoreImage
import OSLog
import simd
import SwiftUI
import UIKit

/// Clockwise rotation from the rear sensor to the image shown in the viewfinder.
/// The raw values are also stored in FrameEvidence as EXIF orientations.
enum CameraImageRotation: UInt32 {
    case landscapeRight = 1
    case landscapeLeft = 3
    case portrait = 6
    case portraitUpsideDown = 8

    init?(interfaceOrientation: UIInterfaceOrientation) {
        switch interfaceOrientation {
        case .landscapeRight: self = .landscapeRight
        case .landscapeLeft: self = .landscapeLeft
        case .portrait: self = .portrait
        case .portraitUpsideDown: self = .portraitUpsideDown
        default: return nil
        }
    }

    var angle: CGFloat {
        switch self {
        case .landscapeRight: 0
        case .portrait: 90
        case .landscapeLeft: 180
        case .portraitUpsideDown: 270
        }
    }

    /// Both spaces are normalized with a top-left origin.
    var uprightToSensor: CGAffineTransform {
        switch self {
        case .landscapeRight: .identity
        case .portrait: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 1)
        case .landscapeLeft: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 1, ty: 1)
        case .portraitUpsideDown: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1, ty: 0)
        }
    }

    func uprightImage(_ buffer: CVPixelBuffer) -> CIImage {
        CIImage(cvPixelBuffer: buffer).oriented(forExifOrientation: Int32(rawValue))
    }
}

struct CameraViewGeometry: Equatable {
    let interfaceOrientation: UIInterfaceOrientation
    let rotation: CameraImageRotation
    let viewport: CGSize

    @MainActor init?(view: UIView) {
        guard let scene = view.window?.windowScene else { return nil }
        self.init(interfaceOrientation: scene.effectiveGeometry.interfaceOrientation, viewport: view.bounds.size)
    }

    init?(interfaceOrientation: UIInterfaceOrientation, viewport: CGSize) {
        guard viewport.width > 0, viewport.height > 0,
              let rotation = CameraImageRotation(interfaceOrientation: interfaceOrientation) else { return nil }
        self.interfaceOrientation = interfaceOrientation
        self.rotation = rotation
        self.viewport = viewport
    }

    func aspectFilledImageRect(sensorSize: CGSize) -> CGRect {
        let size = interfaceOrientation.isPortrait ? CGSize(width: sensorSize.height, height: sensorSize.width) : sensorSize
        let scale = max(viewport.width / size.width, viewport.height / size.height)
        let width = size.width * scale, height = size.height * scale
        return CGRect(x: (viewport.width - width) / 2, y: (viewport.height - height) / 2, width: width, height: height)
    }
}

struct LivePartSegment {
    var detection: Detection
    /// Foreground runs in the upright image, normalized with origin at the top left.
    let mask: CGPath?
    var radiatorReading: RadiatorFrontReading?
    var checklistItem: RoomScanChecklistItem?

    var caption: String {
        if let checklistItem {
            let status = "\(checklistItem.name) · \(checklistItem.status.label)"
            return radiatorReading.map { status + "\n" + $0.text } ?? status
        }
        return radiatorReading.map { detection.previewName + " · " + $0.text } ?? detection.previewName
    }

    var accessibilityCaption: String {
        guard let checklistItem else { return caption }
        return radiatorReading.map { checklistItem.accessibilityLabel + ", " + $0.text } ?? checklistItem.accessibilityLabel
    }
}

struct LivePartFrame {
    private enum Scene {
        case tracked(simd_float4x4, [UInt8]?)
        case luminance([UInt8])
    }

    private(set) var timestamp: TimeInterval
    let viewport: CGSize
    let rotation: CameraImageRotation
    let uprightToView: CGAffineTransform
    private let scene: Scene

    var visibleImageRect: CGRect {
        CGRect(origin: .zero, size: viewport).applying(uprightToView.inverted())
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    init(timestamp: TimeInterval, camera: simd_float4x4?, viewport: CGSize, displayTransform: CGAffineTransform,
         rotation: CameraImageRotation = .portrait, pixels: CVPixelBuffer? = nil) {
        self.timestamp = timestamp
        self.viewport = viewport
        self.rotation = rotation
        let luminance = pixels.flatMap(PhotoCameraFrames.luminance)
        scene = camera.map { .tracked($0, luminance) } ?? .luminance(luminance ?? [])
        uprightToView = rotation.uprightToSensor
            .concatenating(displayTransform)
            .concatenating(CGAffineTransform(scaleX: viewport.width, y: viewport.height))
    }

    init(timestamp: TimeInterval, luminance: [UInt8], viewport: CGSize, imageRect: CGRect,
         rotation: CameraImageRotation = .portrait) {
        self.timestamp = timestamp
        self.viewport = viewport
        self.rotation = rotation
        scene = .luminance(luminance)
        uprightToView = CGAffineTransform(a: imageRect.width, b: 0, c: 0, d: imageRect.height,
                                          tx: imageRect.minX, ty: imageRect.minY)
    }

    func stillMatches(_ current: Self, now: TimeInterval) -> Bool {
        guard current.timestamp >= timestamp, current.viewport == viewport, current.rotation == rotation,
              current.uprightToView == uprightToView else { return false }
        switch (scene, current.scene) {
        case let (.tracked(camera, first), .tracked(latest, last)):
            guard (first == nil) == (last == nil) else { return false }
            if let first, let last, !Self.matchesLuminance(first, last) { return false }
            guard now - timestamp < 0.9,
                  simd_distance(camera.columns.3.xyz, latest.columns.3.xyz) < 0.10 else { return false }
            let rotation = simd_quatf(camera)
            let currentRotation = simd_quatf(latest)
            return abs(simd_dot(rotation.vector, currentRotation.vector)) > cos(5 * Float.pi / 360)
        case let (.luminance(first), .luminance(latest)):
            // A cold model may take time. Accept its answer while fresh frames still show the same subject.
            return now - current.timestamp < 0.65 && Self.matchesLuminance(first, latest)
        default:
            return false
        }
    }

    private static func matchesLuminance(_ first: [UInt8], _ latest: [UInt8]) -> Bool {
        guard first.count == latest.count, !first.isEmpty else { return false }
        var difference = 0, changed = 0
        for (a, b) in zip(first, latest) {
            let delta = abs(Int(a) - Int(b))
            difference += delta
            if delta > 32 { changed += 1 }
        }
        return difference < first.count * 12 && changed * 12 < first.count
    }

    /// Renew freshness against the original pose and subject, so small steps cannot accumulate drift.
    func revalidated(by current: Self, now: TimeInterval) -> Self? {
        guard stillMatches(current, now: now) else { return nil }
        var anchor = self
        anchor.timestamp = current.timestamp
        return anchor
    }
}

struct LivePartPreferences: Equatable {
    static let yoloEKey = "showYOLOEPreview"
    static let yoloV8Key = "showYOLOv8Preview"
    static let typesKey = "liveBuildingPartTypes"

    static let store: UserDefaults = {
        let process = ProcessInfo.processInfo
        if process.arguments.contains("-ui-testing") {
            let suite = process.environment["UNBUILT_TEST_LIVE_PREFERENCES_SUITE"] ?? "unbuilt.ui-tests"
            if let defaults = UserDefaults(suiteName: suite) { return defaults }
        }
        return .standard
    }()

    let yoloE: Bool
    let yoloV8: Bool
    let mirage: Bool
    /// nil means all types. An empty set means live suggestions are paused.
    let labels: Set<String>?

    init(_ defaults: UserDefaults) {
        yoloE = defaults.object(forKey: Self.yoloEKey) as? Bool ?? true
        yoloV8 = defaults.object(forKey: Self.yoloV8Key) as? Bool ?? true
        mirage = defaults.bool(forKey: MiragePreview.preference)
        labels = Self.selectedLabels(defaults.string(forKey: Self.typesKey))
    }

    static func selectedLabels(_ stored: String?) -> Set<String>? {
        stored.map { value in
            let names = BuildingPartCatalogue.shared?.names ?? [:]
            return Set(value.split(separator: "\n").map(String.init).filter { names[$0] != nil })
        }
    }

    func includes(_ detection: Detection) -> Bool {
        labels?.contains(detection.label) ?? true
    }
}

/// Each model has one in-flight request. Neither viewfinder pipeline writes photos or jobs.
@MainActor
final class LivePartPreview: ObservableObject {
    @Published private(set) var overflow: LiveFindings?
    @Published private(set) var isVisible: Bool
    let overlay = LivePartOverlay()
    let checklist: RoomScanChecklist?
    private let defaults: UserDefaults
    private let now: () -> TimeInterval
    private static let preference = "showLiveBuildingPartSuggestions"
    private var work: Task<Void, Never>?
    private var pending: LivePartFrame?
    private(set) var displayed: LivePartFrame?
    private var primaryFrame: LivePartFrame?
    private var primary: [LivePartSegment] = []
    private var lastRequest = -Double.infinity
    private var specialistWork: Task<Void, Never>?
    private var sceneAnchor: LivePartFrame?
    private var nextSpecialist = Double.infinity
    private var additional: [Detection] = []
    private var mirageWork: Task<Void, Never>?
    private var mirageFrame: LivePartFrame?
    private var mirage: [Detection] = []
    private var nextMirage = Double.infinity
    private var preferences: LivePartPreferences
    private static let logger = Logger(subsystem: "dk.fremtidenstegnestue.unbuilt", category: "Mirage")

    init(defaults: UserDefaults = LivePartPreferences.store, now: @escaping () -> TimeInterval = CACurrentMediaTime,
         checklist: RoomScanChecklist? = nil) {
        self.defaults = defaults
        self.now = now
        self.checklist = checklist
        preferences = LivePartPreferences(defaults)
        isVisible = defaults.object(forKey: Self.preference) as? Bool ?? true
    }

    func setVisible(_ value: Bool) {
        isVisible = value
        defaults.set(value, forKey: Self.preference)
        if !value { invalidate() }
    }

    func invalidate() {
        work?.cancel()
        specialistWork?.cancel()
        mirageWork?.cancel()
        mirageFrame = nil
        mirage = []
        nextMirage = .infinity
        sceneAnchor = nil
        pending = nil
        primaryFrame = nil
        primary = []
        additional = []
        lastRequest = -Double.infinity
        nextSpecialist = .infinity
        clearDisplay()
    }

    private func clearDisplay() {
        displayed = nil
        overlay.clear()
        checklist?.clearCurrent()
        if overflow != nil { overflow = nil }
    }

    private func refreshPreferences() {
        let updated = LivePartPreferences(defaults)
        guard updated != preferences else { return }
        let typesChanged = updated.labels != preferences.labels
        if typesChanged || updated.yoloE != preferences.yoloE {
            work?.cancel()
            pending = nil
            lastRequest = -.infinity
            primary = updated.yoloE ? primary.filter { updated.includes($0.detection) } : []
            if primary.isEmpty { primaryFrame = nil }
        }
        if typesChanged || updated.yoloV8 != preferences.yoloV8 {
            specialistWork?.cancel()
            nextSpecialist = min(nextSpecialist, now() + 0.30)
            additional = updated.yoloV8 ? additional.filter(updated.includes) : []
        }
        if typesChanged || updated.mirage != preferences.mirage {
            mirageWork?.cancel()
            mirage = updated.mirage ? mirage.filter(updated.includes) : []
            if mirage.isEmpty { mirageFrame = nil }
            nextMirage = min(nextMirage, now() + 0.30)
        }
        preferences = updated
        if let displayed { show(displayed) }
    }

    func refreshDocumentation() {
        refreshPreferences()
        guard checklist?.refreshCatalogue() == true, let displayed else { return }
        render(displayed, resolve: true, allowNewTracks: false)
    }

    func avoidCameraControls(_ rects: [CGRect]) {
        guard overlay.excludedLabelRects != rects else { return }
        overlay.excludedLabelRects = rects
        guard let displayed else { return }
        guard displayed.stillMatches(displayed, now: now()) else { invalidate(); return }
        render(displayed, resolve: false, allowNewTracks: false)
    }

    func setMissingOnly(_ value: Bool) {
        refreshPreferences()
        checklist?.missingOnly = value
        if let displayed { render(displayed, resolve: false, allowNewTracks: false) }
    }

    func setDocumented(_ item: RoomScanChecklistItem) -> Bool {
        guard checklist?.setDocumented(item) == true else { return false }
        refreshDocumentation()
        return true
    }

    private func show(_ current: LivePartFrame, resolve: Bool = false, allowNewTracks: Bool = false) {
        primaryFrame = primaryFrame?.revalidated(by: current, now: now())
        if primaryFrame == nil { primary = [] }
        guard primaryFrame != nil || !additional.isEmpty || !mirage.isEmpty else {
            clearDisplay()
            return
        }
        displayed = current
        render(current, resolve: resolve, allowNewTracks: allowNewTracks)
    }

    private func render(_ current: LivePartFrame, resolve: Bool, allowNewTracks: Bool) {
        var parts = PhotoAnalysis.combine(primary, additional: additional + mirage)
        if let checklist {
            // Experimental boxes are transient, including when a scan keeps tracks for its regular proposals.
            checklist.update(parts.map(\.detection).filter { !$0.isMirage }, in: current.visibleImageRect,
                             resolve: resolve, allowNewTracks: allowNewTracks)
            for index in parts.indices {
                parts[index].checklistItem = checklist.item(for: parts[index].detection)
            }
            if checklist.missingOnly { parts.removeAll { $0.checklistItem?.status == .documented } }
        }
        let findings = overlay.show(parts, frame: current)
        if overflow != findings { overflow = findings }
    }

    func refresh(_ frame: LivePartFrame, pixels: CVPixelBuffer, calibration: (() -> SpatialProjector)? = nil,
                 currentFrame: @escaping () -> LivePartFrame?) {
        refresh(frame, analyze: { [weak self] in
                    try await PhotoAnalysis.shared.liveSegments(pixels, rotation: frame.rotation, calibration: calibration,
                                                                allowedLabels: self?.preferences.labels)
                }, supplement: { [weak self] in
                    let labels = self?.preferences.labels
                    let detections = try await PhotoPartsInference.shared.liveDetections(pixels, rotation: frame.rotation)
                        .filter { labels?.contains($0.label) ?? true }
                    guard let calibration, !detections.isEmpty else { return detections }
                    try Task.checkCancellation()
                    let projector = calibration()
                    let limit = PhotoAnalysis.previewSpatialLimit
                    return detections.prefix(limit).map(projector.calibrated) + Array(detections.dropFirst(limit))
                }, mirage: {
                    try await MiragePreview.shared.detections(pixels, rotation: frame.rotation)
                }, currentFrame: currentFrame)
    }

    func refresh(_ frame: LivePartFrame, analyze: @escaping @MainActor () async throws -> [LivePartSegment],
                 supplement: (@MainActor () async throws -> [Detection])? = nil,
                 mirage detectMirage: (@MainActor () async throws -> [Detection])? = nil,
                 currentFrame: @escaping () -> LivePartFrame?) {
        guard isVisible else { return }
        refreshPreferences()
        guard preferences.labels?.isEmpty != true else { return }
        let time = now()
        guard frame.stillMatches(frame, now: time) else { invalidate(); return }
        if let anchor = sceneAnchor?.revalidated(by: frame, now: time) {
            sceneAnchor = anchor
        } else {
            invalidate()
            sceneAnchor = frame
            nextSpecialist = frame.timestamp + 0.30
            nextMirage = frame.timestamp + 0.30
        }
        if preferences.mirage, let detectMirage { refreshMirage(frame, detect: detectMirage, currentFrame: currentFrame) }
        if let source = primaryFrame {
            primaryFrame = source.revalidated(by: frame, now: time)
            if primaryFrame == nil { show(frame) }
        }
        if let source = pending {
            pending = source.revalidated(by: frame, now: time)
            if pending == nil { work?.cancel() }
        }
        if preferences.yoloE, work == nil, frame.timestamp - lastRequest >= 0.25 {
            lastRequest = frame.timestamp
            pending = frame
            work = Task { [weak self] in
                defer { self?.work = nil; self?.pending = nil }
                guard !Task.isCancelled, let parts = try? await analyze(), let self else { return }
                refreshPreferences()
                guard !Task.isCancelled, isVisible, let current = currentFrame(),
                      sceneAnchor?.stillMatches(current, now: now()) == true,
                      let source = pending?.revalidated(by: current, now: now()) else { return }
                primary = parts.filter { self.preferences.includes($0.detection) }
                primaryFrame = source
                checklist?.refreshCatalogue()
                show(current, resolve: true, allowNewTracks: true)
            }
        }

        guard preferences.yoloV8, let supplement, specialistWork == nil, frame.timestamp >= nextSpecialist else { return }
        // Keep this frame's pose/image as the anchor for its boxes until the scene changes.
        sceneAnchor = frame
        nextSpecialist = .infinity
        specialistWork = Task { [weak self] in
            defer { self?.specialistWork = nil }
            guard !Task.isCancelled else { return }
            let detections = try? await supplement()
            guard let self else { return }
            refreshPreferences()
            guard !Task.isCancelled, isVisible else { return }
            guard let detections, let current = currentFrame(),
                  sceneAnchor?.stillMatches(current, now: now()) == true else {
                nextSpecialist = now() + 2
                return
            }
            additional = detections.filter(preferences.includes)
            checklist?.refreshCatalogue()
            show(current, resolve: true, allowNewTracks: true)
        }
    }

    private func refreshMirage(_ frame: LivePartFrame,
                               detect: @escaping @MainActor () async throws -> [Detection],
                               currentFrame: @escaping () -> LivePartFrame?) {
        if let source = mirageFrame {
            mirageFrame = source.revalidated(by: frame, now: now())
            if mirageFrame == nil {
                mirageWork?.cancel()
                mirage = []
                nextMirage = frame.timestamp + 0.30
                show(frame)
            }
        }
        guard mirageWork == nil, frame.timestamp >= nextMirage,
              !frame.visibleImageRect.isEmpty else { return }
        mirageFrame = frame
        nextMirage = .infinity
        mirageWork = Task { [weak self] in
            defer { self?.mirageWork = nil }
            guard !Task.isCancelled else { return }
            let detections: [Detection]?
            do {
                detections = try await detect()
            } catch {
                if !Task.isCancelled {
                    let detail = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
                    Self.logger.error("\(detail ?? error.localizedDescription, privacy: .public)")
                }
                detections = nil
            }
            guard let self else { return }
            refreshPreferences()
            guard !Task.isCancelled, isVisible else { return }
            guard let detections, let current = currentFrame(),
                  sceneAnchor?.stillMatches(current, now: now()) == true,
                  let source = mirageFrame?.revalidated(by: current, now: now()) else {
                mirageFrame = nil
                nextMirage = now() + 4
                return
            }
            mirageFrame = source
            mirage = detections.filter(preferences.includes)
            show(current)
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
    fileprivate var excludedLabelRects: [CGRect] = []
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
                let padded = candidate.insetBy(dx: -3, dy: -3)
                return !excludedLabelRects.contains { $0.intersects(padded) } && !marks.contains { $0.label.intersects(padded) }
            }) else { continue }
            marks.append(Mark(part: part, label: label))
        }
        // One focus target lets VoiceOver inspect the current suggestions on demand.
        let detailed = marks.filter { $0.part.checklistItem != nil || $0.part.radiatorReading != nil }
        let readings = detailed.map(\.part.accessibilityCaption)
        let names = Detection.countedNames(marks.filter { $0.part.checklistItem == nil && $0.part.radiatorReading == nil }
            .map(\.part.detection))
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
