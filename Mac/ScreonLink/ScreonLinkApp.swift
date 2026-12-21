import SwiftUI

/// Screon Link: the Mac side of pairing. It shows a halo for an iPhone or iPad to scan, remembers the devices that paired, and
/// carries their Screen Sharing sessions to this Mac inside an encrypted, authenticated tunnel.
@main
struct ScreonLinkApp: App {
    @State private var model = HelperModel.shared

    init() {
        // Start listening at launch. A menu bar app has no window to hang this on, and the menu bar label's own lifecycle is not a
        // dependable trigger: paired devices must be able to reach the Mac even if nobody ever opens the menu.
        Task { await HelperModel.shared.start() }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuPanel(model: model)
        } label: {
            Image(systemName: model.activeSessions > 0 ? "dot.circle.and.hand.point.up.left.fill" : "circle.hexagongrid.circle")
                .accessibilityLabel("Screon Link")
        }
        .menuBarExtraStyle(.window)

        Window("Pair a Device", id: PairingWindow.id) {
            PairingWindow(model: model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}
