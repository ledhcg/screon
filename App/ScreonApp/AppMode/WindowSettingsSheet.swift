import DesignKit
import SwiftUI
import WindowKit

/// The options of a remote window, the content of the sheet of the "…" button of an App Mode window: how the picture is shown, the Mac
/// window's actions, and a button at the foot that closes this window (or goes back to the apps).
@available(iOS 26, *)
struct WindowSettingsSheet: View {
    let model: RemoteWindowSceneModel
    let isPhone: Bool
    let close: () -> Void
    let openDesktop: () -> Void
    let closeScene: () -> Void

    var body: some View {
        let actions = WindowActionAvailability(window: model.boundState)
        VStack(alignment: .leading, spacing: 20) {
            Panel("View") {
                ChoiceRow("Size", icon: .fit, selection: Bindable(model).fitMode, options: [
                    Option(.fit, "Fit", icon: .fit), Option(.fill, "Fill", icon: .fill), Option(.actual, "Actual size", icon: .actualSize),
                ])
                SwitchRow("Keyboard", icon: .keyboard, isOn: Bindable(model).isKeyboardVisible)
                ActionRow("Reset zoom", icon: .zoomReset) { perform { model.view?.resetZoom() } }
            }
            Panel("Mac window") {
                if actions.canResize {
                    ActionRow("Resize Mac window to fit", icon: .matchDevice) { perform { model.resizeMacWindowToScene() } }
                        .accessibilityIdentifier("action-resize-mac")
                }
                if actions.canMinimise {
                    ActionRow("Minimize", icon: .minimize) { perform { model.macCommand(.minimise) } }
                        .accessibilityIdentifier("action-minimise")
                }
                if actions.canZoom {
                    ActionRow("Zoom", icon: .fill) { perform { model.macCommand(.zoom) } }
                        .accessibilityIdentifier("action-zoom")
                }
                if actions.canExitFullScreen {
                    ActionRow("Exit full screen", icon: .window) { perform { model.macCommand(.exitFullScreen) } }
                        .accessibilityIdentifier("action-exit-full-screen")
                }
                if actions.canClose {
                    ActionRow("Close Mac window", icon: .closeWindow) { perform { model.macCommand(.close) } }
                        .accessibilityIdentifier("action-close-mac")
                }
                ActionRow("Show on full desktop", icon: .screen) { perform(openDesktop) }
                    .accessibilityIdentifier("action-show-desktop")
            }
            Button(isPhone ? "Back to apps" : "Close this window") {
                perform(closeScene) // the window on the Mac stays
            }
            .buttonStyle(ActionStyle(.quiet, isWide: true))
            .accessibilityIdentifier("action-close-scene")
        }
    }

    private func perform(_ action: () -> Void) {
        close()
        action()
    }
}

/// The menus of the Mac app in this window, the content of a sheet: a list that opens level by level, and a tap runs the item on the Mac.
///
/// It asks the Mac for the menu when it opens (and again until the Mac answers or a few seconds pass), so it works whether or not the menu
/// had been fetched earlier: a menu asked for before the link was up used to stay empty for the whole session.
@available(iOS 26, *)
struct RemoteMenuSheet: View {
    let model: RemoteWindowSceneModel
    let close: () -> Void
    @State private var entries: [RemoteMenuEntry] = []
    @State private var isLoading = true
    /// The submenus opened so far, by the path the Mac gave each: the tree may be renewed while one is open.
    @State private var opened: [[UInt16]] = []
    @State private var goesBack = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The submenu shown now, or nil for the menu bar itself (also when the renewed tree no longer has it).
    private var current: RemoteMenuEntry? {
        var level = entries, found: RemoteMenuEntry?
        for path in opened {
            guard let next = level.first(where: { $0.path == path && !$0.isSeparator }), let children = next.children else { return nil }
            found = next
            level = children
        }
        return found
    }

    var body: some View {
        Group {
            if let bundleID = model.focusedBundleID {
                content(bundleID: bundleID)
            } else {
                Text("No Mac app in focus").type(.body, .inkSoft).padding(.vertical, 40).frame(maxWidth: .infinity)
            }
        }
        .task(id: model.focusedBundleID) {
            opened = []
            await load()
        }
        .onChange(of: model.connection?.menuRevision) { _, _ in refresh() }
    }

    @ViewBuilder
    private func content(bundleID: String) -> some View {
        if entries.isEmpty {
            if isLoading {
                Spinner(size: 32).foregroundStyle(Paint.accent.color).padding(.vertical, 60).frame(maxWidth: .infinity)
            } else {
                EmptyState("No menu available", icon: .menu, message: permissionHint) { EmptyView() }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("menu-empty")
            }
        } else {
            let shown = current
            let slide: AnyTransition = reduceMotion ? .opacity : .asymmetric(
                insertion: .move(edge: goesBack ? .leading : .trailing).combined(with: .opacity), removal: .opacity)
            VStack(alignment: .leading, spacing: 12) {
                if let shown {
                    Button { go { opened.removeLast() } } label: {
                        HStack(spacing: 8) {
                            IconView(.chevronLeft, size: 20).frame(width: Metrics.hit, height: Metrics.hit).background(Paint.raised.color, in: Circle())
                            Text(verbatim: shown.title).type(.heading).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .foregroundStyle(Paint.ink.color)
                        .frame(minHeight: Metrics.hit)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("menu-back")
                }
                MenuLevel(entries: shown?.children ?? entries, open: { entry in go(back: false) { opened.append(entry.path) } }) { entry in
                    model.pressMenu(bundleID: bundleID, path: entry.path)
                    close()
                }
                .id(shown?.path ?? [])
                .transition(slide)
            }
        }
    }

    private func go(back: Bool = true, _ change: () -> Void) {
        goesBack = back
        withAnimation(Motion.when(reduceMotion, Motion.surface), change)
    }

    /// The usual reason for no menu: the helper may not read this Mac app's menus until Accessibility is allowed on the Mac.
    private var permissionHint: Text? {
        guard let connection = model.connection else { return nil }
        let hints = RemoteWindowOverlay.permissionHints(connection.helper)
        return hints.isEmpty ? nil : Text(verbatim: hints.joined(separator: "\n"))
    }

    private func refresh() {
        guard let bundleID = model.focusedBundleID, let connection = model.connection else { return }
        let fresh = connection.menuEntries(bundleID: bundleID)
        if !fresh.isEmpty { show(fresh) }
    }

    private func show(_ fresh: [RemoteMenuEntry]) {
        entries = fresh
        isLoading = false
        if current == nil { opened = [] }
    }

    private func load() async {
        guard let bundleID = model.focusedBundleID, let connection = model.connection else { isLoading = false; return }
        entries = connection.menuEntries(bundleID: bundleID)
        isLoading = entries.isEmpty
        // Ask, wait for the answer, ask again: the first request is lost when the link is still coming up.
        for _ in 0..<4 where !Task.isCancelled {
            connection.requestMenu(bundleID: bundleID, force: true)
            for _ in 0..<30 where !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                let fresh = connection.menuEntries(bundleID: bundleID)
                if !fresh.isEmpty { show(fresh); return }
            }
        }
        isLoading = false
    }
}

/// One level of a Mac menu: separators split it into groups, a submenu opens the next level, a leaf runs on the Mac.
@available(iOS 26, *)
private struct MenuLevel: View {
    let entries: [RemoteMenuEntry]
    let open: (RemoteMenuEntry) -> Void
    let press: (RemoteMenuEntry) -> Void

    private var groups: [[RemoteMenuEntry]] {
        var groups: [[RemoteMenuEntry]] = [[]]
        for entry in entries {
            if entry.isSeparator {
                if !(groups.last?.isEmpty ?? true) { groups.append([]) }
            } else {
                groups[groups.count - 1].append(entry)
            }
        }
        return groups.filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(spacing: 12) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                Panel { ForEach(group) { entry in row(entry) } }
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: RemoteMenuEntry) -> some View {
        let title = entry.title.isEmpty ? " " : entry.title
        if entry.children != nil {
            ItemRow(title, action: { open(entry) }) { IconView(.chevronRight, size: 18).foregroundStyle(Paint.inkSoft.color) }
                .disabled(!entry.enabled)
        } else {
            ItemRow(title, action: { press(entry) }) {
                if entry.checked { IconView(.check, size: 18, isBold: true).foregroundStyle(Paint.accent.color) }
                if let shortcut = entry.shortcut, shortcut.input.count == 1 {
                    Text(verbatim: Self.describe(shortcut)).type(.body, entry.enabled ? .inkSoft : .inkFaint)
                }
            }
            .disabled(!entry.enabled)
            .accessibilityAddTraits(entry.checked ? .isSelected : [])
            .accessibilityIdentifier("menu-item-" + entry.path.map(String.init).joined(separator: "."))
        }
    }

    private static func describe(_ shortcut: MenuShortcut) -> String {
        var text = ""
        if shortcut.modifiers.contains(.control) { text += "⌃" }
        if shortcut.modifiers.contains(.option) { text += "⌥" }
        if shortcut.modifiers.contains(.shift) { text += "⇧" }
        if shortcut.modifiers.contains(.command) { text += "⌘" }
        return text + shortcut.input.uppercased()
    }
}
