import Foundation

/// Where the mock RFB server listens. The simulator shares the Mac's loopback, so `127.0.0.1` works there; a real iPhone or iPad needs the
/// Mac's address on the local network, passed as `TEST_RUNNER_RFB_TEST_HOST` (xcodebuild hands `TEST_RUNNER_*` variables to the test runner
/// without the prefix). See `Tools/mock-rfb-server/run_device_test.sh`.
enum TestServer {
    static var host: String { ProcessInfo.processInfo.environment["RFB_TEST_HOST"] ?? "127.0.0.1" }
}
