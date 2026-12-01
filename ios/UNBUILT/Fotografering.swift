import SwiftUI
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers

/// The caller receives the bytes produced by the camera or selected by the user.
struct PhotoAcquisition: View {
    var offersCamera = true
    let save: (Data, String?, String) async throws -> Void
    @State private var camera = false
    @State private var files = false
    @State private var picker: PhotosPickerItem?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                if offersCamera && UIImagePickerController.isSourceTypeAvailable(.camera) {
                    ActionButton("Tag foto", .camera) { Task { await openCamera() } }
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
        .fullScreenCover(isPresented: $camera) {
            CameraCapture { result in
                camera = false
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

    @MainActor private func openCamera() async {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            error = "Giv adgang til kameraet i Indstillinger, eller vælg et eksisterende foto."
            return
        }
        camera = true
    }
}

private struct CameraCapture: UIViewControllerRepresentable {
    let finish: (Result<Data, Error>?) -> Void
    func makeUIViewController(context: Context) -> CameraController { CameraController(finish: finish) }
    func updateUIViewController(_ controller: CameraController, context: Context) {}
}

private final class CameraController: UIViewController, AVCapturePhotoCaptureDelegate {
    private let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "dk.unbuilt.camera")
    private let finish: (Result<Data, Error>?) -> Void
    private lazy var preview = AVCaptureVideoPreviewLayer(session: session)
    private let shutter = UIButton(type: .system)
    private var finished = false
    init(finish: @escaping (Result<Data, Error>?) -> Void) {
        self.finish = finish
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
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
        queue.async { [weak self] in self?.startSession() }
    }

    private func startSession() {
        do {
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
                throw MotorError("Kameraet er ikke tilgængeligt.")
            }
            let input = try AVCaptureDeviceInput(device: camera)
            session.beginConfiguration()
            session.sessionPreset = .photo
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                throw MotorError("Kameraet kunne ikke startes.")
            }
            session.addInput(input)
            guard session.canAddOutput(output) else {
                session.commitConfiguration()
                throw MotorError("Kameraet kan ikke levere et foto.")
            }
            session.addOutput(output)
            session.commitConfiguration()
            if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            session.startRunning()
            DispatchQueue.main.async { self.shutter.isEnabled = true }
        } catch { DispatchQueue.main.async { self.finishOnce(.failure(error)) } }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        queue.async { [session] in if session.isRunning { session.stopRunning() } }
    }

    private func finishOnce(_ result: Result<Data, Error>?) {
        guard !finished else { return }
        finished = true
        finish(result)
    }

    @objc private func capture() {
        shutter.isEnabled = false
        output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let error { DispatchQueue.main.async { self.finishOnce(.failure(error)) } }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let result = Result<Data, Error> {
            if let error { throw error }
            guard let data = photo.fileDataRepresentation() else { throw MotorError("Fotoet kunne ikke gemmes.") }
            return data
        }
        DispatchQueue.main.async { self.finishOnce(result) }
    }
}
