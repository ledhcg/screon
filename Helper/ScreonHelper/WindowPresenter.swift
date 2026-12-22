import AppKit
import SwiftUI

/// Owns the app's ordinary windows. AppKit windows rather than SwiftUI scenes so any part of the app can open them, including at launch,
/// before the menu bar panel has ever been shown.
///
/// The app lives in the menu bar. While one of these windows is open it is also a normal app, with a Dock icon and ⌘-Tab, so a window that
/// slipped behind others can be found again.
@MainActor
final class WindowPresenter: NSObject, NSWindowDelegate {
    enum Style {
        /// Resizable, content under a transparent title bar.
        case main
        /// Fixed size, dark, nothing but the content.
        case pairing
    }

    private var windows: [String: NSWindow] = [:]
    private var closeHandlers: [ObjectIdentifier: () -> Void] = [:]
    /// Called when the first window opens and when the last one closes.
    var onVisibilityChange: (Bool) -> Void = { _ in }

    func show<Content: View>(
        id: String, title: String, style: Style, onClose: (() -> Void)? = nil, @ViewBuilder content: () -> Content
    ) {
        NSApp.setActivationPolicy(.regular)
        if let existing = windows[id] {
            if existing.isMiniaturized { existing.deminiaturize(nil) }
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let controller = NSHostingController(rootView: content())
        if style == .main { controller.sceneBridgingOptions = [.title, .toolbars] }
        let window = NSWindow(contentViewController: controller)
        window.title = title
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        switch style {
        case .main:
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.setContentSize(NSSize(width: 780, height: 560))
            window.contentMinSize = NSSize(width: 680, height: 460)
            window.center()
            window.setFrameAutosaveName("main")
        case .pairing:
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: .darkAqua)
            window.isMovableByWindowBackground = true
            window.standardWindowButton(.zoomButton)?.isHidden = true
            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
            window.center()
        }
        let wasEmpty = windows.isEmpty
        windows[id] = window
        if let onClose { closeHandlers[ObjectIdentifier(window)] = onClose }
        if wasEmpty { onVisibilityChange(true) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func close(id: String) {
        windows[id]?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        windows = windows.filter { $0.value !== window }
        closeHandlers.removeValue(forKey: ObjectIdentifier(window))?()
        // Let go of the views now, so nothing keeps drawing or observing behind a closed window.
        window.contentViewController = nil
        if windows.isEmpty {
            onVisibilityChange(false)
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
