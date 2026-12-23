@preconcurrency import AVFoundation
import SwiftUI
import VisionKit

/// Camera, review and crop. Calls `onFinish` with the reviewed pages; the caller owns cleanup after that.
struct ScannerFlowView: View {
    let onFinish: (ScanSession) -> Void
    /// Passes along a cleanup failure, since the scanner is gone by the time it could be read.
    let onCancel: (Error?) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var scan: ScanSession?
    @State private var camera = CameraController()
    @State private var tracker = AutoCaptureTracker()
    @State private var status = AutoCaptureTracker.Status.searching
    @State private var outline: Quad?
    @State private var cameraReady = false
    @State private var cameraProblem: String?
    @State private var automatic = true
    @State private var flash = AVCaptureDevice.FlashMode.off
    @State private var capturing = false
    @State private var shutterBlink = false
    @State private var reviewing = false
    @State private var confirmingDiscard = false
    @State private var usingAppleScanner = false
    @State private var appleResult: Result<VNDocumentCameraScan, Error>?
    @State private var error: String?

    var body: some View {
        Group {
            if reviewing, let scan {
                ScanReviewView(scan: scan, onAddPages: {
                    if scan.pages.isEmpty { tracker = AutoCaptureTracker() }
                    reviewing = false
                }, onSave: { onFinish(scan) }, onDiscard: close)
            } else {
                cameraScreen
            }
        }
        .task { prepare() }
        .alert("Scanner", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private var pageCount: Int { scan?.pages.count ?? 0 }

    private var cameraScreen: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if cameraReady {
                CameraPreview(session: camera.session, device: camera.device, outline: outline)
                    .ignoresSafeArea()
                    .accessibilityLabel("Camera preview")
            }
            if shutterBlink { Color.white.ignoresSafeArea() }
            VStack(spacing: 12) {
                topBar
                Text(cameraProblem ?? banner)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.65), in: Capsule())
                    .padding(.horizontal)
                if cameraProblem != nil && AVCaptureDevice.authorizationStatus(for: .video) == .denied,
                   let settings = URL(string: UIApplication.openSettingsURLString) {
                    Link("Open Settings", destination: settings)
                        .buttonStyle(.borderedProminent)
                }
                Spacer()
                #if targetEnvironment(simulator)
                Button("Add sample page") { addSamplePage() }
                    .buttonStyle(.borderedProminent)
                #endif
                bottomBar
            }
            .foregroundStyle(.white)
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .onAppear { startCamera() }
        .onDisappear {
            camera.stop()
            cameraReady = false
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { startCamera() } else if phase == .background { camera.stop() }
        }
        .confirmationDialog("Discard \(pageCount) scanned page\(pageCount == 1 ? "" : "s")?",
                            isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive, action: close)
            Button("Keep scanning", role: .cancel) {}
        }
        .fullScreenCover(isPresented: $usingAppleScanner, onDismiss: {
            startCamera()
            importAppleScan()
        }) {
            ScannerView { result in
                appleResult = result
                usingAppleScanner = false
            } cancel: { usingAppleScanner = false }
            .ignoresSafeArea()
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                if pageCount == 0 { close() } else { confirmingDiscard = true }
            } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close scanner")
            Spacer()
            Button {
                automatic.toggle()
                tracker = AutoCaptureTracker()
                status = .searching
            } label: {
                Label(automatic ? "Auto" : "Manual", systemImage: automatic ? "a.circle.fill" : "hand.tap")
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(.black.opacity(0.5), in: Capsule())
            }
            .accessibilityLabel(automatic ? "Automatic capture on" : "Automatic capture off")
            Spacer()
            Menu {
                if camera.hasFlash {
                    Picker("Flash", selection: $flash) {
                        Text("Flash off").tag(AVCaptureDevice.FlashMode.off)
                        Text("Flash auto").tag(AVCaptureDevice.FlashMode.auto)
                        Text("Flash on").tag(AVCaptureDevice.FlashMode.on)
                    }
                }
                if ScannerView.isSupported {
                    Button("Use Apple's scanner", systemImage: "doc.viewfinder") {
                        camera.stop()
                        cameraReady = false
                        usingAppleScanner = true
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Scanner options")
        }
        .font(.body.weight(.semibold))
        .padding(.horizontal, 8)
    }

    private var bottomBar: some View {
        HStack {
            Button {
                reviewing = true
            } label: {
                if let last = scan?.pages.last {
                    Image(uiImage: last.preview)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 52, height: 68)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(alignment: .topTrailing) {
                            Text("\(pageCount)")
                                .font(.caption.bold())
                                .padding(6)
                                .background(.blue, in: Circle())
                                .offset(x: 8, y: -8)
                        }
                } else {
                    Color.clear.frame(width: 52, height: 68)
                }
            }
            .disabled(pageCount == 0 || capturing)
            .accessibilityLabel("Review \(pageCount) pages")
            .frame(maxWidth: .infinity)

            Button {
                takePhoto(manual: true)
            } label: {
                ZStack {
                    Circle().stroke(.white, lineWidth: 4).frame(width: 76, height: 76)
                    if case .holdStill(let remaining) = status, automatic, !capturing {
                        Circle()
                            .trim(from: 0, to: CGFloat(AutoCaptureTracker.countdown - remaining + 1)
                                  / CGFloat(AutoCaptureTracker.countdown))
                            .stroke(.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: 76, height: 76)
                        Text("\(remaining)").font(.system(size: 32, weight: .bold, design: .rounded))
                    } else if capturing {
                        ProgressView().tint(.white)
                    } else {
                        Circle().fill(.white).frame(width: 62, height: 62)
                    }
                }
            }
            .disabled(!cameraReady || capturing)
            .accessibilityLabel("Take photo")
            .frame(maxWidth: .infinity)

            Button("Done") { reviewing = true }
                .font(.body.weight(.semibold))
                .disabled(pageCount == 0 || capturing)
                .opacity(pageCount == 0 ? 0 : 1)
                .frame(maxWidth: .infinity)
        }
        .padding(.bottom, 12)
    }

    private var banner: String {
        if capturing || scan?.isProcessing == true { return "Saving page…" }
        if !cameraReady { return "Starting camera…" }
        guard automatic else { return "Tap the shutter to capture" }
        switch status {
        case .searching: return pageCount == 0 ? "Fit the whole page in view" : "Show the next page"
        case .holdStill: return "Hold still…"
        case .capture: return "Saving page…"
        case .waitingForNextPage: return "Got it. Turn to the next page, or tap Done."
        }
    }

    private func prepare() {
        guard scan == nil else { return }
        do { scan = try ScanSession() } catch { self.error = error.localizedDescription }
    }

    private func startCamera() {
        #if targetEnvironment(simulator)
        cameraProblem = "The simulator has no camera. Add a sample page to try review and crop."
        #else
        guard !usingAppleScanner else { return }
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                cameraProblem = AVCaptureDevice.authorizationStatus(for: .video) == .denied
                    ? "Camera access is off. Enable it for SignOrScan in Settings."
                    : "Camera access is restricted on this device."
                return
            }
            do {
                try await camera.start { quad in
                    Task { @MainActor in handle(quad) }
                }
                guard !reviewing, !usingAppleScanner else {
                    camera.stop()
                    return
                }
                cameraProblem = nil
                cameraReady = true
                tracker.resume()
            } catch {
                cameraProblem = error.localizedDescription
            }
        }
        #endif
    }

    private func handle(_ quad: Quad?) {
        guard cameraReady, !reviewing else { return }
        outline = quad
        guard automatic, !capturing, !usingAppleScanner, !confirmingDiscard else { return }
        status = tracker.update(quad, at: ProcessInfo.processInfo.systemUptime)
        if status == .capture { takePhoto(manual: false) }
    }

    private func takePhoto(manual: Bool) {
        guard let scan, !capturing, !scan.isProcessing else { return }
        capturing = true
        if manual { tracker.didCapture(outline) }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Task {
            defer { capturing = false }
            do {
                let data = try await camera.capturePhoto(flash: flash)
                shutterBlink = true
                withAnimation(.easeOut(duration: 0.25)) { shutterBlink = false }
                try await scan.add(photo: data)
                status = .waitingForNextPage
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func importAppleScan() {
        guard let result = appleResult, let scan else { return }
        appleResult = nil
        Task {
            do {
                let pages = try result.get()
                capturing = true
                defer { capturing = false }
                for index in 0..<pages.pageCount {
                    let image = pages.imageOfPage(at: index)
                    let page = try ScanPage(image: image)
                    try await scan.add(cropped: page.image, orientation: page.orientation)
                }
                reviewing = true
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func close() {
        camera.stop()
        var failure: Error?
        do { try scan?.discard() } catch { failure = error }
        onCancel(failure)
    }

    #if targetEnvironment(simulator)
    /// A tilted paper on a dark desk, so review and crop can be exercised without a camera.
    private func addSamplePage() {
        guard let scan else { return }
        let size = CGSize(width: 1200, height: 1600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let photo = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.9) { context in
            UIColor(white: 0.18, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.cgContext.translateBy(x: 600, y: 800)
            context.cgContext.rotate(by: 0.06)
            UIColor(white: 0.93, alpha: 1).setFill()
            context.fill(CGRect(x: -440, y: -580, width: 880, height: 1160))
            ("Sample page \(pageCount + 1)" as NSString).draw(
                at: CGPoint(x: -360, y: -490), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 54)])
            UIColor.black.setFill()
            context.fill(CGRect(x: -360, y: 250, width: 480, height: 3))
            ("Signature" as NSString).draw(at: CGPoint(x: -360, y: 265),
                                           withAttributes: [.font: UIFont.systemFont(ofSize: 30)])
        }
        Task {
            do { try await scan.add(photo: photo) } catch { self.error = error.localizedDescription }
        }
    }
    #endif
}
