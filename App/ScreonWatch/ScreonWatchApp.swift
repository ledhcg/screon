import SwiftUI

@main
struct ScreonWatchApp: App {
    @State private var pointer = WatchPointer()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            PointerView(pointer: pointer)
                .onAppear { pointer.activate() }
                .onChange(of: phase, initial: true) { pointer.setVisible(phase == .active) }
        }
    }
}

/// One large surface: tap to click, hold to drag, turn the crown to scroll.
///
/// The Watch uses the system's text styles: `DesignKit` is built for touch and pointer screens and does not run here.
private struct PointerView: View {
    let pointer: WatchPointer
    @State private var crown = 0.0
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(.white.opacity(pointer.isDragging ? 0.32 : 0.14))
                .overlay { Text(state).font(.headline).multilineTextAlignment(.center).padding(8) }
                .contentShape(.rect)
                .onTapGesture { pointer.click() }
                .onLongPressGesture(minimumDuration: 0.4) { pointer.toggleDrag() }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { pointer.click() }
                .accessibilityAction(named: Text("Right-click")) { pointer.secondaryClick() }
            if pointer.isLinked {
                Button(pointer.isPaused ? "Resume" : "Pause") { pointer.togglePause() }
            }
        }
        .focusable()
        .focused($isFocused)
        .digitalCrownRotation($crown, from: -1_000_000, through: 1_000_000, sensitivity: .medium, isContinuous: true, isHapticFeedbackEnabled: false)
        .onChange(of: crown) { old, new in pointer.scroll((old - new) * 12) }
        .onAppear { isFocused = true }
    }

    private var state: LocalizedStringKey {
        if !pointer.isLinked { return "Open your Mac in Screon on your iPhone" }
        if pointer.isPaused { return "Paused" }
        if pointer.isDragging { return "Dragging" }
        return pointer.isResting ? "Raise your arm" : "Click"
    }
}
