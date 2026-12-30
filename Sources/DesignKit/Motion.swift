import SwiftUI

/// How things move: short, with a reason, never in the way. Reduce Motion turns every movement into a short fade.
public enum Motion {
    /// A control under a finger or a pointer.
    public static let press = Animation.easeOut(duration: 0.10)
    /// A state changes: a switch, a segment, a selection.
    public static let change = Animation.easeInOut(duration: 0.17)
    /// A surface comes or goes.
    public static let surface = Animation.spring(duration: 0.26, bounce: 0.06)
    /// Something is welcomed: a new computer, a toast.
    public static let delight = Animation.spring(duration: 0.32, bounce: 0.16)
    public static let fade = Animation.easeOut(duration: 0.15)

    /// One press cycle, including the return to rest.
    static func iconCycle(reduce: Bool) -> LinearKeyframe<Double> {
        LinearKeyframe(1, duration: reduce ? 0.15 : 0.32, timingCurve: reduce ? .easeOut : .easeInOut)
    }

    public static func when(_ reduce: Bool, _ animation: Animation) -> Animation { reduce ? fade : animation }
}

/// Rows and cards rise into place one after the other when a screen appears.
private struct Arrival: ViewModifier {
    let index: Int
    @State private var isHere = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(isHere ? 1 : 0)
            .offset(y: isHere || reduceMotion ? 0 : 8)
            .onAppear {
                // The tenth row does not wait for nine others.
                withAnimation(Motion.when(reduceMotion, Motion.surface).delay(reduceMotion ? 0 : Double(min(index, 7)) * 0.035)) { isHere = true }
            }
    }
}

/// A short sideways shake: "no".
private struct Shake: GeometryEffect {
    var turns: CGFloat
    var animatableData: CGFloat {
        get { turns }
        set { turns = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 7 * sin(turns * .pi * 6), y: 0))
    }
}

private struct ShakeOnChange<Value: Equatable>: ViewModifier {
    let value: Value
    let shakes: (Value) -> Bool
    @State private var turns: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .modifier(Shake(turns: turns))
            .onChange(of: value) { _, new in
                guard shakes(new), !reduceMotion else { return }
                withAnimation(.easeOut(duration: 0.42)) { turns += 1 }
            }
    }
}

public extension View {
    func arrives(_ index: Int = 0) -> some View { modifier(Arrival(index: index)) }
    /// Shakes when `value` changes to something `shakes` says is an error.
    func shakes<Value: Equatable>(on value: Value, when shakes: @escaping (Value) -> Bool) -> some View {
        modifier(ShakeOnChange(value: value, shakes: shakes))
    }
}

/// A dot for a state. It pulses only while something is under way (reconnecting), and not under Reduce Motion.
public struct LiveDot: View {
    private let paint: Paint
    private let isPulsing: Bool
    private let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ paint: Paint, isPulsing: Bool = false, size: CGFloat = 8) {
        self.paint = paint
        self.isPulsing = isPulsing
        self.size = size
    }

    public var body: some View {
        Circle().fill(paint.dot.color).frame(width: size, height: size)
            .background {
                if isPulsing, !reduceMotion {
                    Circle().stroke(paint.dot.color, lineWidth: 1.5)
                        .phaseAnimator([0, 1, 2]) { ring, phase in
                            ring.scaleEffect(phase == 1 ? 2.4 : 1).opacity(phase == 0 ? 0.7 : 0)
                        } animation: { $0 == 1 ? .easeOut(duration: 1.3) : .linear(duration: $0 == 2 ? 0.01 : 1.1) }
                }
            }
            .accessibilityHidden(true)
    }
}

/// Waiting: three quarters of a ring with a bead running ahead of it, like a star going round the orb.
public struct Spinner: View {
    private let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(size: CGFloat = 20) { self.size = size }

    public var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let turn = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1) / 1.1
            ZStack {
                Circle().trim(from: 0, to: 0.62)
                    .stroke(style: StrokeStyle(lineWidth: max(1.5, size * 0.09), lineCap: .round))
                    .opacity(0.55)
                Circle().frame(width: size * 0.2).offset(y: -size / 2).rotationEffect(.degrees(262))
            }
            .rotationEffect(.degrees(turn * 360))
        }
        .frame(width: size, height: size)
        .accessibilityLabel(Text(verbatim: ""))
        .accessibilityAddTraits(.updatesFrequently)
    }
}

#if os(iOS)
/// Haptics. The styles of this package add them; a control with its own touch handling calls these.
@MainActor
public enum Haptics {
    public static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.8) }
    public static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    public static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    public static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}
#endif

extension View {
    /// A light tap at the moment a control goes down.
    @ViewBuilder func pressHaptic(_ isPressed: Bool) -> some View {
        #if os(iOS)
        sensoryFeedback(.impact(weight: .light, intensity: 0.8), trigger: isPressed) { _, pressed in pressed }
        #else
        self
        #endif
    }

    @ViewBuilder func selectionHaptic<V: Equatable>(_ value: V) -> some View {
        #if os(iOS)
        sensoryFeedback(.selection, trigger: value)
        #else
        self
        #endif
    }
}
