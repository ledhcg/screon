import Foundation
import RemoteDisplay

/// The motion source for the air pointer on this device; `nil` when it has no sensors for it.
@MainActor
enum AirMotion {
    static func source() -> (any MotionSource)? {
        #if DEBUG
        // UI tests: the simulator has no sensors, so turn steadily to the right (`RFB_FAKE_MOTION=1`).
        if ProcessInfo.processInfo.environment["RFB_FAKE_MOTION"] == "1" { return SteadyTurn() }
        #endif
        return DeviceMotionSource()
    }
}

#if DEBUG
/// A phone lying flat that turns to the right at half a radian per second.
@MainActor
private final class SteadyTurn: MotionSource {
    private var task: Task<Void, Never>?

    func start(_ handler: @escaping @MainActor (MotionReading) -> Void) {
        stop()
        task = Task { @MainActor in
            while !Task.isCancelled {
                handler(MotionReading(rotation: SIMD3(0, 0, -0.5), gravity: SIMD3(0, 0, -1), time: ProcessInfo.processInfo.systemUptime))
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
#endif
