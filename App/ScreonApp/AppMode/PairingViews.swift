import AVFoundation
import ConnectionKit
import SwiftUI
import UIKit
import VisualCode

/// Where a pairing stands.
@available(iOS 26, *)
enum PairingStep: Equatable {
    case choose
    /// Talking to the Mac; the person at the Mac may have to approve.
    case working
    /// Compare these six digits with the ones on the Mac.
    case confirmCode(String)
    case failed(String)
}

@available(iOS 26, *)
@MainActor
@Observable
final class PairingFlowModel {
    private(set) var step: PairingStep = .choose
    let computer: SavedConnection
    private let finish: @MainActor (PairingOutcome) -> Void
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var codeAnswer: CheckedContinuation<Bool, Never>?

    init(computer: SavedConnection, finish: @escaping @MainActor (PairingOutcome) -> Void) {
        self.computer = computer
        self.finish = finish
    }

    func pair(qrText: String, addressOverride: (host: String, port: UInt16?)? = nil) {
        run { [computer] in
            try await LinkPairing.pair(qrText: qrText, computerID: computer.id, addressOverride: addressOverride)
        }
    }

    func pairWithCode(host: String, port: UInt16) {
        run { [computer, flow = self] in
            try await LinkPairing.pairWithCode(host: host, port: port, computerID: computer.id) { code in
                await flow.askToCompare(code)
            }
        }
    }

    /// The person says whether the Mac shows the same digits.
    func answerCode(matches: Bool) {
        codeAnswer?.resume(returning: matches)
        codeAnswer = nil
        if !matches { step = .working }
    }

    func cancel() {
        task?.cancel()
        codeAnswer?.resume(returning: false)
        codeAnswer = nil
    }

    func backToStart() { step = .choose }

    private func askToCompare(_ code: String) async -> Bool {
        step = .confirmCode(code)
        return await withCheckedContinuation { codeAnswer = $0 }
    }

    private func run(_ work: @escaping @MainActor () async throws -> PairingOutcome) {
        guard step != .working else { return }
        step = .working
        task = Task {
            do {
                let outcome = try await work()
                finish(outcome)
            } catch {
                if !Task.isCancelled { step = .failed(LinkPairing.message(for: error)) }
            }
        }
    }
}

/// Set up App Mode for a saved computer: scan the code the Mac shows, paste its link, or compare six digits.
@available(iOS 26, *)
struct AppModePairingView: View {
    let computer: SavedConnection
    let model: ConnectionsModel
    let onDone: () -> Void

    @State private var flow: PairingFlowModel
    @State private var method = Method.scan
    @State private var pastedLink = ""
    @State private var host = ""
    @State private var port = ""
    @State private var scannerUnavailable = false
    @State private var torchOn = false

    enum Method: Hashable {
        case scan, link, code

        var title: LocalizedStringKey {
            switch self {
            case .scan: "Scan code"
            case .link: "Paste link"
            case .code: "Pair with code"
            }
        }
    }

    init(computer: SavedConnection, model: ConnectionsModel, onDone: @escaping () -> Void) {
        self.computer = computer
        self.model = model
        self.onDone = onDone
        _flow = State(initialValue: PairingFlowModel(computer: computer) { outcome in
            var updated = computer
            updated.helper = outcome.helperEndpoint
            do { try model.save(updated, password: nil) } catch { model.lastError = error.localizedDescription }
            onDone()
        })
    }

    var body: some View {
        NavigationStack {
            Group {
                if flow.step == .choose, method == .scan, !scannerUnavailable {
                    scanScreen
                } else {
                    Form {
                        switch flow.step {
                        case .choose: chooser
                        case .working: working
                        case .confirmCode(let code): confirm(code)
                        case .failed(let message): failure(message)
                        }
                    }
                }
            }
            .navigationTitle("Set up App Mode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        flow.cancel()
                        onDone()
                    }
                }
            }
        }
        .interactiveDismissDisabled(flow.step == .working)
    }

    // MARK: Scanner screen

    /// The camera takes the whole screen like the pairing of an Apple Watch or a nearby device: a dark surround with one lit viewfinder,
    /// a short instruction above it and the other ways to pair below. The viewfinder answers when it reads the code.
    private var scanScreen: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 28) {
                Spacer(minLength: 0)
                Text("Hold the iPhone or iPad so the code on the Mac is inside the frame.")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Viewfinder(
                    torchOn: torchOn,
                    onCode: { text in
                        Haptics.success()
                        flow.pair(qrText: text)
                    },
                    onUnavailable: { scannerUnavailable = true })
                    .frame(maxWidth: 320, maxHeight: 320)
                    .aspectRatio(1, contentMode: .fit)
                    .padding(.horizontal, 24)
                Text("Open Screon Helper on “\(computer.name)” and choose Pair a Device.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Spacer(minLength: 0)
                methodBar
            }
            .padding(.bottom, 12)
        }
        .overlay(alignment: .topTrailing) {
            Button {
                torchOn.toggle()
            } label: {
                Image(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
            }
            .buttonStyle(ChromeRoundButtonStyle(isSelected: torchOn))
            .padding(12)
            .accessibilityLabel("Light")
            .accessibilityIdentifier("pairing-torch")
        }
        .preferredColorScheme(.dark)
    }

    /// Scan, paste or compare: the three ways, as a pill under the viewfinder.
    private var methodBar: some View {
        HStack(spacing: 8) {
            ForEach([Method.scan, .link, .code], id: \.self) { item in
                Button {
                    method = item
                } label: {
                    Text(item.title)
                        .font(.subheadline.weight(method == item ? .semibold : .regular))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(minHeight: Theme.Size.hit)
                        .background(method == item ? Theme.accent : Color.white.opacity(0.12), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(HapticPlainStyle())
            }
        }
        .accessibilityIdentifier("pairing-method")
    }

    // MARK: Steps

    @ViewBuilder private var chooser: some View {
        Section {
            Text("Open Screon Helper on “\(computer.name)” and choose Pair a Device. Then scan the code it shows, or use the other ways below.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        Section {
            Picker("Method", selection: $method) {
                Text("Scan code").tag(Method.scan)
                Text("Paste link").tag(Method.link)
                Text("Pair with code").tag(Method.code)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("pairing-method")
        }
        switch method {
        case .scan:
            Section {
                if scannerUnavailable {
                    Label("The camera is not available. Allow it in Settings, or paste the link instead.", systemImage: "camera.fill")
                        .foregroundStyle(.secondary)
                } else {
                    // The camera screen is shown instead of this form while the camera works (see `scanScreen`).
                    ProgressView()
                }
            }
        case .link:
            Section {
                TextField("screon-pair:…", text: $pastedLink, axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .lineLimit(3...6)
                    .accessibilityIdentifier("pairing-link")
                Button("Pair") { flow.pair(qrText: pastedLink) }
                    .disabled(pastedLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } footer: {
                Text("Copy the pairing link from Screon Helper and paste it here.")
            }
        case .code:
            Section {
                TextField("Mac address", text: $host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .accessibilityIdentifier("pairing-host")
                TextField("Port", text: $port)
                    .keyboardType(.numberPad)
                    .accessibilityIdentifier("pairing-port")
                Button("Show code") {
                    if let number = UInt16(port.trimmingCharacters(in: .whitespaces)), number > 0 {
                        flow.pairWithCode(host: host.trimmingCharacters(in: .whitespaces), port: number)
                    }
                }
                .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty || UInt16(port.trimmingCharacters(in: .whitespaces)) == nil)
            } footer: {
                Text("Screon Helper shows the address and port. Both devices then show six digits to compare.")
            }
        }
    }

    private var working: some View {
        Section {
            HStack(spacing: 12) {
                ProgressView()
                Text("Waiting for approval on the Mac…")
            }
            .accessibilityIdentifier("pairing-working")
        } footer: {
            Text("Approve this device on the Mac with Touch ID or the account password.")
        }
    }

    private func confirm(_ code: String) -> some View {
        Section {
            Text(code)
                .font(.system(size: 44, weight: .semibold, design: .monospaced))
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("pairing-code")
            Button("The codes match") { flow.answerCode(matches: true) }
                .buttonStyle(.borderedProminent)
                .tapHaptic()
                .accessibilityIdentifier("pairing-match")
            Button("They are different", role: .destructive) { flow.answerCode(matches: false) }
        } header: {
            Text("Compare with the Mac")
        } footer: {
            Text("Pair only if the Mac shows exactly the same six digits.")
        }
    }

    private func failure(_ message: String) -> some View {
        Section {
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                .accessibilityIdentifier("pairing-error")
            Button("Try again") { flow.backToStart() }
        }
    }
}

// MARK: - Viewfinder

/// The camera inside a rounded frame with animated corners and a sweeping line, that confirms with a check mark when a code is read.
@available(iOS 26, *)
private struct Viewfinder: View {
    let torchOn: Bool
    let onCode: (String) -> Void
    let onUnavailable: () -> Void
    @State private var found = false
    @State private var reading = false
    @State private var breathing = false
    @State private var sweeping = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let radius = side * 0.12
            ZStack {
                QRScannerView(torchOn: torchOn, onProgress: { value in if value > 0, !reading { withAnimation(.easeOut(duration: 0.25)) { reading = true } } }, onCode: { text in
                    guard !found else { return }
                    withAnimation(.spring(duration: 0.4, bounce: 0.3)) { found = true }
                    onCode(text)
                }, onUnavailable: onUnavailable)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .scaleEffect(found ? 0.96 : 1)
                .blur(radius: found ? 6 : 0)
                .accessibilityLabel("Camera for the pairing code")

                if !found && !reduceMotion {
                    Rectangle()
                        .fill(LinearGradient(colors: [.clear, Theme.accent.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom))
                        .frame(height: 36)
                        .offset(y: sweeping ? side * 0.4 : -side * 0.4)
                        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                        .allowsHitTesting(false)
                }
                ViewfinderCorners(radius: radius)
                    .stroke(found ? Theme.online : (reading ? Theme.accent : .white), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .scaleEffect(found ? 1.02 : (breathing ? 1.0 : 0.97))
                    .allowsHitTesting(false)
                if found {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 72))
                        .foregroundStyle(Theme.online, .white)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { breathing = true }
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) { sweeping = true }
        }
    }
}

/// Four corner brackets that follow a continuous rounded square.
private struct ViewfinderCorners: Shape {
    let radius: Double

    func path(in rect: CGRect) -> Path {
        let arm = rect.width * 0.18
        let r = radius
        var path = Path()
        // top left
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + r + arm))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX + r + arm, y: rect.minY))
        // top right
        path.move(to: CGPoint(x: rect.maxX - r - arm, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + r + arm))
        // bottom right
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - r - arm))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX - r - arm, y: rect.maxY))
        // bottom left
        path.move(to: CGPoint(x: rect.minX + r + arm, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r - arm))
        return path
    }
}

// MARK: - QR scanner

private struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
}

/// Reads the animated pairing code the Mac shows: takes the luma plane of the camera's pictures a few times a second, decodes a frame
/// from each and puts the frames together. Runs on its own queue, never on the main thread.
final class VisualCodeCameraReader: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "app.screon.pairing.visual-code", qos: .userInitiated)
    var onMessage: (@Sendable (String) -> Void)?
    /// 0...1: how much of the message has been read. Any readable frame counts for a little, so the viewfinder can answer early.
    var onProgress: (@Sendable (Double) -> Void)?
    private var assembler = VisualCodeAssembler(confirmations: 2)
    private var lastDecode: CFAbsoluteTime = 0
    private var finished = false

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CFAbsoluteTimeGetCurrent()
        guard !finished, now - lastDecode >= 0.07, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let image = Self.luma(from: buffer) else { return }
        lastDecode = now
        guard let frame = VisualCodeDecoder.decode(image) else { return }
        if let data = assembler.add(frame) {
            // Only a Screon pairing link is passed on: anything else the camera could read is not ours.
            guard let text = String(data: data, encoding: .utf8), text.hasPrefix("screon-pair:") else { return }
            finished = true
            onProgress?(1)
            onMessage?(text)
        } else if let progress = assembler.progress {
            onProgress?(max(0.15, Double(progress.received) / Double(progress.total)))
        }
    }

    /// The brightness plane, halved in each direction when the picture is large (a code is still readable at about 960 × 540).
    static func luma(from buffer: CVPixelBuffer) -> LumaImage? {
        guard CVPixelBufferGetPlaneCount(buffer) >= 1 else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0), height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let factor = max(width, height) > 1600 ? 2 : 1
        let outWidth = width / factor, outHeight = height / factor
        guard outWidth > 0, outHeight > 0 else { return nil }
        let source = base.assumingMemoryBound(to: UInt8.self)
        var pixels = [UInt8](repeating: 0, count: outWidth * outHeight)
        for y in 0..<outHeight {
            for x in 0..<outWidth {
                if factor == 1 {
                    pixels[y * outWidth + x] = source[y * stride + x]
                } else {
                    let a = Int(source[2 * y * stride + 2 * x]), b = Int(source[2 * y * stride + 2 * x + 1])
                    let c = Int(source[(2 * y + 1) * stride + 2 * x]), d = Int(source[(2 * y + 1) * stride + 2 * x + 1])
                    pixels[y * outWidth + x] = UInt8((a + b + c + d) / 4)
                }
            }
        }
        return LumaImage(width: outWidth, height: outHeight, pixels: pixels)
    }
}

/// Camera preview that reports the first QR code carrying a Screon pairing link.
@available(iOS 26, *)
struct QRScannerView: UIViewControllerRepresentable {
    var torchOn = false
    var onProgress: (Double) -> Void = { _ in }
    let onCode: (String) -> Void
    let onUnavailable: () -> Void

    func makeUIViewController(context: Context) -> QRScannerController {
        let controller = QRScannerController()
        controller.onCode = onCode
        controller.onProgress = onProgress
        controller.onUnavailable = onUnavailable
        return controller
    }

    func updateUIViewController(_ controller: QRScannerController, context: Context) { controller.setTorch(torchOn) }
}

@available(iOS 26, *)
final class QRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    var onProgress: ((Double) -> Void)?
    var onUnavailable: (() -> Void)?
    private let session = AVCaptureSession()
    private let reader = VisualCodeCameraReader()
    private var preview: AVCaptureVideoPreviewLayer?
    private var delivered = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { [weak self] in
                    if granted { self?.configure() } else { self?.onUnavailable?() }
                }
            }
        default: onUnavailable?()
        }
    }

    private func configure() {
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return onUnavailable?() ?? () }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return onUnavailable?() ?? () }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        // The animated code is read from the same pictures, next to the system's own QR reader.
        let video = AVCaptureVideoDataOutput()
        video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        video.alwaysDiscardsLateVideoFrames = true
        reader.onMessage = { [weak self] text in Task { @MainActor in self?.deliver(text) } }
        reader.onProgress = { [weak self] value in Task { @MainActor in self?.onProgress?(value) } }
        video.setSampleBufferDelegate(reader, queue: reader.queue)
        if session.canAddOutput(video) { session.addOutput(video) }
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        preview = layer
        let box = Unchecked(value: session)
        DispatchQueue.global(qos: .userInitiated).async { box.value.startRunning() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    /// The camera's light, when it has one.
    func setTorch(_ on: Bool) {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch, device.isTorchActive != on else { return }
        do {
            try device.lockForConfiguration()
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
        } catch {}
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setTorch(false)
        let box = Unchecked(value: session)
        DispatchQueue.global(qos: .userInitiated).async { if box.value.isRunning { box.value.stopRunning() } }
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection
    ) {
        let text = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
            .first { $0.hasPrefix("screon-pair:") }
        guard let text else { return }
        MainActor.assumeIsolated { deliver(text) }
    }

    /// The first pairing link read, from either reader, goes on; the rest are ignored.
    private func deliver(_ text: String) {
        guard !delivered else { return }
        delivered = true
        onCode?(text)
    }
}

/// Presents the App Mode pairing sheet for a computer (iOS 26 and later; on older systems the sheet never appears).
struct AppModePairingSheet: ViewModifier {
    @Binding var computer: SavedConnection?
    let model: ConnectionsModel

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.sheet(item: $computer) { computer in
                AppModePairingView(computer: computer, model: model) { self.computer = nil }
                    .presentationSizing(.form)
            }
        } else {
            content
        }
    }
}
