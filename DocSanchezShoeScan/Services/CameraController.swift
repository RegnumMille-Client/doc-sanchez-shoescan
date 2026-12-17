import AVFoundation
import UIKit
import Observation

/// AVFoundation capture session wrapper: live preview, photo capture, tap-to-focus/expose, torch.
@Observable
final class CameraController: NSObject, @unchecked Sendable {
    enum Status: Equatable {
        case idle
        case configuring
        case running
        case unavailable(String)
        case denied
    }

    private(set) var status: Status = .idle
    private(set) var isTorchOn = false
    private(set) var hasTorch = false
    private(set) var isCapturing = false

    @ObservationIgnored let session = AVCaptureSession()
    @ObservationIgnored private let photoOutput = AVCapturePhotoOutput()
    @ObservationIgnored private let sessionQueue = DispatchQueue(label: "com.matthewsykes.docsanchez.shoescan.camera")
    @ObservationIgnored private var device: AVCaptureDevice?
    @ObservationIgnored private var configured = false
    @ObservationIgnored private var captureContinuation: CheckedContinuation<UIImage, Error>?

    static var isCameraHardwareAvailable: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
        #endif
    }

    func start() async {
        #if targetEnvironment(simulator)
        status = .unavailable("Camera isn't available in the Simulator. Use a sample photo or the photo library.")
        return
        #else
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            if !granted { status = .denied; return }
        default:
            status = .denied; return
        }
        guard Self.isCameraHardwareAvailable else {
            status = .unavailable("No back camera found. Use a sample photo or the photo library.")
            return
        }
        status = .configuring
        let ok = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            sessionQueue.async { [self] in
                if !configured { configured = configure() }
                if configured, !session.isRunning { session.startRunning() }
                cont.resume(returning: configured && session.isRunning)
            }
        }
        status = ok ? .running : .unavailable("Couldn't start the camera.")
        #endif
    }

    func stop() {
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
        if isTorchOn { setTorch(false) }
    }

    private func configure() -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: cam),
              session.canAddInput(input) else { return false }
        session.addInput(input)
        guard session.canAddOutput(photoOutput) else { return false }
        session.addOutput(photoOutput)
        photoOutput.maxPhotoQualityPrioritization = .quality
        device = cam
        let torch = cam.hasTorch
        Task { @MainActor in self.hasTorch = torch }
        if (try? cam.lockForConfiguration()) != nil {
            if cam.isFocusModeSupported(.continuousAutoFocus) { cam.focusMode = .continuousAutoFocus }
            if cam.isExposureModeSupported(.continuousAutoExposure) { cam.exposureMode = .continuousAutoExposure }
            cam.unlockForConfiguration()
        }
        return true
    }

    /// `point` is in device coordinates (0...1), as converted by the preview layer.
    func focusAndExpose(at point: CGPoint) {
        sessionQueue.async { [device] in
            guard let device, (try? device.lockForConfiguration()) != nil else { return }
            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = point
                if device.isFocusModeSupported(.autoFocus) { device.focusMode = .autoFocus }
            }
            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = point
                if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            }
            device.unlockForConfiguration()
        }
    }

    func setTorch(_ on: Bool) {
        isTorchOn = on
        sessionQueue.async { [device] in
            guard let device, device.hasTorch, (try? device.lockForConfiguration()) != nil else { return }
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
        }
    }

    enum CaptureError: LocalizedError {
        case notRunning
        case noImage
        var errorDescription: String? {
            switch self {
            case .notRunning: return "The camera isn't running."
            case .noImage: return "Couldn't read the captured photo."
            }
        }
    }

    func capturePhoto() async throws -> UIImage {
        guard status == .running else { throw CaptureError.notRunning }
        isCapturing = true
        defer { isCapturing = false }
        return try await withCheckedThrowingContinuation { cont in
            sessionQueue.async { [self] in
                captureContinuation = cont
                let settings = AVCapturePhotoSettings()
                settings.photoQualityPrioritization = .quality
                if let connection = photoOutput.connection(with: .video) {
                    if connection.isVideoRotationAngleSupported(90) {
                        connection.videoRotationAngle = 90 // portrait
                    }
                }
                photoOutput.capturePhoto(with: settings, delegate: self)
            }
        }
    }
}

extension CameraController: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput,
                                 didFinishProcessingPhoto photo: AVCapturePhoto,
                                 error: Error?) {
        let image = photo.fileDataRepresentation().flatMap { UIImage(data: $0) }
        Task { @MainActor in
            guard let cont = self.captureContinuation else { return }
            self.captureContinuation = nil
            if let error { cont.resume(throwing: error) }
            else if let image { cont.resume(returning: image) }
            else { cont.resume(throwing: CaptureError.noImage) }
        }
    }
}
