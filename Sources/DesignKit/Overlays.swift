import SwiftUI

// MARK: - Menu

public struct MenuItem: Identifiable {
    public let id = UUID()
    let title: LocalizedStringKey, icon: Icon?, isSelected: Bool?, isDanger: Bool, isEnabled: Bool, identifier: String?
    let action: @MainActor () -> Void

    /// - Parameter isSelected: for one of several choices; nil for something to do.
    public init(
        _ title: LocalizedStringKey, icon: Icon? = nil, isSelected: Bool? = nil, isDanger: Bool = false, isEnabled: Bool = true, identifier: String? = nil,
        action: @escaping @MainActor () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.isSelected = isSelected
        self.isDanger = isDanger
        self.isEnabled = isEnabled
        self.identifier = identifier
        self.action = action
    }
}

/// What floats over a whole screen: the open menu and the last toast. One per screen (`hostsOverlays`).
@MainActor @Observable
public final class Overlays {
    struct OpenMenu {
        let id = UUID()
        let items: [MenuItem]
        let anchor: CGRect
    }

    struct Toast: Equatable {
        let id = UUID()
        let text: String, icon: Icon, paint: Paint
    }

    var menu: OpenMenu?
    var toast: Toast?

    public init() {}

    /// Says something for a few seconds.
    public func say(_ text: String, icon: Icon = .check, paint: Paint = .success) { toast = Toast(text: text, icon: icon, paint: paint) }

    public var isMenuOpen: Bool { menu != nil }
}

public extension EnvironmentValues {
    @Entry var overlays: Overlays?
}

private let overlaySpace = "screon.overlays"

/// A button that opens a menu grown from it.
public struct MenuButton<Label: View>: View {
    private let items: [MenuItem]
    private let label: Label
    @State private var frame = CGRect.zero
    @Environment(\.overlays) private var overlays
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(items: [MenuItem], @ViewBuilder label: () -> Label) {
        self.items = items
        self.label = label()
    }

    public var body: some View {
        Button {
            withAnimation(Motion.when(reduceMotion, Motion.surface)) { overlays?.menu = .init(items: items, anchor: frame) }
        } label: { label }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(overlaySpace)) } action: { frame = $0 }
    }
}

/// Escape does something, without a button to see.
struct EscapeKey: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Color.clear }.buttonStyle(PlainPress()).keyboardShortcut(.cancelAction).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}

private struct MenuCard: View {
    let menu: Overlays.OpenMenu
    let limit: CGFloat
    let close: () -> Void
    @State private var contentHeight: CGFloat = 0
    @AccessibilityFocusState private var isRead: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(menu.items.enumerated()), id: \.element.id) { index, item in
                    Button {
                        close()
                        item.action()
                    } label: {
                        HStack(spacing: 12) {
                            if let icon = item.icon { IconView(icon, size: 20).frame(minWidth: 24) }
                            Text(item.title).font(TypeStyle.body.font).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                            if item.isSelected == true { IconView(.check, size: 18, isBold: true).foregroundStyle(Paint.accent.color) }
                        }
                        .foregroundStyle((!item.isEnabled ? Paint.inkFaint : item.isDanger ? .danger : .ink).color)
                        .padding(.horizontal, 14)
                        .frame(minHeight: max(Metrics.hit, Metrics.row - 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPress())
                    .disabled(!item.isEnabled)
                    .accessibilityAddTraits(item.isSelected == true ? .isSelected : [])
                    .modifier(Identified(identifier: item.identifier))
                    .modifier(FirstFocus(isFirst: index == 0, focus: $isRead))
                    if item.id != menu.items.last?.id { Rectangle().fill(Paint.line.color).frame(height: 1).padding(.leading, 14) }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: contentHeight > 0 ? min(contentHeight, limit) : limit)
        .clipShape(.rounded(Metrics.Radius.card))
        .floating()
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        .onAppear { isRead = true }
    }
}

private struct Identified: ViewModifier {
    let identifier: String?

    @ViewBuilder func body(content: Content) -> some View {
        if let identifier { content.accessibilityIdentifier(identifier) } else { content }
    }
}

private struct FirstFocus: ViewModifier {
    let isFirst: Bool
    let focus: AccessibilityFocusState<Bool>.Binding

    @ViewBuilder func body(content: Content) -> some View {
        if isFirst { content.accessibilityFocused(focus) } else { content }
    }
}

private struct OverlayHost: ViewModifier {
    @State private var overlays = Overlays()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .environment(\.overlays, overlays)
            .overlay { menu }
            .overlay(alignment: .top) { toast }
            .coordinateSpace(.named(overlaySpace))
    }

    @ViewBuilder private var menu: some View {
        GeometryReader { proxy in
            if let menu = overlays.menu {
                let width = min(320, max(220, proxy.size.width - 32)), margin: CGFloat = 8
                let above = menu.anchor.minY - margin * 2, below = proxy.size.height - menu.anchor.maxY - margin * 2
                let opensDown = below >= min(360, CGFloat(menu.items.count) * Metrics.row) || below >= above
                let x = min(max(16, menu.anchor.maxX - width), proxy.size.width - width - 16)
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.18).ignoresSafeArea().contentShape(Rectangle()).onTapGesture(perform: close).accessibilityHidden(true)
                    EscapeKey(action: close)
                    MenuCard(menu: menu, limit: max(120, opensDown ? below : above), close: close)
                        .frame(width: width)
                        .frame(maxHeight: .infinity, alignment: opensDown ? .top : .bottom)
                        .padding(.top, opensDown ? max(margin, menu.anchor.maxY + margin) : 0)
                        .padding(.bottom, opensDown ? 0 : max(margin, proxy.size.height - menu.anchor.minY + margin))
                        .offset(x: x)
                        .transition(reduceMotion ? .opacity : .scale(
                            scale: 0.6, anchor: UnitPoint(x: (menu.anchor.midX) / max(1, proxy.size.width), y: opensDown ? menu.anchor.maxY / max(1, proxy.size.height) : menu.anchor.minY / max(1, proxy.size.height))
                        ).combined(with: .opacity))
                        .id(menu.id)
                }
                .transition(.opacity)
            }
        }
        .allowsHitTesting(overlays.menu != nil)
    }

    private func close() { withAnimation(Motion.when(reduceMotion, Motion.change)) { overlays.menu = nil } }

    @ViewBuilder private var toast: some View {
        ZStack {
            if let toast = overlays.toast {
                HStack(spacing: 10) {
                    DrawnIcon(toast.icon, size: 20).foregroundStyle(toast.paint.color)
                    Text(verbatim: toast.text).type(.caption).fontWeight(.medium)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .floating(Metrics.Radius.control + 4)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                .id(toast.id)
                .onTapGesture { overlays.toast = nil }
                .accessibilityAddTraits(.isStaticText)
                .task(id: toast.id) {
                    AccessibilityNotification.Announcement(toast.text).post()
                    try? await Task.sleep(for: .seconds(3.2))
                    if !Task.isCancelled, overlays.toast?.id == toast.id { overlays.toast = nil }
                }
            }
        }
        .animation(Motion.when(reduceMotion, Motion.delight), value: overlays.toast)
    }
}

// MARK: - Sheet

/// A sheet: from the bottom of a phone, in the middle of anything wider. Drag it down, tap beside it or press Escape to close it.
private struct SheetLayer<Sheet: View>: ViewModifier {
    @Binding var isPresented: Bool
    let title: Text?
    let canDismiss: Bool
    let onDismiss: () -> Void
    @ViewBuilder let sheet: () -> Sheet

    @State private var pull: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var headerHeight: CGFloat = 72
    @State private var openedAt = ContinuousClock.now
    @Environment(\.overlays) private var overlays
    @Environment(\.colorScheme) private var colorScheme
    private var scrim: Double { colorScheme == .dark ? 0.52 : 0.24 }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var isRead: Bool

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(isPresented)
            .overlay {
                GeometryReader { proxy in
                    let isPhone = proxy.size.width < 600
                    ZStack(alignment: isPhone ? .bottom : .center) {
                        if isPresented {
                            Color.black.opacity(scrim).ignoresSafeArea().contentShape(Rectangle())
                                .onTapGesture {
                                    // A quick second touch meant for the sheet lands here while the sheet is still on its way.
                                    if canDismiss, ContinuousClock.now - openedAt > .seconds(0.45) { close() }
                                }
                                .accessibilityHidden(true)
                                .transition(.opacity)
                            card(isPhone: isPhone, room: proxy.size)
                                .transition(reduceMotion ? .opacity : isPhone ? .move(edge: .bottom) : .scale(scale: 0.94).combined(with: .opacity))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .allowsHitTesting(isPresented)
                .animation(Motion.when(reduceMotion, Motion.surface), value: isPresented)
            }
            .onChange(of: isPresented) { _, shown in
                pull = 0
                if shown { (isRead, openedAt) = (true, .now) } else { onDismiss() }
            }
    }

    private func close() { isPresented = false }

    private var isUnderMenu: Bool { overlays?.isMenuOpen == true }

    private func card(isPhone: Bool, room: CGSize) -> some View {
        let radius = Metrics.Radius.sheet, height = room.height * (isPhone ? 0.92 : 0.86)
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: radius, bottomLeadingRadius: isPhone ? 0 : radius, bottomTrailingRadius: isPhone ? 0 : radius, topTrailingRadius: radius,
            style: .continuous
        )
        return VStack(spacing: 0) {
            VStack(spacing: 0) {
                if isPhone { Capsule().fill(Paint.edge.color).frame(width: 38, height: 5).padding(.top, 9).opacity(canDismiss ? 1 : 0) }
                HStack {
                    if let title { title.type(.title).accessibilityAddTraits(.isHeader).accessibilityFocused($isRead).frame(maxWidth: .infinity, alignment: .leading) } else { Spacer() }
                    if canDismiss {
                        Button(action: close) { IconView(.close, size: 18, isBold: true) }
                            .buttonStyle(RoundStyle(size: Metrics.hit - 8))
                            .keyboardShortcut(.cancelAction)
                            .accessibilityLabel(Text("Close"))
                            .accessibilityIdentifier("sheet-close")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, isPhone ? 10 : 18)
                .padding(.bottom, 12)
            }
            .contentShape(Rectangle())
            .gesture(drag, isEnabled: isPhone && canDismiss)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            ScrollView {
                sheet()
                    .environment(\.isOnSheet, true)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                    .frame(maxWidth: .infinity)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .frame(height: min(contentHeight, max(0, height - headerHeight)))
        }
        .frame(maxWidth: isPhone ? .infinity : 520)
        .background { shape.fill(Paint.sheet.color).ignoresSafeArea(.container, edges: isPhone ? .bottom : []) }
        .overlay { shape.stroke(Paint.rim.color, lineWidth: 1).ignoresSafeArea(.container, edges: isPhone ? .bottom : []).allowsHitTesting(false) }
        .offset(y: max(0, pull))
        .accessibilityElement(children: .contain)
        // A menu opened from the sheet lies above it: while it is open, it is what VoiceOver has to reach.
        .accessibilityAddTraits(isUnderMenu ? [] : .isModal)
        .accessibilityHidden(isUnderMenu)
        .accessibilityAction(.escape) { if canDismiss { close() } }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { pull = $0.translation.height > 0 ? $0.translation.height : $0.translation.height / 8 }
            .onEnded { value in
                if value.translation.height > 120 || value.predictedEndTranslation.height > 320 {
                    close()
                } else {
                    withAnimation(Motion.when(reduceMotion, Motion.surface)) { pull = 0 }
                }
            }
    }
}

/// A sheet about something. What it is about stays while the sheet leaves, so its content does not vanish first.
private struct ItemSheetLayer<Item: Identifiable, Sheet: View>: ViewModifier {
    @Binding var item: Item?
    let title: (Item) -> Text?
    let canDismiss: Bool
    let onDismiss: () -> Void
    @ViewBuilder let sheet: (Item) -> Sheet
    @State private var shown: Item?

    func body(content: Content) -> some View {
        let current = item ?? shown
        content
            .modifier(SheetLayer(
                isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }), title: current.flatMap(title), canDismiss: canDismiss, onDismiss: onDismiss
            ) { if let current { sheet(current).id(current.id) } })
            .onChange(of: item?.id) { if let item { shown = item } }
    }
}

// MARK: - Dialog

public struct DialogAction: Identifiable {
    public let id = UUID()
    let title: LocalizedStringKey, kind: ActionStyle.Kind
    let action: @MainActor () -> Void

    public init(_ title: LocalizedStringKey, _ kind: ActionStyle.Kind = .primary, action: @escaping @MainActor () -> Void = {}) {
        self.title = title
        self.kind = kind
        self.action = action
    }
}

private struct DialogLayer: ViewModifier {
    @Binding var isPresented: Bool
    let icon: Icon, paint: Paint, title: Text, message: Text?
    let actions: [DialogAction]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    private var scrim: Double { colorScheme == .dark ? 0.52 : 0.24 }
    @AccessibilityFocusState private var isRead: Bool

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(isPresented)
            .overlay {
                ZStack {
                    if isPresented {
                        Color.black.opacity(scrim).ignoresSafeArea().contentShape(Rectangle()).accessibilityHidden(true).transition(.opacity)
                        EscapeKey { isPresented = false }
                        VStack(spacing: 12) {
                            DrawnIcon(icon, size: 30).foregroundStyle(paint.color)
                                .frame(width: 60, height: 60)
                                .background(Paint.raised.color, in: .rounded(19))
                            title.type(.title).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader).accessibilityFocused($isRead)
                            message?.type(.body, .inkSoft).multilineTextAlignment(.center)
                            VStack(spacing: 8) {
                                ForEach(actions) { item in
                                    Button {
                                        isPresented = false
                                        item.action()
                                    } label: { Text(item.title) }
                                        .buttonStyle(ActionStyle(item.kind, isWide: true))
                                }
                            }
                            .padding(.top, 8)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(22)
                        .frame(maxWidth: 360)
                        .floating(Metrics.Radius.sheet)
                        .padding(20)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
                        .accessibilityElement(children: .contain)
                        .accessibilityAddTraits(.isModal)
                        .accessibilityIdentifier("dialog")
                        .onAppear { isRead = true }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(isPresented)
                .animation(Motion.when(reduceMotion, Motion.delight), value: isPresented)
            }
    }
}

public extension View {
    /// Room for menus and toasts. Once per screen, outside its sheets and dialogs.
    func hostsOverlays() -> some View { modifier(OverlayHost()) }

    /// - Parameter canDismiss: false while something must not be interrupted.
    func panel<Content: View>(
        isPresented: Binding<Bool>, title: Text? = nil, canDismiss: Bool = true, onDismiss: @escaping () -> Void = {},
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        modifier(SheetLayer(isPresented: isPresented, title: title, canDismiss: canDismiss, onDismiss: onDismiss, sheet: content))
    }

    func panel<Item: Identifiable, Content: View>(
        item: Binding<Item?>, title: @escaping (Item) -> Text?, canDismiss: Bool = true, onDismiss: @escaping () -> Void = {},
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        modifier(ItemSheetLayer(item: item, title: title, canDismiss: canDismiss, onDismiss: onDismiss, sheet: content))
    }

    /// A question that has to be answered.
    func dialog(
        isPresented: Binding<Bool>, icon: Icon, paint: Paint = .ink, title: Text, message: Text? = nil, actions: [DialogAction]
    ) -> some View {
        modifier(DialogLayer(isPresented: isPresented, icon: icon, paint: paint, title: title, message: message, actions: actions))
    }
}
