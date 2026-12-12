import SwiftUI
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers
#if !targetEnvironment(simulator)
import ARKit
import RealityKit
#endif

struct AcquiredPhoto {
    let id: UUID
    let bytes: Data
    let metadata: PhotoCaptureMetadata
    var depthSidecar: Data?
}

struct PhotoAcquisition: View {
    private enum CameraOpening: Int, Identifiable {
        case manual, newRoom
        var id: Self { self }
    }

    var offersCamera = true
    var roomID: UUID?
    var takeCameraRequest: () -> Bool = { false }
    let save: (AcquiredPhoto, String?) async throws -> Void
    @Environment(\.dynamicTypeSize) private var size
    @State private var camera: CameraOpening?
    @State private var files = false
    @State private var picker: PhotosPickerItem?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        let cameraAvailable = offersCamera && RearPhotoCamera.device != nil
        VStack(spacing: 8) {
            ActionGroup {
                if cameraAvailable {
                    ActionButton("Tag foto", .primary, systemImage: "camera.fill") { Task { await openCamera(.manual) } }
                }
                HStack(spacing: 10) {
                    PhotosPicker(selection: $picker, matching: .images, preferredItemEncoding: .current) {
                        Group {
                            if cameraAvailable && !size.isAccessibilitySize {
                                Image(systemName: "photo.on.rectangle").frame(width: 52)
                            } else {
                                Label("Vælg foto", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                            }
                        }
                        .font(.headline).frame(minHeight: 52).contentShape(Rectangle())
                        .foregroundStyle(cameraAvailable ? Palette.ink : Palette.buttonText)
                        .background(cameraAvailable ? Palette.search : Palette.brown, in: RoundedRectangle(cornerRadius: 9))
                    }.accessibilityLabel("Vælg foto")
                    Button { files = true } label: {
                        Image(systemName: "folder").font(.headline)
                            .frame(minWidth: 52, minHeight: 52)
                            .foregroundStyle(Palette.ink).background(Palette.search, in: RoundedRectangle(cornerRadius: 9))
                    }.accessibilityLabel("Vælg billedfil")
                }
            }.disabled(working)
            if working { ProgressView("Behandler foto …").font(.footnote).tint(Palette.ink) }
        }
        .alert("Fotofejl", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
        .task {
            if takeCameraRequest() { await openCamera(.newRoom) }
        }
        .onChange(of: picker) { _, item in
            guard let item else { return }
            Task {
                await acquire {
                    guard let bytes = try await item.loadTransferable(type: Data.self) else {
                        throw MotorError("Det valgte foto kunne ikke læses.")
                    }
                    return (AcquiredPhoto(id: UUID(), bytes: bytes, metadata: PhotoCaptureMetadata(source: "Fotos")), nil)
                }
                picker = nil
            }
        }
        .fileImporter(isPresented: $files, allowedContentTypes: [.image]) { result in
            Task {
                await acquire {
                    let url = try result.get()
                    return try await Task.detached {
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        let photo = AcquiredPhoto(id: UUID(), bytes: try Data(contentsOf: url),
                                                  metadata: PhotoCaptureMetadata(source: "Filer"))
                        return (photo, url.pathExtension)
                    }.value
                }
            }
        }
        .fullScreenCover(item: $camera) { opening in
            CameraCapture(roomID: roomID, closeOnInterruption: opening == .newRoom,
                          saveRoomPhoto: { try await save($0, nil) }) { result in
                camera = nil
                if let result {
                    Task { await acquire { (try result.get(), nil) } }
                }
            }.ignoresSafeArea()
        }
    }

    @MainActor private func acquire(load: () async throws -> (AcquiredPhoto, String?)) async {
        working = true
        error = nil
        defer { working = false }
        do {
            let (photo, ext) = try await load()
            try await save(photo, ext)
        } catch let failure as CocoaError where failure.code == .userCancelled { }
        catch { self.error = error.localizedDescription }
    }

    static func canOpenCamera(available: Bool = RearPhotoCamera.device != nil,
                              authorization: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)) -> Bool {
        available && (authorization == .authorized || authorization == .notDetermined)
    }

    @MainActor private func openCamera(_ opening: CameraOpening) async {
        let allowed = await AVCaptureDevice.requestAccess(for: .video)
        guard !Task.isCancelled else { return }
        guard allowed else {
            error = "Giv adgang til kameraet i Indstillinger, eller vælg et eksisterende foto."
            return
        }
        error = nil
        camera = opening
    }
}

private struct CameraCapture: UIViewControllerRepresentable {
    let roomID: UUID?
    let closeOnInterruption: Bool
    let saveRoomPhoto: (AcquiredPhoto) async throws -> Void
    let finish: (Result<AcquiredPhoto, Error>?) -> Void

    func makeUIViewController(context: Context) -> CameraController {
        CameraController(liveParts: roomID.map { _ in LivePartPreview() }, roomID: roomID,
                         closeOnInterruption: closeOnInterruption, saveRoomPhoto: saveRoomPhoto, onCapture: finish)
    }
    func updateUIViewController(_ controller: CameraController, context: Context) {}
}

/// AVFoundation owns the landscape buffers. Keep only the most recent sampled frame across queues.
final class PhotoCameraFrames: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    struct Frame {
        let pixels: CVPixelBuffer
        let luminance: [UInt8]
        let timestamp: TimeInterval
    }

    private let lock = NSLock()
    private var latest: Frame?
    private var lastSample = -Double.infinity // Only accessed on the sample-buffer delegate queue.

    func current() -> Frame? { lock.withLock { latest } }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        let time = CACurrentMediaTime()
        guard time - lastSample >= 0.09, let pixels = CMSampleBufferGetImageBuffer(sample),
              let luminance = Self.luminance(of: pixels) else { return }
        lastSample = time
        let frame = Frame(pixels: pixels, luminance: luminance, timestamp: time)
        lock.withLock { latest = frame }
    }

    static func luminance(of pixels: CVPixelBuffer) -> [UInt8]? {
        guard CVPixelBufferGetPlaneCount(pixels) == 2,
              CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let plane = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { return nil }
        let luma = plane.assumingMemoryBound(to: UInt8.self)
        let width = CVPixelBufferGetWidthOfPlane(pixels, 0), height = CVPixelBufferGetHeightOfPlane(pixels, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
        var grid: [UInt8] = []
        grid.reserveCapacity(16 * 12)
        for row in 0..<12 {
            let y = (2 * row + 1) * height / 24
            for column in 0..<16 {
                let x = (2 * column + 1) * width / 32
                grid.append(luma[y * stride + x])
            }
        }
        return grid
    }
}

/// Camera hardware operations run on the controller's serial session queue.
protocol PhotoCameraDevice: AnyObject {
    var session: AVCaptureSession { get }
    /// Starts still capture and reports whether the optional video stream is available.
    func start(roomSuggestions: Bool) throws -> Bool
    func deliverFrames(to receiver: PhotoCameraFrames?)
    func capture(rotation: CameraImageRotation, _ completion: @escaping (Result<Data, Error>) -> Void)
}

private final class RearPhotoCamera: NSObject, PhotoCameraDevice, AVCapturePhotoCaptureDelegate {
    static var device: AVCaptureDevice? {
        #if targetEnvironment(simulator)
        nil
        #else
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        #endif
    }

    let session = AVCaptureSession()
    private let photo = AVCapturePhotoOutput()
    private let video = AVCaptureVideoDataOutput()
    private let framesQueue = DispatchQueue(label: "dk.unbuilt.camera.frames", qos: .userInitiated)
    private let lock = NSLock()
    private var completions: [Int64: (Result<Data, Error>) -> Void] = [:]

    func start(roomSuggestions: Bool) throws -> Bool {
        if session.inputs.isEmpty { try configure(roomSuggestions: roomSuggestions) }
        if !session.isRunning { session.startRunning() }
        if !session.isRunning, session.outputs.contains(video) {
            session.beginConfiguration()
            session.removeOutput(video)
            session.commitConfiguration()
            session.startRunning()
        }
        guard session.isRunning else { throw MotorError("Kameraet kunne ikke startes.") }
        return session.outputs.contains(video)
    }

    private func configure(roomSuggestions: Bool) throws {
        guard let camera = Self.device else {
            throw MotorError("Kameraet er ikke tilgængeligt.")
        }
        let input = try AVCaptureDeviceInput(device: camera)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard session.canAddInput(input) else { throw MotorError("Kameraet kunne ikke startes.") }
        session.addInput(input)
        guard session.canAddOutput(photo) else {
            session.removeInput(input)
            throw MotorError("Kameraet kan ikke levere et foto.")
        }
        session.addOutput(photo)
        // The extra stream is optional. Still photography is usable with just the photo output.
        guard roomSuggestions, session.canAddOutput(video) else { return }
        session.addOutput(video)
        let formats = [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        guard let format = formats.first(where: { video.availableVideoPixelFormatTypes.contains($0) }),
              let connection = video.connection(with: .video), connection.isVideoRotationAngleSupported(0) else {
            session.removeOutput(video)
            return
        }
        video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
        video.alwaysDiscardsLateVideoFrames = true
        connection.videoRotationAngle = 0 // The detector applies the viewfinder rotation to the sensor pixels.
        connection.isEnabled = false
    }

    func deliverFrames(to receiver: PhotoCameraFrames?) {
        guard let connection = video.connection(with: .video) else { return }
        video.setSampleBufferDelegate(receiver, queue: receiver == nil ? nil : framesQueue)
        connection.isEnabled = receiver != nil
    }

    func capture(rotation: CameraImageRotation, _ completion: @escaping (Result<Data, Error>) -> Void) {
        if let connection = photo.connection(with: .video), connection.isVideoRotationAngleSupported(rotation.angle) {
            connection.videoRotationAngle = rotation.angle
        }
        let settings = AVCapturePhotoSettings()
        lock.withLock { completions[settings.uniqueID] = completion }
        photo.capturePhoto(with: settings, delegate: self)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?) {
        // A late final callback for a processed photo must never complete the next shutter.
        let completion = lock.withLock { completions.removeValue(forKey: settings.uniqueID) }
        completion?(.failure(error ?? MotorError("Kameraet leverede ikke et foto.")))
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let completion = lock.withLock { completions.removeValue(forKey: photo.resolvedSettings.uniqueID) }
        completion?(Result {
            if let error { throw error }
            guard let data = photo.fileDataRepresentation() else { throw MotorError("Fotoet kunne ikke gemmes.") }
            return data
        })
    }
}

final class CameraController: UIViewController {
    private enum Shot {
        case ready
        case capturing(UUID)
        case saving
        case retry(AcquiredPhoto, String)
    }

    private let camera: PhotoCameraDevice
    private let queue = DispatchQueue(label: "dk.unbuilt.camera", qos: .userInitiated)
    private let saveRoomPhoto: ((AcquiredPhoto) async throws -> Void)?
    private let finish: (Result<AcquiredPhoto, Error>?) -> Void
    private lazy var preview = AVCaptureVideoPreviewLayer(session: camera.session)
    private let exit = UIButton(type: .system)
    private let shutter = UIButton(type: .system)
    private let status = UILabel()
    private let visibility = UISwitch()
    private let suggestionsLabel = UILabel()
    private let liveParts: LivePartPreview?
    private let closeOnInterruption: Bool
    private let roomID: UUID?
    private var receiver: PhotoCameraFrames?
    private var polling: Task<Void, Never>?
    private var viewfinderGeometry: CameraViewGeometry?
    private var sceneObservation: NSKeyValueObservation?
    private var presented = false
    private var runID: UUID?
    private var sessionReady = false
    private var canShowSuggestions = false
    private var shot = Shot.ready { didSet { updateControls() } }
    private var savedPhotos = 0
    private var closeAfterShot = false
    private var active = false
    private var finished = false
    #if !targetEnvironment(simulator)
    private var depthPreview: ARView?
    private var depthEpoch = UUID()
    private var depthPolling: Task<Void, Never>?
    private var useStillCamera = false
    #endif

    init(camera: PhotoCameraDevice = RearPhotoCamera(), liveParts: LivePartPreview?, roomID: UUID?, closeOnInterruption: Bool,
         saveRoomPhoto: ((AcquiredPhoto) async throws -> Void)? = nil,
         onCapture: @escaping (Result<AcquiredPhoto, Error>?) -> Void) {
        self.camera = camera
        self.liveParts = liveParts
        self.roomID = roomID
        self.saveRoomPhoto = roomID == nil ? nil : saveRoomPhoto
        self.closeOnInterruption = closeOnInterruption
        self.finish = onCapture
        super.init(nibName: nil, bundle: nil)
    }
    convenience init(camera: PhotoCameraDevice, liveParts: LivePartPreview?, closeOnInterruption: Bool = false,
                     finish: @escaping (Result<Data, Error>?) -> Void) {
        self.init(camera: camera, liveParts: liveParts, roomID: nil, closeOnInterruption: closeOnInterruption) {
            finish($0?.map(\.bytes))
        }
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        if let liveParts { view.addSubview(liveParts.overlay) }
        exit.setTitle("Annuller", for: .normal)
        exit.addAction(UIAction { [weak self] _ in
            guard let self, self.exit.isEnabled else { return }
            self.finishOnce(nil)
        }, for: .touchUpInside)
        shutter.setTitle("Tag foto", for: .normal)
        shutter.isEnabled = false
        shutter.addTarget(self, action: #selector(capture), for: .touchUpInside)
        for button in [exit, shutter] {
            button.configuration = .filled()
            button.configuration?.baseBackgroundColor = .darkGray
            button.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(button)
        }
        NSLayoutConstraint.activate([
            exit.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            exit.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            exit.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            shutter.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            shutter.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
            shutter.heightAnchor.constraint(greaterThanOrEqualToConstant: 54), shutter.widthAnchor.constraint(greaterThanOrEqualToConstant: 140)
        ])
        if let liveParts {
            addVisibilitySwitch(liveParts)
            let findings = UIHostingController(rootView: LiveFindingsButton(preview: liveParts))
            findings.sizingOptions = .intrinsicContentSize
            findings.view.backgroundColor = .clear
            findings.view.translatesAutoresizingMaskIntoConstraints = false
            addChild(findings)
            view.addSubview(findings.view)
            findings.didMove(toParent: self)
            NSLayoutConstraint.activate([
                findings.view.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
                findings.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
                findings.view.leadingAnchor.constraint(greaterThanOrEqualTo: exit.trailingAnchor, constant: 8)
            ])
        }
        if saveRoomPhoto != nil { addPhotoStatus() }
        NotificationCenter.default.addObserver(self, selector: #selector(activate), name: UIApplication.didBecomeActiveNotification, object: nil)
        let inactive = closeOnInterruption ? #selector(closeInterruptedCamera) : #selector(deactivate)
        NotificationCenter.default.addObserver(self, selector: inactive, name: UIApplication.willResignActiveNotification, object: nil)
        if closeOnInterruption {
            NotificationCenter.default.addObserver(self, selector: #selector(closeInterruptedCamera),
                                                   name: AVCaptureSession.wasInterruptedNotification, object: camera.session)
        }
    }

    private func addPhotoStatus() {
        status.accessibilityIdentifier = "room-photo-status"
        status.font = .preferredFont(forTextStyle: .subheadline)
        status.adjustsFontForContentSizeCategory = true
        status.numberOfLines = 0
        status.textColor = .white
        let badge = UIStackView(arrangedSubviews: [status])
        badge.isHidden = true
        badge.backgroundColor = UIColor(white: 0.1, alpha: 0.9)
        badge.layer.cornerRadius = 12
        badge.isLayoutMarginsRelativeArrangement = true
        badge.directionalLayoutMargins = .init(top: 7, leading: 12, bottom: 7, trailing: 12)
        badge.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(badge)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: exit.leadingAnchor),
            badge.topAnchor.constraint(equalTo: exit.bottomAnchor, constant: 8),
            badge.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16)
        ])
    }

    private func updateControls() {
        switch shot {
        case .ready:
            exit.isEnabled = !finished
            exit.setTitle(savedPhotos == 0 ? "Annuller" : "Færdig", for: .normal)
            shutter.setTitle("Tag foto", for: .normal)
            shutter.isEnabled = sessionReady && !finished
            status.text = savedPhotos == 0 ? nil : (savedPhotos == 1 ? "1 foto gemt" : "\(savedPhotos) fotos gemt")
        case .capturing, .saving:
            exit.isEnabled = false
            shutter.isEnabled = false
            status.text = "Gemmer foto …"
        case .retry(_, let message):
            exit.isEnabled = !finished
            exit.setTitle("Luk kamera", for: .normal)
            shutter.setTitle("Gem igen", for: .normal)
            shutter.isEnabled = !finished
            status.text = "Fotoet kunne ikke gemmes.\n" + message
        }
        status.superview?.isHidden = status.text == nil
    }

    private func addVisibilitySwitch(_ liveParts: LivePartPreview) {
        suggestionsLabel.text = "Vis billedforslag"
        suggestionsLabel.font = .preferredFont(forTextStyle: .subheadline)
        suggestionsLabel.adjustsFontForContentSizeCategory = true
        suggestionsLabel.textColor = .white
        suggestionsLabel.numberOfLines = 0
        suggestionsLabel.isAccessibilityElement = false
        visibility.accessibilityLabel = suggestionsLabel.text
        visibility.isOn = liveParts.isVisible
        visibility.addTarget(self, action: #selector(toggleSuggestions), for: .valueChanged)
        let row = UIStackView(arrangedSubviews: [suggestionsLabel, visibility])
        row.spacing = 12
        row.alignment = .center
        row.backgroundColor = UIColor(white: 0.1, alpha: 0.9)
        row.layer.cornerRadius = 12
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = .init(top: 7, leading: 14, bottom: 7, trailing: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(row)
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: shutter.topAnchor, constant: -12)
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview.frame = view.bounds
        liveParts?.overlay.frame = view.bounds
        #if !targetEnvironment(simulator)
        depthPreview?.frame = view.bounds
        #endif
        updateViewfinderGeometry()
        if let liveParts, roomID != nil {
            let controls: [UIView?] = [exit, shutter, visibility.superview, status.superview, children.first?.viewIfLoaded]
            var exclusions = controls.compactMap { control -> CGRect? in
                guard let control, !control.isHidden, !control.bounds.isEmpty else { return nil }
                return control.convert(control.bounds, to: liveParts.overlay)
            }
            let safe = view.safeAreaLayoutGuide.layoutFrame
            exclusions.append(CGRect(x: 0, y: 0, width: view.bounds.width, height: safe.minY))
            exclusions.append(CGRect(x: 0, y: safe.maxY, width: view.bounds.width, height: view.bounds.maxY - safe.maxY))
            liveParts.avoidCameraControls(exclusions)
        }
    }

    @discardableResult
    private func updateViewfinderGeometry() -> CameraViewGeometry? {
        let geometry = CameraViewGeometry(view: view)
        if geometry != viewfinderGeometry {
            viewfinderGeometry = geometry
            liveParts?.invalidate()
        }
        if let angle = geometry?.rotation.angle, let connection = preview.connection,
           connection.videoRotationAngle != angle, connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        return geometry
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        presented = true
        if UIApplication.shared.applicationState == .active { activate() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        sceneObservation = view.window?.windowScene?.observe(\.effectiveGeometry) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.presented else { return }
                self.updateViewfinderGeometry()
            }
        }
        updateViewfinderGeometry()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        presented = false
        sceneObservation = nil
        deactivate()
    }

    @objc private func activate() {
        active = true
        guard presented, runID == nil, case .ready = shot, !finished else { return }
        let id = UUID()
        runID = id
        #if !targetEnvironment(simulator)
        if startDepthCamera(runID: id) { return }
        #endif
        startStillCamera(runID: id)
    }

    private func startStillCamera(runID id: UUID) {
        preview.isHidden = false
        let roomSuggestions = liveParts != nil
        queue.async { [camera] in
            let result = Result { try camera.start(roomSuggestions: roomSuggestions) }
            DispatchQueue.main.async {
                guard self.runID == id else { return }
                switch result {
                case .failure(let error):
                    self.finishOnce(.failure(error))
                    return
                case .success(let videoAvailable):
                    self.canShowSuggestions = videoAvailable
                    self.visibility.isHidden = !videoAvailable
                    self.suggestionsLabel.isAccessibilityElement = !videoAvailable
                    self.suggestionsLabel.text = videoAvailable ? "Vis billedforslag" : "Billedforslag er ikke tilgængelige"
                }
                self.updateViewfinderGeometry()
                self.sessionReady = true
                self.updateControls()
                self.updateFrameDelivery()
            }
        }
    }

    @objc private func deactivate() {
        active = false
        runID = nil
        sessionReady = false
        updateControls()
        updateFrameDelivery()
        #if !targetEnvironment(simulator)
        stopDepthCamera()
        #endif
        // Do not stop AVFoundation between a shutter press and its delegate callback.
        if case .capturing = shot, !finished { return }
        stopStillCamera()
    }

    private func stopStillCamera() {
        queue.async { [camera] in if camera.session.isRunning { camera.session.stopRunning() } }
    }

    @objc nonisolated private func closeInterruptedCamera() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.presented else { return }
            if case .ready = self.shot {
                self.finishOnce(nil)
                return
            }
            // Keep the selected original through delivery, durable save and any retry.
            self.closeAfterShot = true
            self.preview.isHidden = true
            self.deactivate()
        }
    }

    @objc private func toggleSuggestions() {
        liveParts?.setVisible(visibility.isOn)
        #if !targetEnvironment(simulator)
        if depthPreview != nil { return }
        #endif
        updateFrameDelivery()
    }

    private func updateFrameDelivery() {
        polling?.cancel()
        liveParts?.invalidate()
        let feed = sessionReady && canShowSuggestions && liveParts?.isVisible == true ? PhotoCameraFrames() : nil
        receiver = feed
        queue.async { [camera] in camera.deliverFrames(to: feed) }
        guard let feed, let liveParts else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if let frame = feed.current(), let stamp = self.stamp(frame) {
                    liveParts.refresh(stamp, pixels: frame.pixels, currentFrame: { [weak self] in
                        guard let self, self.receiver === feed, let current = feed.current() else { return nil }
                        return self.stamp(current)
                    })
                } else {
                    liveParts.invalidate()
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func stamp(_ frame: PhotoCameraFrames.Frame) -> LivePartFrame? {
        guard let geometry = CameraViewGeometry(view: view), geometry == viewfinderGeometry else { return nil }
        // AVFoundation accounts for preview cropping in the current orientation.
        var imageRect = CGRect.zero
        if let connection = preview.connection {
            guard connection.videoRotationAngle == geometry.rotation.angle else { return nil }
            imageRect = preview.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        if imageRect.isEmpty || imageRect.isInfinite {
            // The layer can receive its connection after the first buffer. Match its centered aspect fill.
            let sensorSize = CGSize(width: CVPixelBufferGetWidth(frame.pixels), height: CVPixelBufferGetHeight(frame.pixels))
            imageRect = geometry.aspectFilledImageRect(sensorSize: sensorSize)
        }
        guard imageRect.width > 0, imageRect.height > 0 else { return nil }
        return LivePartFrame(timestamp: frame.timestamp, luminance: frame.luminance, viewport: geometry.viewport,
                             imageRect: imageRect, rotation: geometry.rotation)
    }

    private func finishOnce(_ result: Result<AcquiredPhoto, Error>?) {
        guard !finished else { return }
        finished = true
        deactivate()
        finish(result)
    }

    @objc private func capture() {
        guard !finished else { return }
        if case .retry(let photo, _) = shot {
            save(photo)
            return
        }
        guard sessionReady, case .ready = shot else { return }
        #if !targetEnvironment(simulator)
        if let depthPreview, let roomID {
            captureDepthPhoto(from: depthPreview, roomID: roomID)
            return
        }
        #endif
        guard let geometry = updateViewfinderGeometry() else { return }
        let photoID = UUID()
        shot = .capturing(photoID)
        queue.async { [weak self, camera] in
            camera.capture(rotation: geometry.rotation) { [weak self] result in
                DispatchQueue.main.async {
                    self?.receive(photoID, result.map {
                        AcquiredPhoto(id: photoID, bytes: $0, metadata: PhotoCaptureMetadata(source: PhotoCaptureMetadata.cameraSource))
                    })
                }
            }
        }
    }

    private func receive(_ photoID: UUID, _ result: Result<AcquiredPhoto, Error>) {
        guard case .capturing(let current) = shot, current == photoID, !finished else { return }
        switch result {
        case .success(let photo):
            if runID == nil { stopStillCamera() }
            save(photo)
        case .failure: finishOnce(result)
        }
    }

    private func save(_ photo: AcquiredPhoto) {
        guard let saveRoomPhoto else {
            // Close-ups still need the registrant's approval before they are stored.
            finishOnce(.success(photo))
            return
        }
        shot = .saving
        Task {
            do {
                try await saveRoomPhoto(photo)
                savedPhotos += 1
                shot = .ready
                if closeAfterShot {
                    finishOnce(nil)
                    return
                }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                if active && runID == nil { activate() }
            } catch {
                shot = .retry(photo, error.localizedDescription)
            }
            UIAccessibility.post(notification: .announcement, argument: status.text)
        }
    }
}

#if !targetEnvironment(simulator)
extension CameraController: ARSessionDelegate {
    private func startDepthCamera(runID id: UUID) -> Bool {
        guard roomID != nil, camera is RearPhotoCamera, !useStillCamera, ARWorldTrackingConfiguration.isSupported,
              ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) else { return false }
        let cameraView = ARView(frame: view.bounds, cameraMode: .ar, automaticallyConfigureSession: false)
        cameraView.environment.background = .cameraFeed(exposureCompensation: 0)
        preview.isHidden = true
        view.insertSubview(cameraView, at: 0)
        depthPreview = cameraView
        depthEpoch = UUID()
        cameraView.session.delegate = self
        let configuration = ARWorldTrackingConfiguration()
        configuration.frameSemantics = .sceneDepth
        cameraView.session.run(configuration)
        depthPolling = Task { [weak self, weak cameraView] in
            var lastFrameAt = CACurrentMediaTime()
            while !Task.isCancelled {
                guard let self, let cameraView, self.runID == id, !self.closeAfterShot else { return }
                if let frame = self.freshFrame(in: cameraView) {
                    lastFrameAt = CACurrentMediaTime()
                    if !self.sessionReady {
                        self.sessionReady = true
                        self.updateControls()
                    }
                    self.updateDepthSuggestions(frame, in: cameraView)
                } else {
                    if self.sessionReady {
                        self.sessionReady = false
                        self.updateControls()
                    }
                    self.liveParts?.invalidate()
                    if CACurrentMediaTime() - lastFrameAt >= 2.5, case .ready = self.shot {
                        self.fallBackToStillCamera(runID: id)
                        return
                    }
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        return true
    }

    private func stopDepthCamera() {
        depthPolling?.cancel()
        depthPolling = nil
        depthPreview?.session.delegate = nil
        depthPreview?.session.pause()
        depthPreview?.removeFromSuperview()
        depthPreview = nil
    }

    private func fallBackToStillCamera(runID id: UUID) {
        guard runID == id, depthPreview != nil, case .ready = shot else { return }
        useStillCamera = true
        sessionReady = false
        shutter.isEnabled = false
        liveParts?.invalidate()
        stopDepthCamera()
        startStillCamera(runID: id)
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: any Error) {
        Task { @MainActor [weak self] in
            guard let self, self.depthPreview?.session === session, let runID = self.runID else { return }
            self.fallBackToStillCamera(runID: runID)
        }
    }

    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        Task { @MainActor [weak self] in
            guard let self, self.depthPreview?.session === session, let runID = self.runID else { return }
            if self.closeOnInterruption { self.closeInterruptedCamera() }
            else { self.fallBackToStillCamera(runID: runID) }
        }
    }

    private func freshFrame(in cameraView: ARView) -> ARFrame? {
        guard let frame = cameraView.session.currentFrame, CACurrentMediaTime() - frame.timestamp < 0.65 else { return nil }
        return frame
    }

    private func updateDepthSuggestions(_ frame: ARFrame, in cameraView: ARView) {
        guard let liveParts, liveParts.isVisible else { return }
        guard let stamp = ARPhotoFrame.preview(frame, in: cameraView) else {
            liveParts.invalidate()
            return
        }
        var calibration: (() -> SpatialProjector)?
        if case .normal = frame.camera.trackingState {
            let evidence = ARPhotoFrame.calibration(frame, stamp: stamp, epochID: depthEpoch)
            let scene = frame.sceneDepth
            calibration = { SpatialProjector(frame: evidence, depth: ARPhotoFrame.snapshotDepth(scene, nil).depth, surfaces: []) }
        }
        liveParts.refresh(stamp, pixels: frame.capturedImage, calibration: calibration) { [weak self, weak cameraView] in
            guard let self, let cameraView, self.depthPreview === cameraView, !self.closeAfterShot,
                  let current = self.freshFrame(in: cameraView) else { return nil }
            return ARPhotoFrame.preview(current, in: cameraView)
        }
    }

    private func captureDepthPhoto(from cameraView: ARView, roomID: UUID) {
        guard let frame = freshFrame(in: cameraView) else {
            if let runID { fallBackToStillCamera(runID: runID) }
            return
        }
        guard let stamp = ARPhotoFrame.preview(frame, in: cameraView) else { return }
        var evidence: FrameEvidence?
        if case .normal = frame.camera.trackingState, !stamp.visibleImageRect.isEmpty {
            evidence = ARPhotoFrame.calibration(frame, stamp: stamp, epochID: depthEpoch)
            evidence?.frameSemantics = cameraView.session.configuration?.frameSemantics.rawValue
        }
        let photoID = UUID()
        shot = .capturing(photoID)
        Task {
            do {
                let photo = try await ARPhotoFrame.encode(frame, rotation: stamp.rotation, roomID: roomID, photoID: photoID,
                                                         source: PhotoCaptureMetadata.cameraSource, evidence: evidence)
                receive(photoID, .success(photo))
            } catch {
                receive(photoID, .failure(error))
            }
        }
    }
}
#endif
