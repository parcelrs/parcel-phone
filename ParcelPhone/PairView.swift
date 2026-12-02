import SwiftUI
import AVFoundation

/// First run: scan the code Parcel shows (Settings › Phone), or paste its link.
struct PairView: View {
    @EnvironmentObject var link: Link
    @State private var pasted = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Scanner { code in accept(code) }
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .frame(height: 320)
                    .padding(.horizontal)
                Text("Open Parcel on your Mac, go to Settings › Phone and tap Pair a phone, then point the camera at the code.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 24)
                HStack {
                    TextField("…or paste the pairing link", text: $pasted).textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("Pair") { accept(pasted) }.disabled(pasted.isEmpty)
                }.padding(.horizontal)
                if let e = error { Text(e).font(.footnote).foregroundStyle(.red) }
                Spacer()
            }
            .padding(.top)
            .navigationTitle("Pair with Parcel")
        }
    }

    func accept(_ code: String) {
        guard let p = Pairing.parse(code) else { error = "That isn't a Parcel pairing link."; return }
        error = nil
        link.pair(p)
    }
}

/// The camera, reading QR codes.
struct Scanner: UIViewControllerRepresentable {
    let found: (String) -> Void
    func makeUIViewController(context: Context) -> ScannerController { let c = ScannerController(); c.found = found; return c }
    func updateUIViewController(_ c: ScannerController, context: Context) {}
}

final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var found: ((String) -> Void)?
    private let session = AVCaptureSession()
    private var last = ""

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.addInput(input)
        let out = AVCaptureMetadataOutput()
        session.addOutput(out)
        out.setMetadataObjectsDelegate(self, queue: .main)
        out.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        DispatchQueue.global(qos: .userInitiated).async { self.session.startRunning() }
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); view.layer.sublayers?.first?.frame = view.bounds }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); session.stopRunning() }
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let code = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue, code != last else { return }
        last = code
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        found?(code)
    }
}
