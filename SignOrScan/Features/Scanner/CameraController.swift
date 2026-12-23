@preconcurrency import AVFoundation
import Foundation
import Vision

/// Owns the capture session. Session changes happen on `queue`; frame analysis on `videoQueue`.
final class CameraController: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "signorscan.camera")
    private let videoQueue = DispatchQueue(label: "signorscan.camera.video")
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var configured = false
    private var photoContinuation: CheckedContinuation<Data, Error>?
    private var frameHandler: (@Sendable (Quad?) -> Void)?
    private(set) var device: AVCaptureDevice?

    /// Page corners are reported in capture-device coordinates, which the preview layer converts.
    func start(onPage handler: @escaping @Sendable (Quad?) -> Void) async throws {
        videoQueue.sync { frameHandler = handler }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.configureIfNeeded()
                    if !self.session.isRunning { self.session.startRunning() }
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        videoQueue.async { self.frameHandler = nil }
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func configureIfNeeded() throws {
        guard !configured else { return }
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw CameraError.unavailable
        }
        let input = try AVCaptureDeviceInput(device: camera)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(photoOutput),
              session.canAddOutput(videoOutput) else { throw CameraError.unavailable }
        session.addInput(input)
        session.addOutput(photoOutput)
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
        session.addOutput(videoOutput)
        device = camera
        rotation = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: nil)
        configured = true
    }

    var hasFlash: Bool { device?.hasFlash ?? false }

    func capturePhoto(flash: AVCaptureDevice.FlashMode) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.session.isRunning, self.photoContinuation == nil,
                      let connection = self.photoOutput.connection(with: .video) else {
                    continuation.resume(throwing: CameraError.busy)
                    return
                }
                if let angle = self.rotation?.videoRotationAngleForHorizonLevelCapture,
                   connection.isVideoRotationAngleSupported(angle) {
                    connection.videoRotationAngle = angle
                }
                let settings = AVCapturePhotoSettings()
                if self.photoOutput.supportedFlashModes.contains(flash) { settings.flashMode = flash }
                self.photoContinuation = continuation
                self.photoOutput.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    private func finishCapture(_ result: Result<Data, Error>) {
        queue.async {
            self.photoContinuation?.resume(with: result)
            self.photoContinuation = nil
        }
    }
}

extension CameraController: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            finishCapture(.failure(error))
        } else if let data = photo.fileDataRepresentation() {
            finishCapture(.success(data))
        } else {
            finishCapture(.failure(ScanError.unreadablePage))
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        if let error { finishCapture(.failure(error)) }
    }
}

extension CameraController: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let frameHandler, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = VNDetectDocumentSegmentationRequest()
        // A failed frame only means no outline for that frame; the next one retries.
        guard (try? VNImageRequestHandler(cvPixelBuffer: buffer).perform([request])) != nil else {
            frameHandler(nil)
            return
        }
        frameHandler(ScanImageProcessor.quad(from: request.results?.first))
    }
}

enum CameraError: LocalizedError {
    case unavailable, busy

    var errorDescription: String? {
        switch self {
        case .unavailable: "The camera isn't available on this device."
        case .busy: "The camera is still taking the last photo."
        }
    }
}
