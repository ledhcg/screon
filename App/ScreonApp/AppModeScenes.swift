import ConnectionKit
import DesignKit
import SessionKit
import SwiftUI
import WindowKit

/// Scene id used with `openWindow(id:value:)` to open App Mode windows (launcher or remote window) for a `SceneRole`.
enum AppModeScene {
    static let id = "app-mode"
}

/// The content of an App Mode scene, chosen by its role.
@available(iOS 26, *)
struct AppModeRoleView: View {
    let role: SceneRole?
    @Environment(ConnectionsModel.self) private var computers
    @AppStorage(ThemeChoice.key) private var theme = ThemeChoice.system.rawValue

    var body: some View {
        switch role {
        case .remoteWindow(let computerID, let windowRef)?:
            RemoteWindowSceneView(role: .remoteWindow(computerID: computerID, windowRef: windowRef), computerID: computerID, windowRef: windowRef)
        case .launcher(let computerID)?:
            LauncherView(computerID: computerID)
        case .computerDesktop(let computerID)?:
            RootView(model: computers, autoConnect: computers.saved.first { $0.id == computerID })
        case .desktop?:
            RootView(model: computers)
        case nil:
            EmptyState("Choose a window from the list of your computers.", icon: .windows) { EmptyView() }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { Paint.canvas.color.ignoresSafeArea() }
                .preferredColorScheme(ThemeChoice(rawValue: theme)?.scheme)
        }
    }
}

/// The App Mode scenes. App Mode needs iPadOS 26 (free-form windows); the app itself still supports iOS 18.
@available(iOS 26, *)
struct AppModeScenes: Scene {
    let model: ConnectionsModel
    let registry: LinkSessionRegistry

    var body: some Scene {
        WindowGroup(id: AppModeScene.id, for: SceneRole.self) { $role in
            AppModeRoleView(role: role)
                .environment(model)
                .environment(registry)
        }
    }
}
