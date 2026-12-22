import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import HelperCore
import LinkProtocol
import LinkTransport
import Observation
import OpticalLink
import os
import ServiceManagement
import SwiftUI

enum PermissionKind: CaseIterable {
    case accessibility, postEvents, screenRecording
}

enum LocalNetworkNote {
    /// There is no query API for Local Network. `listening` is the closest signal: the listener started.
    case unknown, listening
}

struct PermissionSnapshot: Equatable {
    var accessibility = false
    var postEvents = false
    var screenRecording = false

    var allGranted: Bool { accessibility && postEvents && screenRecording }
    var missingCount: Int { [accessibility, postEvents, screenRecording].filter { !$0 }.count }
    func isGranted(_ kind: PermissionKind) -> Bool {
        switch kind {
        case .accessibility: accessibility
        case .postEvents: postEvents
        case .screenRecording: screenRecording
        }
    }
}

/// Pairing by comparing six digits, for a device without a usable camera. Pairing with the orb is `ScreenLink.pairing`.
enum DigitPairing: Equatable {
    case off
    case waiting(expiry: Date)
    case paired(name: String)
    case expired
}

/// One device as the user thinks of it. It can hold two pairings with keys of their own: the Screen Sharing tunnel and App Mode.
struct DeviceEntry: Identifiable, Equatable {
    var id: String
    var name: String
    var addedAt: Date
    var tunnel: Data?
    var appMode: Data?
    var isConnected = false

    /// iOS names devices "iPhone" or "iPad" unless the owner renamed them here.
    var symbol: String {
        if name.localizedCaseInsensitiveContains("ipad") { return "ipad" }
        return name.localizedCaseInsensitiveContains("iphone") ? "iphone" : "ipad.and.iphone"
    }

    var displayName: String { name.isEmpty ? String(localized: "Unnamed device") : name }
}

enum UpdateState: Equatable {
    case idle
    case checking
    case upToDate
    case available(version: String, releaseURL: URL)
    case needsNewerMacOS(version: String)
    case notConfigured
    case failed
}

enum SettingsKey {
    static let askBeforeEachSession = "askBeforeEachSession"
    static let useVirtualStage = "useVirtualStage"
    static let audioEnabled = "audioEnabled"
    static let checkUpdatesAutomatically = "checkUpdatesAutomatically"
    static let onboardingDone = "onboardingDone"
    static let lastUpdateCheck = "lastUpdateCheck"
    /// Raw value of an `OrbPalette`; absent: a new colour with every code.
    static let orbPalette = "orbPalette"
    /// App Mode key hash (hex) → tunnel fingerprint (hex) of the same physical device. Display only: it decides nothing about trust.
    static let sameDevice = "sameDevice"
}

/// The helper's state, for the menu bar UI. Owns the `HelperService`, the link listener and the paired-device store.
@MainActor @Observable
final class HelperModel {
    static let shared = HelperModel()
    nonisolated static let identityLabel = "link"
    nonisolated static let identityTagPrefix = "app.screon.helper.identity"

    // MARK: Published state

    private(set) var status = HelperStatus()
    private(set) var startError: String?
    private(set) var pairedDevices: [PairedDevice] = []
    private(set) var digits: DigitPairing = .off
    let link = ScreenLink()
    private(set) var permissions = PermissionSnapshot()
    private(set) var update: UpdateState = .idle
    private(set) var loginItemStatus: SMAppService.Status = .notRegistered
    private(set) var loginItemError = false
    /// A setting that needs the service to restart changed while an iPad was connected.
    private(set) var restartPending = false
    /// The page the main window shows.
    var section = MainSection.overview

    var askBeforeEachSession: Bool { didSet { UserDefaults.standard.set(askBeforeEachSession, forKey: SettingsKey.askBeforeEachSession) } }
    var useVirtualStage: Bool {
        didSet {
            UserDefaults.standard.set(useVirtualStage, forKey: SettingsKey.useVirtualStage)
            serviceSettingChanged()
        }
    }
    var audioEnabled: Bool {
        didSet {
            UserDefaults.standard.set(audioEnabled, forKey: SettingsKey.audioEnabled)
            serviceSettingChanged()
        }
    }
    var checkUpdatesAutomatically: Bool {
        didSet { UserDefaults.standard.set(checkUpdatesAutomatically, forKey: SettingsKey.checkUpdatesAutomatically) }
    }

    /// Colours of the orb; nil gives every code new ones.
    var orbPalette: OrbPalette? {
        didSet {
            UserDefaults.standard.set(orbPalette?.rawValue, forKey: SettingsKey.orbPalette)
            Task { await link.setPalette(orbPalette) }
        }
    }

    // MARK: Collaborators

    let windows = WindowPresenter()
    @ObservationIgnored private let approvals = ApprovalCenter()
    @ObservationIgnored private let log = Logger(subsystem: "app.screon.helper", category: "app")
    @ObservationIgnored private var service: HelperService?
    @ObservationIgnored private var listener: LinkServerListener?
    @ObservationIgnored private var store: FilePairedDeviceStore?
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    @ObservationIgnored private var permissionTask: Task<Void, Never>?
    @ObservationIgnored private var pairingTask: Task<Void, Never>?
    @ObservationIgnored private var pairingBaseline: [Data: Date] = [:]
    @ObservationIgnored private var sameDevice: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: SettingsKey.sameDevice) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: SettingsKey.sameDevice) }
    }
    @ObservationIgnored private var restarting = false

    private init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            SettingsKey.askBeforeEachSession: false,  // decision 5: approval only at first pairing
            // Off until moving windows onto a virtual display is proven on real Macs (plan spike S8): windows stream where
            // they are, which ScreenCaptureKit supports for covered windows too.
            SettingsKey.useVirtualStage: false,
            SettingsKey.audioEnabled: false,
            SettingsKey.checkUpdatesAutomatically: true,
        ])
        askBeforeEachSession = defaults.bool(forKey: SettingsKey.askBeforeEachSession)
        useVirtualStage = defaults.bool(forKey: SettingsKey.useVirtualStage)
        audioEnabled = defaults.bool(forKey: SettingsKey.audioEnabled)
        checkUpdatesAutomatically = defaults.bool(forKey: SettingsKey.checkUpdatesAutomatically)
        orbPalette = (defaults.object(forKey: SettingsKey.orbPalette) as? Int).flatMap(OrbPalette.init(rawValue:))
    }

    // MARK: Lifecycle

    func launch() async {
        refreshLoginItem()
        refreshPermissions()
        windows.onVisibilityChange = { [weak self] visible in self?.uiVisible(visible, key: "windows") }
        startPermissionPolling()
        link.makeInvitation = { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.appModeInvitation()
        }
        if !UserDefaults.standard.bool(forKey: SettingsKey.onboardingDone) { showOnboarding() }
        // The two services are independent: Screen Sharing must work even if App Mode cannot start, and the other way round.
        await link.setPalette(orbPalette)
        async let tunnel: Void = link.start()
        await startService()
        await tunnel
        if checkUpdatesAutomatically { await checkForUpdatesIfDue() }
    }

    /// Stops listening, disconnects iPads and puts every window back. Safe to call twice.
    func shutdown() async {
        pairingTask?.cancel()
        statusTask?.cancel()
        permissionTask?.cancel()
        await listener?.server.closePairingWindow()
        await link.stop()
        await service?.stop()
        service = nil
        listener = nil
    }

    private func startService() async {
        startError = nil
        do {
            let storeURL = try FilePairedDeviceStore.defaultURL()
            let store = store ?? FilePairedDeviceStore(url: storeURL)
            self.store = store
            refreshPairedDevices()

            // The file-based keychain: the data-protection keychain needs a provisioning profile that a Developer ID app
            // distributed outside the App Store does not have.
            // Off the main actor, like the tunnel's identity: macOS may ask the user before it answers.
            let (tag, label) = (Self.identityTagPrefix, Self.identityLabel)
            let identity = try await Task.detached {
                let identities = KeychainIdentityStore(tagPrefix: tag, useDataProtectionKeychain: false)
                _ = try identities.loadOrCreate(role: .helper, label: label)
                return LinkSecIdentity(try identities.secIdentity(label: label))
            }.value

            let approvals = approvals
            let settings = HelperPairingSettings(
                identity: identity, macName: Host.current().localizedName ?? "Mac", pairedDevices: store,
                approvalHandler: { [weak self] request in
                    let allowed = await approvals.request(request)
                    if case .newPairing(.qr) = request.reason {
                        Task { @MainActor in await self?.invitationAnswered(allowed, device: request.deviceSPKIHash) }
                    }
                    return allowed
                },
                askBeforeEachSession: { UserDefaults.standard.bool(forKey: SettingsKey.askBeforeEachSession) })
            let listener = try LinkServerListener(settings: settings, audio: false)
            var options = HelperServiceOptions()
            if !useVirtualStage { options.stageDisplay = nil }
            // Audio stays off on the wire until HelperCore gets an Opus encoder (`HelperDependencies.audio`); the switch is kept
            // so the setting survives that change.
            options.audioEnabled = audioEnabled
            let service = HelperService(dependencies: try .live(listener: listener), options: options)
            self.listener = listener
            self.service = service
            observeStatus(of: service)
            try await service.start()
#if DEBUG
            await writeDebugPairingPayload(server: listener.server)
#endif
        } catch {
            log.error("could not start the service: \(String(describing: error), privacy: .public)")
            startError = String(describing: error)
        }
    }

#if DEBUG
    /// Debug builds only: `SCREON_HELPER_LINK_OUT=<file>` writes the pairing link there (the text a scanned orb leads to), so a
    /// device test can pair through the app's DEBUG `LINK_PAIRING` hook without a camera. Never compiled into Release.
    private func writeDebugPairingPayload(server: LinkServer) async {
        guard let path = ProcessInfo.processInfo.environment["SCREON_HELPER_LINK_OUT"], !path.isEmpty else { return }
        do {
            let payload = try await server.makePairingQRPayload(hostHints: HostHints.current())
            try Data(try payload.encoded().utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
            log.fault("SCREON_HELPER_LINK_OUT: wrote a pairing link (debug build only)")
        } catch {
            log.error("could not write the debug pairing link: \(String(describing: error), privacy: .public)")
        }
    }
#endif

    /// Stops and starts the service again (settings that are read at start, or a retry after a failure).
    func restartService() async {
        guard !restarting else { return }
        restarting = true
        defer { restarting = false }
        statusTask?.cancel()
        await listener?.server.closePairingWindow()
        await service?.stop()
        service = nil
        listener = nil
        digits = .off
        restartPending = false
        await startService()
    }

    private func serviceSettingChanged() {
        guard service != nil else { return }
        if status.sessions.isEmpty {
            Task { await restartService() }
        } else {
            restartPending = true
        }
    }

    private func observeStatus(of service: HelperService) {
        statusTask?.cancel()
        statusTask = Task { [weak self] in
            for await next in await service.statusUpdates() {
                guard let self else { return }
                if next.accessibility != self.status.accessibility || next.screenRecording != self.status.screenRecording {
                    self.log.info("permissions: accessibility \(String(describing: next.accessibility), privacy: .public), screen recording \(String(describing: next.screenRecording), privacy: .public)")
                }
                self.status = next
                self.refreshPairedDevices()
                if next.sessions.isEmpty && self.restartPending { await self.restartService() }
            }
        }
    }

    // MARK: Sessions and devices

    func disconnect(sessionID: UInt64) {
        Task { await service?.disconnect(sessionID: sessionID) }
    }

    func disconnectAll() {
        Task {
            await service?.disconnectAll()
            for session in link.sessions { await link.disconnect(fingerprint: session.fingerprint) }
        }
    }

    func restoreWindows() {
        Task { await service?.restoreWindows() }
    }

    func refreshPairedDevices() {
        let devices = store?.all() ?? []
        if devices != pairedDevices { pairedDevices = devices }
        // A device that pairs again keeps its key and gets a new date.
        if case .waiting = digits, let new = devices.last(where: { pairingBaseline[$0.spkiHash] != $0.pairedAt }) {
            pairingTask?.cancel()
            digits = .paired(name: new.name)
        }
    }

    /// Both lists as one, newest first.
    var devices: [DeviceEntry] {
        let same = sameDevice
        var result = link.devices.map { peer in
            DeviceEntry(
                id: peer.id, name: peer.name, addedAt: peer.addedAt, tunnel: peer.fingerprint,
                isConnected: link.sessions.contains { $0.fingerprint == peer.fingerprint })
        }
        for device in pairedDevices {
            let isConnected = status.sessions.contains { $0.deviceID == device.spkiHash }
            if let twin = same[device.spkiHash.hex], let index = result.firstIndex(where: { $0.id == twin && $0.appMode == nil }) {
                result[index].appMode = device.spkiHash
                result[index].isConnected = result[index].isConnected || isConnected
            } else {
                result.append(DeviceEntry(
                    id: device.spkiHash.hex, name: device.name, addedAt: device.pairedAt, appMode: device.spkiHash, isConnected: isConnected))
            }
        }
        return result.sorted { $0.addedAt > $1.addedAt }
    }

    func rename(_ entry: DeviceEntry, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let hash = entry.appMode {
            do { _ = try store?.rename(spkiHash: hash, to: trimmed) } catch {
                log.error("rename failed: \(String(describing: error), privacy: .public)")
            }
            refreshPairedDevices()
        }
        if let fingerprint = entry.tunnel { Task { await link.rename(fingerprint: fingerprint, to: trimmed) } }
    }

    /// Forgets the device in both lists and ends whatever it has open.
    func remove(_ entry: DeviceEntry) {
        if let hash = entry.appMode {
            sameDevice[hash.hex] = nil
            if let device = pairedDevices.first(where: { $0.spkiHash == hash }) { revoke(device) }
        }
        if let fingerprint = entry.tunnel { Task { await link.remove(fingerprint: fingerprint) } }
    }

    func disconnect(_ entry: DeviceEntry) {
        for session in status.sessions where session.deviceID == entry.appMode { disconnect(sessionID: session.id) }
        if let fingerprint = entry.tunnel { Task { await link.disconnect(fingerprint: fingerprint) } }
    }

    /// Removes the pairing and closes the device's live sessions.
    func revoke(_ device: PairedDevice) {
        Task {
            do {
                if let server = listener?.server {
                    _ = try await server.revoke(deviceSPKIHash: device.spkiHash)
                } else {
                    _ = try store?.revoke(spkiHash: device.spkiHash)
                }
            } catch {
                log.error("revoke failed: \(String(describing: error), privacy: .public)")
            }
            refreshPairedDevices()
        }
    }

    // MARK: Pairing

    /// Opens the pairing window with a fresh orb.
    func beginPairing() {
        cancelDigits()
        showPairingWindow()
        Task {
            await link.checkScreenSharing()
            await link.beginPairing()
        }
    }

    /// The text a device that has just scanned the orb gets over the encrypted connection: address, key pin and a single-use secret of
    /// the App Mode service. The person at the Mac still has to approve.
    private func appModeInvitation() async throws -> String {
        guard let server = listener?.server else { throw LinkSessionError.transport("not running") }
        return try await server.makePairingQRPayload(hostHints: HostHints.current()).encoded()
    }

    private func invitationAnswered(_ allowed: Bool, device hash: Data) async {
        guard case .approving = link.pairing else { return }
        guard allowed else { return await link.invitationFinished(accepted: false) }
        // Approved: the device is stored within a moment, when the handshake completes. That is when both screens celebrate.
        let started = Date()
        while Date().timeIntervalSince(started) < 10 {
            if let device = store?.device(spkiHash: hash), device.pairedAt.timeIntervalSince(started) > -5 {
                if let twin = link.arrivingDeviceID { sameDevice[hash.hex] = twin }
                await link.invitationFinished(accepted: true)
                refreshPairedDevices()
                return
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        await link.invitationFinished(accepted: false)
    }

    /// Takes back the pairing that has just been made, App Mode included.
    func undoLastPairing() {
        guard let peer = link.lastPaired else { return }
        if let entry = devices.first(where: { $0.id == peer.id }) { remove(entry) }
        beginPairing()
    }

    /// Pairing for App Mode without a camera: both devices show six digits to compare.
    func beginDigitPairing() {
        guard let server = listener?.server else { return }
        showPairingWindow()
        pairingBaseline = Dictionary(pairedDevices.map { ($0.spkiHash, $0.pairedAt) }, uniquingKeysWith: { first, _ in first })
        let duration = PairingAdmission.defaultWindow
        let expiry = Date().addingTimeInterval(duration)
        digits = .waiting(expiry: expiry)
        Task {
            await link.endPairing()
            await server.openPairingWindow(method: .sas, duration: duration)
            watchDigits(until: expiry)
        }
    }

    private func showPairingWindow() {
        windows.show(
            id: WindowID.pairing, title: String(localized: "Pair a Device"), style: .pairing, onClose: { [weak self] in self?.cancelPairing() }
        ) { PairingView(model: self) }
    }

    private func watchDigits(until expiry: Date) {
        pairingTask?.cancel()
        pairingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled else { return }
                self.refreshPairedDevices()
                if Date() >= expiry {
                    if case .waiting = self.digits { self.digits = .expired }
                    return
                }
            }
        }
    }

    private func cancelDigits() {
        pairingTask?.cancel()
        digits = .off
    }

    /// The window closed: no code works any more and approvals still waiting are cancelled.
    func cancelPairing() {
        cancelDigits()
        let server = listener?.server
        Task {
            await link.endPairing()
            await server?.closePairingWindow()
        }
    }

    /// Where a device reaches this Mac, for typing into "Pair with code": every host hint (the `.local` name, LAN addresses, a Tailscale
    /// address for use away from home) and the listening port.
    var pairingAddress: (hosts: [String], port: UInt16)? {
        let hosts = HostHints.current()
        guard let port = status.listeningPort, !hosts.isEmpty else { return nil }
        return (hosts, port)
    }

    // MARK: Permissions

    func refreshPermissions() {
        let probe = SystemPermissionProbe()
        let next = PermissionSnapshot(
            accessibility: probe.state(of: .accessibility) == .granted,
            postEvents: CGPreflightPostEventAccess(),
            screenRecording: probe.state(of: .screenRecording) == .granted)
        if next != permissions { permissions = next }
    }

    /// The parts of the interface on screen now. While there are none, nothing is polled: the service reports a lost permission by itself.
    @ObservationIgnored private var visibleParts: Set<String> = []

    func uiVisible(_ visible: Bool, key: String) {
        let wasIdle = visibleParts.isEmpty
        if visible { visibleParts.insert(key) } else { visibleParts.remove(key) }
        if wasIdle != visibleParts.isEmpty { startPermissionPolling() }
    }

    private func startPermissionPolling() {
        permissionTask?.cancel()
        refreshPermissions()
        guard !visibleParts.isEmpty else { return }
        permissionTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                if tick % 5 == 0 { await self?.link.checkScreenSharing() }
                tick += 1
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                self?.refreshPermissions()
            }
        }
    }

    func request(_ kind: PermissionKind) {
        switch kind {
        case .accessibility:
            // "AXTrustedCheckOptionPrompt" is the value of kAXTrustedCheckOptionPrompt.
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .postEvents:
            _ = CGRequestPostEventAccess()
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        }
        refreshPermissions()
    }

    var localNetworkNote: LocalNetworkNote { status.isRunning ? .listening : .unknown }

    enum SettingsPane: String {
        case sharing = "x-apple.systempreferences:com.apple.Sharing-Settings.extension"
        case accessibility = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case screenRecording = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case localNetwork = "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork"
    }

    func openSettings(_ pane: SettingsPane) {
        if let url = URL(string: pane.rawValue) { NSWorkspace.shared.open(url) }
    }

    /// The main window, on `section` when given.
    func showMain(_ section: MainSection? = nil) {
        refreshPermissions()
        refreshLoginItem()
        if let section { self.section = section }
        windows.show(id: WindowID.main, title: "Screon", style: .main) { MainWindow(model: self) }
    }

    /// First launch: the main window on the page that says what is missing.
    func showOnboarding() {
        UserDefaults.standard.set(true, forKey: SettingsKey.onboardingDone)
        showMain(permissions.allGranted ? .overview : .permissions)
    }

    /// Some grants only take effect in a new process. The new instance waits for this one to exit (`--relaunch`).
    func relaunch() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1; exec /usr/bin/open -n \"$0\" --args --relaunch", Bundle.main.bundlePath]
        try? process.run()
        NSApp.terminate(nil)
    }

    // MARK: Login item

    func refreshLoginItem() {
        loginItemStatus = SMAppService.mainApp.status
    }

    var launchAtLogin: Bool { loginItemStatus == .enabled || loginItemStatus == .requiresApproval }

    func setLaunchAtLogin(_ enabled: Bool) {
        loginItemError = false
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            log.error("login item change failed: \(String(describing: error), privacy: .public)")
            loginItemError = true
        }
        refreshLoginItem()
    }

    func openLoginItemsSettings() { SMAppService.openSystemSettingsLoginItems() }

    // MARK: Updates

    private var updateChecker: UpdateChecker? {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let urlText = info["ScreonUpdateManifestURL"] as? String, let url = URL(string: urlText) else { return nil }
        let key = (info["ScreonUpdatePublicKey"] as? String) ?? ""
        return UpdateChecker(manifestURL: url, publicKeyBase64: key) { try await HTTPSFetcher.fetch($0, maxBytes: $1) }
    }

    private func checkForUpdatesIfDue() async {
        let last = UserDefaults.standard.double(forKey: SettingsKey.lastUpdateCheck)
        guard Date().timeIntervalSince1970 - last > 24 * 3600 else { return }
        await checkForUpdates()
    }

    func checkForUpdates() async {
        guard update != .checking else { return }
        guard let checker = updateChecker else { update = .notConfigured; return }
        let info = Bundle.main.infoDictionary ?? [:]
        guard let current = SemanticVersion((info["CFBundleShortVersionString"] as? String) ?? "") else { update = .failed; return }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let macOS = SemanticVersion(major: os.majorVersion, minor: os.minorVersion, patch: os.patchVersion)
        update = .checking
        do {
            switch try await checker.check(current: current, macOS: macOS) {
            case .upToDate: update = .upToDate
            case .available(let manifest): update = .available(version: manifest.version.description, releaseURL: manifest.releaseURL)
            case .requiresNewerMacOS(let manifest): update = .needsNewerMacOS(version: manifest.version.description)
            }
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: SettingsKey.lastUpdateCheck)
        } catch UpdateError.notConfigured {
            update = .notConfigured
        } catch {
            log.error("update check failed: \(String(describing: error), privacy: .public)")
            update = .failed
        }
    }

    // MARK: Derived

    var versionString: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = (info["CFBundleShortVersionString"] as? String) ?? "?"
        let build = (info["CFBundleVersion"] as? String) ?? "?"
        return "\(version) (\(build))"
    }

    /// One line that says how things stand, for the menu bar panel and the overview.
    var summary: (level: StatusDot.Level, text: LocalizedStringKey) {
        if link.isStarting || status.phase == .starting { return (.idle, "Starting…") }
        if !link.isListening && startError != nil { return (.warning, "Not running") }
        if isInUse { return (.good, "A device is using this Mac") }
        return needsAttention ? (.warning, "Ready, with limits") : (.good, "Ready")
    }

    /// Anyone using this Mac right now, through either service.
    var isInUse: Bool { !status.sessions.isEmpty || !link.sessions.isEmpty }

    /// Something keeps part of the app from working.
    var needsAttention: Bool {
        startError != nil || !link.isListening || !permissions.allGranted || link.screenSharing == .off || !blockingIssues.isEmpty
    }

    /// Issues worth a line of their own: permissions and start failures have better places.
    var blockingIssues: [HelperStatus.Issue] {
        status.issues.filter {
            switch $0 {
            case .permissionMissing, .failed: false
            default: true
            }
        }
    }

    var menuBarSymbol: String {
        if startError != nil && !link.isListening { return "exclamationmark.triangle" }
        return isInUse ? "circle.hexagongrid.circle.fill" : "circle.hexagongrid.circle"
    }
}

enum WindowID {
    static let main = "main"
    static let pairing = "pairing"
}

enum MainSection: Hashable, CaseIterable { case overview, devices, permissions, settings }

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

extension Optional where Wrapped == OrbPalette {
    /// Name of a colour choice, for people.
    var title: String {
        switch self {
        case nil: String(localized: "New colour with every code")
        case .glacierGold?: String(localized: "Glacier Gold")
        case .aurora?: String(localized: "Aurora")
        case .ember?: String(localized: "Ember")
        case .moonstone?: String(localized: "Moonstone")
        case .nebula?: String(localized: "Nebula")
        case .jade?: String(localized: "Jade")
        }
    }
}
