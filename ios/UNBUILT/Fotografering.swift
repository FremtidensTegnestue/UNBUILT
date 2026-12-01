import SwiftUI
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers

/// The caller receives the bytes produced by the camera or selected by the user.
struct PhotoAcquisition: View {
    private enum CameraOpening: Int, Identifiable {
        case manual, newRoom
        var id: Self { self }
    }

    var offersCamera = true
    var roomSuggestions = false
    var takeCameraRequest: () -> Bool = { false }
    let save: (Data, String?, String) async throws -> Void
    @State private var camera: CameraOpening?
    @State private var files = false
    @State private var picker: PhotosPickerItem?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                if offersCamera && RearPhotoCamera.device != nil {
                    ActionButton("Tag foto", .camera) { Task { await openCamera(.manual) } }
                }
                PhotosPicker(selection: $picker, matching: .images, preferredItemEncoding: .current) {
                    Label("Vælg foto", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity, minHeight: 46)
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.8), lineWidth: 0.8) }
                }
                Button { files = true } label: {
                    Image(systemName: "folder").frame(width: 46, height: 46)
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.8), lineWidth: 0.8) }
                }.accessibilityLabel("Vælg billedfil")
            }.disabled(working)
            if working { ProgressView("Behandler foto …").font(.footnote).tint(.white) }
            if let error { Text(error).font(.footnote).accessibilityLabel("Fotofejl. " + error) }
        }
        .task {
            if takeCameraRequest() { await openCamera(.newRoom) }
        }
        .onChange(of: picker) { _, item in
            guard let item else { return }
            Task {
                await acquire(source: "Fotos") {
                    guard let bytes = try await item.loadTransferable(type: Data.self) else {
                        throw MotorError("Det valgte foto kunne ikke læses.")
                    }
                    return (bytes, nil)
                }
                picker = nil
            }
        }
        .fileImporter(isPresented: $files, allowedContentTypes: [.image]) { result in
            Task {
                await acquire(source: "Filer") {
                    let url = try result.get()
                    return try await Task.detached {
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        return (try Data(contentsOf: url), url.pathExtension)
                    }.value
                }
            }
        }
        .fullScreenCover(item: $camera) { opening in
            CameraCapture(roomSuggestions: roomSuggestions, closeOnInterruption: opening == .newRoom) { result in
                camera = nil
                if let result {
                    Task { await acquire(source: "Kamera") { (try result.get(), nil) } }
                }
            }.ignoresSafeArea()
        }
    }

    @MainActor private func acquire(source: String, load: () async throws -> (Data, String?)) async {
        working = true
        error = nil
        defer { working = false }
        do {
            let (bytes, ext) = try await load()
            try await save(bytes, ext, source)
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
        camera = opening
    }
}

private struct CameraCapture: UIViewControllerRepresentable {
    let roomSuggestions: Bool
    let closeOnInterruption: Bool
    let finish: (Result<Data, Error>?) -> Void

    func makeUIViewController(context: Context) -> CameraController {
        CameraController(liveParts: roomSuggestions ? LivePartPreview() : nil,
                         closeOnInterruption: closeOnInterruption, finish: finish)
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
    func capture(_ completion: @escaping (Result<Data, Error>) -> Void)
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
    private var completion: ((Result<Data, Error>) -> Void)?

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
        if let connection = photo.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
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
        connection.videoRotationAngle = 0 // liveSegments rotates rear sensor pixels to portrait once.
        connection.isEnabled = false
    }

    func deliverFrames(to receiver: PhotoCameraFrames?) {
        guard let connection = video.connection(with: .video) else { return }
        video.setSampleBufferDelegate(receiver, queue: receiver == nil ? nil : framesQueue)
        connection.isEnabled = receiver != nil
    }

    func capture(_ completion: @escaping (Result<Data, Error>) -> Void) {
        self.completion = completion
        photo.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let error { completion?(.failure(error)) }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        completion?(Result {
            if let error { throw error }
            guard let data = photo.fileDataRepresentation() else { throw MotorError("Fotoet kunne ikke gemmes.") }
            return data
        })
    }
}

final class CameraController: UIViewController {
    private let camera: PhotoCameraDevice
    private let queue = DispatchQueue(label: "dk.unbuilt.camera", qos: .userInitiated)
    private let finish: (Result<Data, Error>?) -> Void
    private lazy var preview = AVCaptureVideoPreviewLayer(session: camera.session)
    private let shutter = UIButton(type: .system)
    private let visibility = UISwitch()
    private let suggestionsLabel = UILabel()
    private let liveParts: LivePartPreview?
    private let closeOnInterruption: Bool
    private var receiver: PhotoCameraFrames?
    private var polling: Task<Void, Never>?
    private var presented = false
    private var runID: UUID?
    private var sessionReady = false
    private var canShowSuggestions = false
    private var takingPhoto = false
    private var finished = false

    init(camera: PhotoCameraDevice = RearPhotoCamera(), liveParts: LivePartPreview?, closeOnInterruption: Bool = false,
         finish: @escaping (Result<Data, Error>?) -> Void) {
        self.camera = camera
        self.liveParts = liveParts
        self.closeOnInterruption = closeOnInterruption
        self.finish = finish
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        if let liveParts { view.addSubview(liveParts.overlay) }
        let cancel = UIButton(type: .system)
        cancel.setTitle("Annuller", for: .normal)
        cancel.addAction(UIAction { [weak self] _ in self?.finishOnce(nil) }, for: .touchUpInside)
        shutter.setTitle("Tag foto", for: .normal)
        shutter.isEnabled = false
        shutter.addTarget(self, action: #selector(capture), for: .touchUpInside)
        for button in [cancel, shutter] {
            button.configuration = .filled()
            button.configuration?.baseBackgroundColor = .darkGray
            button.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(button)
        }
        NSLayoutConstraint.activate([
            cancel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            cancel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            shutter.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            shutter.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
            shutter.heightAnchor.constraint(equalToConstant: 54), shutter.widthAnchor.constraint(equalToConstant: 140)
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
                findings.view.leadingAnchor.constraint(greaterThanOrEqualTo: cancel.trailingAnchor, constant: 8)
            ])
        }
        NotificationCenter.default.addObserver(self, selector: #selector(activate), name: UIApplication.didBecomeActiveNotification, object: nil)
        let inactive = closeOnInterruption ? #selector(closeInterruptedCamera) : #selector(deactivate)
        NotificationCenter.default.addObserver(self, selector: inactive, name: UIApplication.willResignActiveNotification, object: nil)
        if closeOnInterruption {
            NotificationCenter.default.addObserver(self, selector: #selector(closeInterruptedCamera),
                                                   name: AVCaptureSession.wasInterruptedNotification, object: camera.session)
        }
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
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        presented = true
        if UIApplication.shared.applicationState == .active { activate() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        presented = false
        deactivate()
    }

    @objc private func activate() {
        guard presented, runID == nil, !finished else { return }
        let id = UUID()
        runID = id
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
                if let connection = self.preview.connection, connection.isVideoRotationAngleSupported(90) {
                    connection.videoRotationAngle = 90
                }
                self.sessionReady = true
                self.shutter.isEnabled = !self.takingPhoto
                self.updateFrameDelivery()
            }
        }
    }

    @objc private func deactivate() {
        runID = nil
        sessionReady = false
        shutter.isEnabled = false
        updateFrameDelivery()
        queue.async { [camera] in if camera.session.isRunning { camera.session.stopRunning() } }
    }

    @objc nonisolated private func closeInterruptedCamera() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.presented else { return }
            if self.takingPhoto {
                // The shutter has already stopped frame delivery. Its delegate owns the final result.
                self.preview.isHidden = true
                return
            }
            self.finishOnce(nil)
        }
    }

    @objc private func toggleSuggestions() {
        liveParts?.setVisible(visibility.isOn)
        updateFrameDelivery()
    }

    private func updateFrameDelivery() {
        polling?.cancel()
        liveParts?.invalidate()
        let feed = sessionReady && canShowSuggestions && !takingPhoto && liveParts?.isVisible == true ? PhotoCameraFrames() : nil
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
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return nil }
        // Rear camera, portrait, resizeAspectFill. AVFoundation accounts for preview cropping.
        var imageRect = CGRect.zero
        if preview.connection != nil {
            imageRect = preview.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        if imageRect.isEmpty || imageRect.isInfinite {
            // The layer can receive its connection after the first buffer. Match its centered aspect fill.
            let w = CGFloat(CVPixelBufferGetHeight(frame.pixels)), h = CGFloat(CVPixelBufferGetWidth(frame.pixels))
            let scale = max(size.width / w, size.height / h)
            imageRect = CGRect(x: (size.width - w * scale) / 2, y: (size.height - h * scale) / 2,
                               width: w * scale, height: h * scale)
        }
        guard imageRect.width > 0, imageRect.height > 0 else { return nil }
        return LivePartFrame(timestamp: frame.timestamp, luminance: frame.luminance, viewport: size, portraitImageRect: imageRect)
    }

    private func finishOnce(_ result: Result<Data, Error>?) {
        guard !finished else { return }
        finished = true
        deactivate()
        finish(result)
    }

    @objc private func capture() {
        guard sessionReady, !takingPhoto, !finished else { return }
        takingPhoto = true
        shutter.isEnabled = false
        updateFrameDelivery()
        queue.async { [weak self, camera] in
            camera.capture { [weak self] result in DispatchQueue.main.async { self?.finishOnce(result) } }
        }
    }
}
