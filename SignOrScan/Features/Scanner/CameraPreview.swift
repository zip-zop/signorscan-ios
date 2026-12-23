@preconcurrency import AVFoundation
import SwiftUI
import UIKit

/// The live preview with the detected page outlined.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let device: AVCaptureDevice?
    let outline: Quad?

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.follow(device)
        view.outline = outline
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        private let shape = CAShapeLayer()
        private var rotation: AVCaptureDevice.RotationCoordinator?
        private var rotatedDevice: AVCaptureDevice?

        var outline: Quad? { didSet { drawOutline() } }

        override init(frame: CGRect) {
            super.init(frame: frame)
            shape.fillColor = UIColor.systemBlue.withAlphaComponent(0.25).cgColor
            shape.strokeColor = UIColor.systemBlue.cgColor
            shape.lineWidth = 3
            shape.lineJoin = .round
            layer.addSublayer(shape)
            backgroundColor = .black
        }

        required init?(coder: NSCoder) {
            nil
        }

        func follow(_ device: AVCaptureDevice?) {
            guard let device, device !== rotatedDevice else { return }
            rotatedDevice = device
            rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            shape.frame = bounds
            if let angle = rotation?.videoRotationAngleForHorizonLevelPreview,
               let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            drawOutline()
        }

        private func drawOutline() {
            guard let outline else {
                shape.path = nil
                return
            }
            let path = UIBezierPath()
            for (index, point) in outline.corners.enumerated() {
                let converted = previewLayer.layerPointConverted(fromCaptureDevicePoint: point)
                if index == 0 { path.move(to: converted) } else { path.addLine(to: converted) }
            }
            path.close()
            shape.path = path.cgPath
        }
    }
}
