import CoreMotion
import Observation
import Foundation

/// Live tilt readout from CoreMotion. Computes how far the phone is from the target pose
/// for the current angle: flat/overhead (screen facing down toward the shoe) for Top & Bottom,
/// or upright/eye-level (portrait, camera facing the heel) for Back.
@MainActor
@Observable
final class MotionLevelMonitor {
    /// Degrees away from the target pose.
    private(set) var tiltDegrees: Double = 0
    /// Bubble offsets, -1...1.
    private(set) var bubbleX: Double = 0
    private(set) var bubbleY: Double = 0
    private(set) var isLevel = false
    private(set) var isAvailable = CMMotionManager().isDeviceMotionAvailable
    private(set) var rollDegrees: Double = 0

    var targetPose: TargetPose = .flatOverhead

    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var demoTimer: Timer?

    static let levelToleranceDegrees = 6.0

    func start() {
        #if targetEnvironment(simulator)
        // No motion hardware in the simulator: show a gently settling, level demo reading.
        isAvailable = true
        var t = 0.0
        demoTimer?.invalidate()
        demoTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                t += 0.05
                let decay = max(0, 1 - t / 1.6)
                let pitch = 7.0 * decay * cos(t * 3.1)
                let roll = 5.0 * decay * sin(t * 2.3)
                self.apply(tilt: (pitch * pitch + roll * roll).squareRoot(), x: roll / 15, y: pitch / 15, roll: roll)
            }
        }
        #else
        guard manager.isDeviceMotionAvailable else { isAvailable = false; return }
        isAvailable = true
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let g = motion?.gravity else { return }
            MainActor.assumeIsolated {
                self.process(gx: g.x, gy: g.y, gz: g.z)
            }
        }
        #endif
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        demoTimer?.invalidate()
        demoTimer = nil
    }

    /// Gravity is in device coordinates: x right, y toward top of phone, z out of the screen.
    func process(gx: Double, gy: Double, gz: Double) {
        let rad2deg = 180.0 / Double.pi
        switch targetPose {
        case .flatOverhead:
            // Flat: gravity aligned with z (|gz| ~ 1) regardless of screen facing up or down.
            let tilt = acos(min(1, abs(gz))) * rad2deg
            let roll = atan2(gx, abs(gz)) * rad2deg
            apply(tilt: tilt, x: gx, y: gy, roll: roll)
        case .uprightEyeLevel:
            // Upright portrait: gravity points toward the bottom of the phone (gy ~ -1).
            let tilt = acos(min(1, max(-1, -gy))) * rad2deg
            let roll = atan2(gx, -gy) * rad2deg
            apply(tilt: tilt, x: gx, y: gz, roll: roll)
        }
    }

    private func apply(tilt: Double, x: Double, y: Double, roll: Double) {
        tiltDegrees = tilt
        bubbleX = max(-1, min(1, x * 2.2))
        bubbleY = max(-1, min(1, y * 2.2))
        rollDegrees = roll
        isLevel = tilt <= Self.levelToleranceDegrees
    }
}
