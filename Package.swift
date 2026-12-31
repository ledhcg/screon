// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Screon",
    defaultLocalization: "en",
    platforms: [.macOS(.v15), .iOS(.v18), .watchOS(.v11)],
    products: [
        .library(name: "RFBCrypto", targets: ["RFBCrypto"]),
        .library(name: "RFBKit", targets: ["RFBKit"]),
        .library(name: "RemoteDisplay", targets: ["RemoteDisplay"]),
        .library(name: "InputKit", targets: ["InputKit"]),
        .library(name: "MicKit", targets: ["MicKit"]),
        .library(name: "MirrorKit", targets: ["MirrorKit"]),
        .library(name: "MotionKit", targets: ["MotionKit"]),
        .library(name: "ConnectionKit", targets: ["ConnectionKit"]),
        .library(name: "SessionKit", targets: ["SessionKit"]),
        .library(name: "Localization", targets: ["Localization"]),
        .library(name: "OpticalLink", targets: ["OpticalLink"]),
        .library(name: "HaloDisplay", targets: ["HaloDisplay"]),
        .library(name: "DesignKit", targets: ["DesignKit"]),
        .library(name: "PairingKit", targets: ["PairingKit"]),
        .library(name: "LinkKit", targets: ["LinkKit"]),
        .library(name: "LinkProtocol", targets: ["LinkProtocol"]),
        .library(name: "LinkTransport", targets: ["LinkTransport"]),
        .library(name: "WindowKit", targets: ["WindowKit"]),
        .library(name: "HelperCore", targets: ["HelperCore"]),
    ],
    targets: [
        .systemLibrary(name: "CZlib", path: "Sources/CZlib"),
        .target(
            name: "RFBCrypto",
            // A 4096-bit number in a debug build (-Onone) is ~25 times slower, making each test run cost tens of seconds
            // just to authenticate. Always optimize this target. unsafeFlags is only allowed for root/local packages like this one.
            swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]
        ),
        .target(
            name: "RFBKit", dependencies: ["RFBCrypto", "CZlib"],
            // ZRLE decoding writes pixel by pixel: measured on a real Mac stream (2560x1440), a debug build (-Onone) takes 702 ms per update
            // versus 11 ms optimized, i.e. only 1-2 frames per second on an iPad installed with default Xcode settings. Always optimize the data path.
            swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]
        ),
        .target(
            name: "RemoteDisplay", dependencies: ["RFBKit", "InputKit", "MotionKit", "Localization"],
            resources: [.process("Resources")],
            swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))] // GPU upload, cursor drawing: same hot path
        ),
        // Localized UI string lookup: English is the source (the key string itself), Vietnamese lives in Resources/vi.lproj.
        .target(name: "Localization"),
        // Pointing by moving a phone or a wrist, and what the Watch tells the iPhone. Pure; the only package the Watch app uses.
        .target(name: "MotionKit"),
        .target(
            name: "InputKit", dependencies: ["RFBKit", "Localization", "MotionKit"],
            resources: [.process("Resources")]
        ),
        .target(name: "ConnectionKit", dependencies: ["Localization"], resources: [.process("Resources")]),
        .target(
            name: "SessionKit", dependencies: ["RFBKit", "InputKit", "ConnectionKit", "Localization"],
            resources: [.process("Resources")]
        ),
        // Halo codes: the animated optical code a device shows to pair with another. Pure logic, no UI.
        .target(
            name: "OpticalLink",
            swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))] // runs on every camera picture and every drawn frame
        ),
        // Metal renderer, SwiftUI view and camera scanner for halo codes. Shared by the iOS app and the Mac helper.
        .target(name: "HaloDisplay", dependencies: ["OpticalLink"]),
        // Screon's own look: colours, type, motion, icons and controls. SwiftUI only, shared by both apps. Knows nothing of the orb.
        .target(name: "DesignKit"),
        // Device pairing: handshakes and the encrypted record channel. CryptoKit only, no I/O.
        .target(name: "PairingKit", dependencies: ["RFBCrypto"]),
        // Pairing over the local network: listener, client, encrypted byte stream, trust store, relay.
        .target(name: "LinkKit", dependencies: ["PairingKit", "OpticalLink", "RFBKit", "RFBCrypto"]),
        // The real-time core of the microphone link: a lock-free queue and a jitter buffer. C, because an audio thread may not allocate or lock.
        .target(name: "CMicAudio"),
        // A device's microphone over the encrypted link: Opus, sender, receiver, capture (iOS), virtual device (macOS).
        .target(name: "MicKit", dependencies: ["CMicAudio", "RFBKit"]),
        // The Mac's screen as hardware-encoded video beside a session: wire format and pacing. Pure.
        .target(name: "MirrorKit", dependencies: ["RFBKit"]),
        // App Mode: wire format of the Screon link between the iPad app and the Mac helper. Pure, iOS + macOS.
        .target(name: "LinkProtocol"),
        // App Mode transport: QUIC/TLS over Network.framework, identities, pairing, resume. iOS + macOS.
        .target(name: "LinkTransport", dependencies: ["LinkProtocol"]),
        // App Mode client model: apps, windows, surfaces, coordinates, input routing. Pure logic.
        .target(
            name: "WindowKit", dependencies: ["LinkProtocol", "InputKit", "Localization"],
            resources: [.process("Resources")]
        ),
        // App Mode Mac side: window tracking, capture, encoding, input injection, stage. macOS only (#if os(macOS)).
        .target(
            name: "HelperCore", dependencies: ["LinkProtocol", "LinkTransport", "Localization", "MirrorKit", "RFBKit"],
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "mock-link-helper",
            dependencies: ["LinkProtocol", "LinkTransport"],
            path: "Tools/mock-link-helper",
            exclude: ["README.md", "run_appmode_test.sh", "verify_appmode.py"]
        ),
        .executableTarget(
            name: "rfbprobe",
            dependencies: ["RFBKit"],
            path: "Tools/rfbprobe"
        ),
        .testTarget(name: "RFBCryptoTests", dependencies: ["RFBCrypto"]),
        .testTarget(name: "OpticalLinkTests", dependencies: ["OpticalLink"]),
        .testTarget(name: "HaloDisplayTests", dependencies: ["HaloDisplay", "OpticalLink"]),
        .testTarget(name: "DesignKitTests", dependencies: ["DesignKit"]),
        .testTarget(name: "PairingKitTests", dependencies: ["PairingKit", "RFBCrypto"]),
        .testTarget(name: "LinkKitTests", dependencies: ["LinkKit", "PairingKit", "OpticalLink", "RFBKit"]),
        .testTarget(name: "MotionKitTests", dependencies: ["MotionKit"]),
        .testTarget(name: "MirrorKitTests", dependencies: ["MirrorKit", "HelperCore", "LinkProtocol", "RemoteDisplay", "RFBKit"]),
        .testTarget(name: "MicKitTests", dependencies: ["MicKit", "CMicAudio", "RFBKit"]),
        .testTarget(name: "RFBKitTests", dependencies: ["RFBKit", "RFBCrypto"]),
        .testTarget(name: "RemoteDisplayTests", dependencies: ["RemoteDisplay", "RFBKit", "Localization"]),
        .testTarget(name: "InputKitTests", dependencies: ["InputKit", "RFBKit", "Localization", "MotionKit"]),
        .testTarget(name: "SessionKitTests", dependencies: ["SessionKit", "ConnectionKit", "RFBKit", "InputKit", "CZlib", "Localization"]),
        .testTarget(name: "ConnectionKitTests", dependencies: ["ConnectionKit", "RFBKit", "Localization"]),
        .testTarget(name: "LinkProtocolTests", dependencies: ["LinkProtocol"]),
        .testTarget(name: "LinkTransportTests", dependencies: ["LinkTransport", "LinkProtocol"]),
        .testTarget(name: "WindowKitTests", dependencies: ["WindowKit", "LinkProtocol", "InputKit", "Localization"]),
        .testTarget(name: "HelperCoreTests", dependencies: ["HelperCore", "LinkProtocol", "LinkTransport", "Localization"]),
    ]
)
