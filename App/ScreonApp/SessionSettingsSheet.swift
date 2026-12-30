import DesignKit
import InputKit
import MotionKit
import RemoteDisplay
import SessionKit
import SwiftUI

/// The options of a Screen Sharing session, in four parts, and the way out.
struct SessionSettingsView: View {
    let controller: SessionController
    /// A narrow window has no room for the sidebar.
    let hasSidebar: Bool
    var onOpenConsoleSettings: (() -> Void)?
    let onClose: () -> Void

    private enum Part: Hashable { case control, picture, gestures, clipboard }
    @State private var part = Part.control
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 20) {
            Segments($part, parts)
            Group {
                switch part {
                case .control: control
                case .picture: picture
                case .gestures: gestures
                case .clipboard: clipboard
                }
            }
            .transition(.opacity)
            Button { onClose(); controller.disconnect() } label: { Text("Disconnect") }
                .buttonStyle(ActionStyle(.danger, isWide: true))
        }
        .animation(Motion.when(reduceMotion, Motion.surface), value: part)
    }

    /// Gestures of a Mac and of a Pencil: a computer without either has none to set.
    private var parts: [Option<Part>] {
        var parts = [Option(Part.control, "Control"), Option(.picture, "Picture")]
        if controller.isAppleServer || controller.deviceProfile.supportsPencil || hasSidebar { parts.append(Option(.gestures, "Gestures")) }
        return parts + [Option(.clipboard, "Clipboard")]
    }

    private var control: some View {
        Panel {
            if controller.supportsMicrophone {
                SwitchRow("Microphone", icon: .microphone, isOn: Binding(get: { controller.microphone.isActive }, set: { controller.setMicrophone($0) }))
                if case .failed(let message) = controller.microphone.state { Banner(Text(verbatim: message), icon: .alert, paint: .warning) }
            }
            ChoiceRow(
                "Mode", icon: .pointerClick, selection: Binding(get: { controller.isViewOnly }, set: { controller.setViewOnly($0) }),
                options: [Option(false, "Take control", icon: .pointerClick), Option(true, "View only", icon: .eye)])
            ChoiceRow(
                "Touch style", icon: .touch, selection: Binding(get: { controller.touchMode }, set: { controller.setTouchMode($0) }),
                options: [Option(.directTouch, "Direct touch", icon: .touch), Option(.trackpad, "Trackpad", icon: .trackpad)]
                    + (controller.supportsAirPointer ? [Option(.air, "Air pointer", icon: .airPointer)] : []))
            if controller.touchMode == .air {
                ChoiceRow(
                    "Pointer speed", icon: .speed, selection: Binding(get: { controller.airSpeed }, set: { controller.setAirSpeed($0) }),
                    options: [Option(.slow, "Slow"), Option(.normal, "Normal"), Option(.fast, "Fast")])
            }
            if controller.touchMode.isRelative {
                SwitchRow("Tap, then drag", icon: .tapDrag, isOn: Binding(get: { controller.tapToDrag }, set: { controller.setTapToDrag($0) }))
            }
            SwitchRow(
                "Follow the pointer", icon: .follow,
                isOn: Binding(get: { controller.followsPointerAtEdges }, set: { controller.setFollowsPointerAtEdges($0) }))
            if hasSidebar {
                ChoiceRow(
                    "Sidebar", icon: .sidebarLeft, selection: Binding(get: { controller.sidebarPosition }, set: { controller.setSidebarPosition($0) }),
                    options: [
                        Option(.leading, "Left", icon: .sidebarLeft), Option(.trailing, "Right", icon: .sidebarRight), Option(.hidden, "Hidden", icon: .sidebarOff),
                    ])
            }
            if !controller.isViewOnly {
                SwitchRow(
                    "Console mode", icon: .gamepad,
                    isOn: Binding(get: { controller.console.isConsoleModeActive }, set: { controller.console.setConsoleModeActive($0) }))
                if let onOpenConsoleSettings {
                    ActionRow("Console settings", icon: .sliders, action: onOpenConsoleSettings)
                }
            }
        }
    }

    private var picture: some View {
        Panel {
            ChoiceRow(
                "Display", icon: .screen, selection: Binding(get: { controller.displayMode }, set: { controller.setDisplayMode($0) }),
                options: [
                    Option(.fit, "Fit to screen", icon: .fit), Option(.fill, "Fill screen", icon: .fill), Option(.native, "Actual size", icon: .actualSize),
                    Option(.device, "Match device resolution", icon: .matchDevice),
                ])
            ChoiceRow(
                "Picture quality", icon: .quality, selection: Binding(get: { controller.qualityMode }, set: { controller.setQualityMode($0) }),
                options: [
                    Option(.adaptive, "Automatic", icon: .quality), Option(.bestQuality, "Best quality", icon: .sharp),
                    Option(.bestPerformance, "Best performance", icon: .speed),
                ])
            SwitchRow("Show Mac pointer", icon: .pointer, isOn: Binding(get: { controller.isRemoteCursorVisible }, set: { controller.setRemoteCursorVisible($0) }))
            // In Best performance the Mac draws its own cursor.
            if controller.isRemoteCursorVisible, controller.drawsCursorLocally {
                ChoiceRow(
                    "Pointer style", icon: .sliders, selection: Binding(get: { controller.cursorStyle }, set: { controller.setCursorStyle($0) }),
                    options: CursorStyle.allCases.map { Option($0, $0.title) })
            }
            SwitchRow("Statistics", icon: .gauge, isOn: Binding(get: { controller.isStatsVisible }, set: { controller.setStatsVisible($0) }))
        }
    }

    private var gestures: some View {
        Panel {
            // Only a Mac understands these two.
            if controller.isAppleServer {
                SwitchRow("Smooth scrolling", icon: .scroll, isOn: Binding(get: { controller.smoothScroll }, set: { controller.setSmoothScroll($0) }))
                ChoiceRow(
                    "Pinch and rotate", icon: .pinch, selection: Binding(get: { controller.pinchSendsToMac }, set: { controller.setPinchSendsToMac($0) }),
                    options: [Option(false, "Zoom here"), Option(true, "Send to Mac")])
            }
            if hasSidebar || controller.deviceProfile.supportsPencil {
                SwitchRow(
                    "Three-finger swipes", icon: .spaces,
                    isOn: Binding(get: { controller.threeFingerSwipes }, set: { controller.setThreeFingerSwipes($0) }))
            }
            if controller.deviceProfile.supportsPencil {
                ChoiceRow(
                    "Pencil double tap", icon: .stylus,
                    selection: Binding(get: { controller.pencilDoubleTapAction }, set: { controller.setPencilDoubleTapAction($0) }),
                    options: [
                        Option(.secondaryClick, "Right-click", icon: .pointerClick), Option(.toggleKeyboard, "Show/hide keyboard", icon: .keyboard),
                        Option(.nothing, "Do nothing", icon: .close),
                    ])
                SwitchRow(
                    "Fingers only scroll", icon: .touch,
                    isOn: Binding(get: { controller.fingersOnlyScrollWithPencil }, set: { controller.setFingersOnlyScrollWithPencil($0) }))
            }
        }
    }

    private var clipboard: some View {
        Panel {
            ChoiceRow(
                "Sync", icon: .clipboard, selection: Binding(get: { controller.clipboard.mode }, set: { controller.clipboard.mode = $0 }),
                options: [Option(.manual, "Manual"), Option(.shared, "Automatic")])
            ActionRow("Get clipboard from Mac", icon: .download) {
                controller.clipboard.requestFromMac()
                onClose()
            }
        }
    }
}
