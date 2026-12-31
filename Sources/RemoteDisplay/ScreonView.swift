#if canImport(UIKit)
import InputKit
import MetalKit
import MotionKit
import RFBKit
import UIKit

@MainActor
public protocol ScreonViewDelegate: AnyObject {
    func screonView(_ view: ScreonView, didChangeGeometry geometry: ViewportGeometry)
}

/// View that shows the Mac screen using Metal and captures the user's input: touch, hardware keyboard, on-screen keyboard.
///
/// - Display: pinch to zoom, drag to see the off-screen part when zoomed in.
/// - Input: touch gestures are converted to mouse events by `InputKit.TouchMapper`, keys are converted to keysyms by `KeyboardState`.
/// Everything the user does leaves as protocol-neutral `InputIntent`s through `onIntents`; the owner encodes them for its protocol
/// (`RFBInputEncoder` for Screen Sharing) and sends them.
@MainActor
public final class ScreonView: MTKView, MTKViewDelegate, UIGestureRecognizerDelegate, UIKeyInput {
    public weak var geometryDelegate: ScreonViewDelegate?

    /// Receives every pointer, scroll, gesture and key intent to send to the Mac, in order.
    public var onIntents: (([InputIntent]) -> Void)?

    public private(set) var geometry = ViewportGeometry(remoteSize: .zero, viewSize: .zero)
    private var renderer: FramebufferRenderer?
    private var touchMapper = TouchMapper()
    private var keyboard = KeyboardState()
    /// Key repeat while held: iPadOS does not resend `pressesBegan` for a held key, so the view repeats it itself (see `KeyboardState.repeating`).
    private var repeatTask: Task<Void, Never>?
    private var scheduledRepeat: RepeatingKey?

    /// How gestures are interpreted. Change `mode` to switch between direct touch, trackpad and air pointer.
    public var touchPolicy: TouchPolicy {
        get { touchMapper.policy }
        set {
            let old = touchMapper.policy.mode
            touchMapper.policy = newValue
            if newValue.mode != old { updateAirPointer() }
        }
    }

    /// Mode for placing the Mac screen on the device. Native pixels need the number of pixels per point of the **screen currently showing the view**, so
    /// it is recomputed when the view enters a window (which may be an external display with a different scale).
    public var displayMode: DisplayMode = .default {
        didSet { if oldValue != displayMode { applyDisplayMode() } }
    }

    private func applyDisplayMode() {
        let screenScale = traitCollection.displayScale > 0 ? traitCollection.displayScale : contentScaleFactor
        preferredScaleMode = displayMode.scaleMode(screenScale: Double(screenScale))
    }

    public var preferredScaleMode: ViewportGeometry.ScaleMode = .fit {
        didSet {
            geometry.scaleMode = preferredScaleMode
            geometry.reset()
            geometryChanged()
        }
    }

    /// Whether the on-screen keyboard is shown or hidden. A hardware keyboard always works; hiding the on-screen keyboard only removes what is displayed.
    public var isSoftwareKeyboardVisible = false {
        didSet {
            guard oldValue != isSoftwareKeyboardVisible else { return }
            if !isFirstResponder { _ = becomeFirstResponder() }
            reloadInputViews()
        }
    }

    // MARK: - Initialization

    private var pinchRecognizer: UIPinchGestureRecognizer!
    private var twoFingerPanRecognizer: UIPanGestureRecognizer!
    private var threeFingerPanRecognizer: UIPanGestureRecognizer!
    private var threeFingerSwipe = ThreeFingerSwipe()
    private let emptyInputView = UIView(frame: .zero) // set as `inputView` to hide the on-screen keyboard while still receiving hardware keys

    /// Three-finger swipes send macOS Mission Control / App Windows / Spaces shortcuts.
    public var threeFingerSwipesEnabled = false

    public override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device ?? MTLCreateSystemDefaultDevice())
        commonInit()
    }

    public required init(coder: NSCoder) {
        super.init(coder: coder)
        device = device ?? MTLCreateSystemDefaultDevice()
        commonInit()
    }

    private func commonInit() {
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        // Draw on the display tick with the view's own `CADisplayLink` (see `requestFrame`), only when there is work: several updates arriving
        // within one tick are merged into one draw, frame spacing is more even, and when idle nothing is drawn (saves battery).
        enableSetNeedsDisplay = false
        isPaused = true
        delegate = self
        isMultipleTouchEnabled = true
        backgroundColor = .black
        // When this window's scene becomes active again (from background, a system dialog, a menu...), take keyboard focus back, otherwise the
        // hardware keyboard stops arriving. Per scene, not per app: another window of the app activating must not move focus here.
        NotificationCenter.default.addObserver(
            self, selector: #selector(sceneDidActivate(_:)), name: UIScene.didActivateNotification, object: nil
        )

        // A single accessibility element that allows direct interaction (VoiceOver does not intercept touch gestures).
        isAccessibilityElement = true
        accessibilityIdentifier = "screon"
        accessibilityLabel = tr("Remote screen")
        accessibilityTraits = .allowsDirectInteraction

        if let device {
            renderer = try? FramebufferRenderer(device: device, colorPixelFormat: colorPixelFormat)
            setCursor(.defaultArrow) // used temporarily until the server sends the real cursor image
        }

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))

        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTap(_:)))
        twoFingerTap.numberOfTouchesRequired = 2

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.35

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 1
        fingerRecognizers = [longPress, pan]
        pan.require(toFail: longPress) // long press first means drag and drop; moving right away means a plain drag

        twoFingerPanRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingerPan(_:)))
        twoFingerPanRecognizer.minimumNumberOfTouches = 2
        twoFingerPanRecognizer.maximumNumberOfTouches = 2

        threeFingerPanRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handleThreeFingerPan(_:)))
        threeFingerPanRecognizer.minimumNumberOfTouches = 3
        threeFingerPanRecognizer.maximumNumberOfTouches = 3

        pinchRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        rotationRecognizer = UIRotationGestureRecognizer(target: self, action: #selector(handleRotation(_:)))

        // Air pointer: a finger that rests aims, a shorter touch is a tap (`updateAirPointer` turns this on in place of long press and pan).
        aimRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(handleAim(_:)))
        aimRecognizer.minimumPressDuration = 0.15
        aimRecognizer.allowableMovement = .greatestFiniteMagnitude
        aimRecognizer.isEnabled = false

        // Finger gestures accept fingers only: the pencil and mouse have their own recognizers below, with different semantics (absolute, immediate).
        let fingers = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        for recognizer in [tap, twoFingerTap, longPress, pan, aimRecognizer!, twoFingerPanRecognizer!, threeFingerPanRecognizer!, pinchRecognizer!, rotationRecognizer!] {
            recognizer.allowedTouchTypes = fingers
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }

        // Apple Pencil: receive the raw stroke from the moment the tip touches (0-second hold); `PencilGesture` classifies tap, drag, hold.
        let pencilRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(handlePencil(_:)))
        pencilRecognizer.minimumPressDuration = 0
        pencilRecognizer.allowableMovement = .greatestFiniteMagnitude
        pencilRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]

        // Mouse and trackpad attached to the iPad (needs `UIApplicationSupportsIndirectInputEvents`): a click presses immediately, like a real mouse.
        let indirect = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        let primaryMouse = UILongPressGestureRecognizer(target: self, action: #selector(handleMouseButton(_:)))
        primaryMouse.minimumPressDuration = 0
        primaryMouse.allowableMovement = .greatestFiniteMagnitude
        primaryMouse.allowedTouchTypes = indirect
        // Right button: only a tap recognizer can select the button (`buttonMaskRequired`), so the right button is a click, not a drag.
        let secondaryMouse = UITapGestureRecognizer(target: self, action: #selector(handleSecondaryClick(_:)))
        secondaryMouse.buttonMaskRequired = .secondary
        secondaryMouse.allowedTouchTypes = indirect

        // Hover without a click (and a pencil hovering on supported iPads): move the Mac pointer along.
        hoverRecognizer = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        // Mouse wheel, two fingers on the trackpad: only scroll events are accepted, no touches.
        wheelRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handleWheel(_:)))
        wheelRecognizer.allowedScrollTypesMask = .all
        wheelRecognizer.allowedTouchTypes = []

        for recognizer in [pencilRecognizer, primaryMouse, secondaryMouse, hoverRecognizer!, wheelRecognizer!] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
        addInteraction(UIPointerInteraction(delegate: self))
        addInteraction(UIPencilInteraction(delegate: self))

        // When this window's scene deactivates (backgrounding, focus moving to another window), release all keys and mouse buttons so the Mac is
        // not left stuck (for example Command never released). Per scene, so one window going inactive does not release input in another.
        NotificationCenter.default.addObserver(
            self, selector: #selector(sceneWillDeactivate(_:)), name: UIScene.willDeactivateNotification, object: nil
        )
        // The on-screen keyboard covers the bottom of the view: treat that part as off screen so the Mac screen can be pushed up above it.
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardFrameWillChange(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillHide(_:)), name: UIResponder.keyboardWillHideNotification, object: nil
        )
    }

    // MARK: - Data from the session

    /// Uploads a new frame to the GPU and requests a draw.
    public func display(_ framebuffer: Framebuffer, dirty: [PixelRect]? = nil) {
        updatesSincePresent += 1
        renderer?.upload(framebuffer, dirty: dirty)
        let size = CGSize(width: framebuffer.width, height: framebuffer.height)
        if geometry.remoteSize != size {
            geometry.updateRemoteSize(size)
            geometry.updateInsets(systemInsets) // which side gets room for the display corners depends on the Mac's aspect ratio
            geometryChanged() // notify both the delegate and the accessibility value (the displayed size changes with the Mac size)
        }
        requestFrame()
    }

    /// The Mac's screen as video, in place of the framebuffer. Coordinates stay those of the framebuffer.
    private var video: VideoSurface?

    public func displayVideo(_ pixels: CVPixelBuffer) {
        if video == nil, let device { video = try? VideoSurface(device: device) }
        guard video?.update(pixels) == true else { return }
        updatesSincePresent += 1
        requestFrame()
    }

    public func endVideo() {
        guard video != nil else { return }
        video = nil
        requestFrame()
    }

    /// Sets the cursor image sent by the server. Apple's server separates the cursor from the screen image, so we have to draw it ourselves.
    /// An empty image means the server hides the cursor.
    public func setCursor(_ cursor: CursorImage) {
        macCursor = cursor
        renderer?.setCursor(cursorStyle.replacement(for: cursor) ?? cursor)
        requestFrame()
    }

    /// The last cursor from the server, kept so changing `cursorStyle` can switch back to it.
    private var macCursor = CursorImage.defaultArrow

    /// Draw the Mac's own cursor or one of Screon's arrows.
    public var cursorStyle = CursorStyle.default {
        didSet { if cursorStyle != oldValue { setCursor(macCursor) } }
    }

    // MARK: - Draw tick

    private var displayLink: CADisplayLink?
    private var needsFrame = false
    private var idleTicks = 0
    private var updatesSincePresent = 0

    /// A frame with new content was just drawn: time (seconds, `CACurrentMediaTime` clock) and the number of updates merged into it.
    /// Used for smoothness metrics.
    public var onContentPresented: ((CFTimeInterval, Int) -> Void)?

    /// Requests a draw on the next display tick. Calling it several times within one tick draws only once.
    public func requestFrame() {
        needsFrame = true
        idleTicks = 0
        displayLink?.isPaused = false
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        // The proxy holds the view weakly: `CADisplayLink` strongly retains its target, so retaining the view directly would never free it.
        let link = CADisplayLink(target: DisplayLinkProxy(self), selector: #selector(DisplayLinkProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
        link.isPaused = !needsFrame
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    fileprivate func displayLinkTick(_ link: CADisplayLink) {
        if stepEdgeScroll(link) { idleTicks = 0 }
        if momentum.isActive {
            stepMomentum(link)
            idleTicks = 0
            if !needsFrame { return } // Mac scroll momentum needs no frame redraw; panning the viewport already requested one
        }
        guard needsFrame else {
            // Two consecutive ticks with no work: pause; the next `requestFrame()` wakes it again.
            idleTicks += 1
            if idleTicks >= 2 { link.isPaused = true }
            return
        }
        needsFrame = false
        let merged = updatesSincePresent
        updatesSincePresent = 0
        draw()
        if merged > 0 { onContentPresented?(link.targetTimestamp, merged) }
    }

    /// `false` when the server draws the cursor into the frame (the app does not ask for a separate cursor image): drawing an extra arrow locally would make two cursors.
    public var drawsLocalCursor = true {
        didSet { requestFrame() }
    }

    /// Opts out of iPadOS text-editing gestures (three fingers for undo, copy, paste): this view receives keys but is not a text field,
    /// and those gestures would swallow the three-finger touch meant for the Mac screen.
    public override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    /// Whether to draw the Mac's cursor. The cursor sits at the last position we sent: RFB does not report when the Mac's real mouse moves.
    public var showsRemoteCursor = true {
        didSet { requestFrame() }
    }

    // MARK: - Layout and drawing

    /// Viewport size in **device pixels** each time it changes (rotation, Split View, Stage Manager). Used for the "match device
    /// resolution" mode, where Apple's server shrinks the image to exactly this size.
    public var onPixelSizeChange: ((CGSize) -> Void)?
    private var lastReportedPixelSize = CGSize.zero

    /// Device pixels of the part of the view the Mac screen is fitted into (the view without `systemInsets`).
    public var pixelSize: CGSize {
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : contentScaleFactor
        let insets = geometry.insets
        let width = bounds.width - insets.left - insets.right, height = bounds.height - insets.top - insets.bottom
        guard width > 0, height > 0 else { return CGSize(width: bounds.width * scale, height: bounds.height * scale) }
        return CGSize(width: width * scale, height: height * scale)
    }

    /// Margins the system may cover: the safe area (status bar, notch or Dynamic Island, home indicator) plus room for the display's
    /// rounded corners. The view itself draws edge to edge (the letterbox stays black under them); the Mac screen is fitted inside.
    private var systemInsets: ViewportInsets {
        let safe = safeAreaInsets
        let insets = ViewportInsets(top: safe.top, left: safe.left, bottom: safe.bottom, right: safe.right)
        let source = geometry.sourceRect.size
        guard let screen = window?.windowScene?.screen, source.width > 0, source.height > 0 else { return insets }
        // Which of this view's edges lie on the display's edges (with the sidebar showing, one side does not).
        let frame = convert(bounds, to: screen.coordinateSpace), display = screen.bounds
        var edges: ViewportInsets.DisplayEdges = []
        if frame.minY <= display.minY + 1 { edges.insert(.top) }
        if frame.minX <= display.minX + 1 { edges.insert(.left) }
        if frame.maxY >= display.maxY - 1 { edges.insert(.bottom) }
        if frame.maxX >= display.maxX - 1 { edges.insert(.right) }
        return insets.avoidingRoundedCorners(
            radius: Self.displayCornerRadius(window: window), edges: edges, viewSize: bounds.size, contentAspect: source.width / source.height)
    }

    /// Approximate corner radius of the display, in points. iOS has no public value for it: devices with a home indicator instead of a home
    /// button have rounded corners, about 18 points on iPad and 39–62 on iPhone (47 covers the common models; the safe area clears most of it).
    private static func displayCornerRadius(window: UIWindow?) -> Double {
        guard let window, window.safeAreaInsets.bottom > 0 || window.safeAreaInsets.left > 0 else { return 0 }
        return window.traitCollection.userInterfaceIdiom == .pad ? 18 : 47
    }

    public override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        geometry.updateViewSize(bounds.size)
        geometry.updateInsets(systemInsets)
        updateObscuredInsets(revealPointer: false)
        geometryChanged()
        let size = pixelSize
        if size != lastReportedPixelSize, size.width > 0, size.height > 0 {
            lastReportedPixelSize = size
            onPixelSizeChange?(size)
        }
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    /// Corner radius, in points, of the Mac picture.
    private static let pictureCornerRadius = 12.0

    public func draw(in view: MTKView) {
        guard let renderer,
              let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let buffer = renderer.makeCommandBuffer() else { return }
        let pointer = (showsRemoteCursor && drawsLocalCursor && touchMapper.hasPointer) ? touchMapper.pointer : nil
        renderer.encode(
            into: buffer, pass: pass, geometry: geometry, deviceScale: Double(view.contentScaleFactor), pointer: pointer,
            cornerRadius: Self.pictureCornerRadius, video: video
        )
        buffer.present(drawable)
        buffer.commit()
    }

    private func geometryChanged() {
        requestFrame()
        // Tell VoiceOver (and UI tests) what size the Mac screen is shown at.
        let shown = geometry.contentRect
        accessibilityValue = tr(
            "Mac screen %lld×%lld, shown at %lld×%lld points",
            Int(geometry.remoteSize.width), Int(geometry.remoteSize.height),
            Int(shown.width.rounded()), Int(shown.height.rounded()))
        #if DEBUG
        // UI tests tap Mac pixels: they need where the picture sits, which the safe area and display corners move off-centre.
        accessibilityValue? += String(format: " | rect %.2f %.2f %.2f %.2f", shown.minX, shown.minY, shown.width, shown.height)
        #endif
        geometryDelegate?.screonView(self, didChangeGeometry: geometry)
    }

    /// The visible part is smaller than the content in at least one dimension (zoomed in, or the keyboard covers part of it), so it can be
    /// dragged to see the hidden part.
    private var isZoomed: Bool { geometry.isScrollable }

    // MARK: - Touch gestures

    /// `false` in view-only mode: gestures do not control the Mac and the drawn cursor does not move (previously it still followed the finger,
    /// to where the Mac's real cursor never went). Dragging still pans the viewport when zoomed in, and pinching still zooms.
    public var acceptsRemoteInput = true {
        didSet {
            if !acceptsRemoteInput, oldValue { releaseAllInput() }
            updateAirPointer()
        }
    }

    private func dispatch(_ event: TouchEvent) {
        guard acceptsRemoteInput else {
            switch event {
            case .pan(_, let translation, _), .twoFingerPan(_, let translation, _):
                geometry.pan(by: translation)
                geometryChanged()
            default:
                break
            }
            return
        }
        let output = touchMapper.handle(event, in: geometry, isZoomed: isZoomed)
        sendPointer(output.intents)
        if let pan = output.viewportPan {
            geometry.pan(by: pan)
            geometryChanged()
        }
    }

    /// Sends mouse messages produced by `touchMapper`, then does what follows a pointer change: redraw the cursor, release a modifier latched
    /// for one action, follow the pointer to the edge, and report a drag lock that ended.
    private func sendPointer(_ messages: [InputIntent]) {
        defer { reportDragLock() }
        guard !messages.isEmpty else { return }
        onIntents?(messages)
        requestFrame() // the cursor may have moved
        // A modifier latched once (tapping ⌘ on the sidebar or accessory bar) applies to ONE action only: previously it was released only after
        // a key, so after a ⌘-click it stayed down and the next typed key became an unintended ⌘ combination. A locked modifier stays.
        if PointerActions.completesAButtonAction(messages, previousButtons: &lastSentButtons) {
            let release = modifierKeys.actionCompleted()
            if !release.isEmpty { onIntents?(release) }
        }
        // Trackpad and air mode move the pointer relatively, so it can walk off the visible part: slide the Mac screen along.
        // (Direct touch keeps the pointer under the finger; there the edge scrolling of `stepEdgeScroll` takes over during a drag.)
        if touchPolicy.mode.isRelative { revealPointer() }
    }

    // MARK: - Following the pointer

    /// Slide the Mac screen so the pointer stays visible when it nears an edge (trackpad mode, keyboard opening) and scroll by itself
    /// while dragging against an edge (direct touch, pencil, mouse). Off: the viewport moves only when the user pans it.
    public var followsPointerAtEdges = true {
        didSet { if !followsPointerAtEdges { edgeDrag = nil } }
    }

    /// How close (points) the pointer may come to an edge of the visible part before the Mac screen slides along.
    public var edgeFollowMargin = 48.0

    /// Brings the pointer inside the visible part, at least `edgeFollowMargin` from its edges.
    private func revealPointer() {
        guard followsPointerAtEdges, touchMapper.hasPointer, geometry.isScrollable else { return }
        if geometry.reveal(remotePixel: touchMapper.pointer, margin: edgeFollowMargin) { geometryChanged() }
    }

    /// An absolute drag in progress: where the finger (pencil, mouse) rests, and the event that moves the Mac pointer to a viewport point.
    private struct EdgeDrag {
        var location: CGPoint
        var event: @MainActor (CGPoint) -> TouchEvent
    }

    private var edgeDrag: EdgeDrag? {
        didSet {
            if edgeDrag == nil { lastEdgeTick = nil } else { requestFrame() } // wake the display link to start scrolling
        }
    }

    private var lastEdgeTick: CFTimeInterval?

    private func trackEdgeDrag(at location: CGPoint, phase: GesturePhase, event: @escaping @MainActor (CGPoint) -> TouchEvent) {
        guard followsPointerAtEdges, phase != .ended else {
            edgeDrag = nil
            return
        }
        edgeDrag = EdgeDrag(location: location, event: event)
    }

    /// One step of edge scrolling. Returns `true` while it is scrolling (keeps the display link awake).
    private func stepEdgeScroll(_ link: CADisplayLink) -> Bool {
        guard let drag = edgeDrag, acceptsRemoteInput, geometry.isScrollable else {
            lastEdgeTick = nil
            return false
        }
        let velocity = EdgeAutoScroll.velocity(at: drag.location, in: geometry.visibleRect)
        guard velocity != .zero else {
            lastEdgeTick = nil
            return false
        }
        // Clamp the step: after a pause (the link was asleep) the first step must not jump.
        let seconds = min(lastEdgeTick.map { link.targetTimestamp - $0 } ?? link.duration, 1.0 / 20)
        lastEdgeTick = link.targetTimestamp
        let before = geometry.contentRect.origin
        geometry.pan(by: CGPoint(x: velocity.x * seconds, y: velocity.y * seconds))
        guard geometry.contentRect.origin != before else { return false } // already at the edge of the Mac screen
        geometryChanged()
        // The finger did not move but the Mac screen under it did: carry the pointer (and the dragged item) along.
        dispatch(drag.event(drag.location))
        return true
    }

    // MARK: - Keyboard avoidance

    /// The on-screen keyboard's frame in screen coordinates, `nil` while it is hidden.
    private var keyboardFrameInScreen: CGRect?

    /// Controls floating just above the keyboard (the extra-keys bar), in window coordinates. While the keyboard is up they count as covering
    /// the Mac screen too, so the line being typed lands above them, not behind them.
    public var keyboardAccessoryFrames: [CGRect] = [] {
        didSet { if oldValue != keyboardAccessoryFrames { updateObscuredInsets(revealPointer: false) } }
    }

    @objc private func keyboardFrameWillChange(_ notification: Notification) {
        guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        keyboardFrameInScreen = frame
        updateObscuredInsets(revealPointer: true)
    }

    @objc private func keyboardWillHide(_ notification: Notification) {
        keyboardFrameInScreen = nil
        updateObscuredInsets(revealPointer: false)
    }

    /// Recomputes how much of the bottom the keyboard (and what floats above it) covers. When the keyboard just opened, also brings the
    /// pointer above it: the user usually just clicked the text field they are about to type in.
    private func updateObscuredInsets(revealPointer reveal: Bool) {
        var bottom = 0.0
        if let keyboard = keyboardFrameInScreen, let window, !keyboard.isEmpty {
            let inView = window.screen.coordinateSpace.convert(keyboard, to: self)
            // A floating or split iPad keyboard, or one on another screen, does not cover the bottom edge: ignore it.
            if inView.maxY >= bounds.maxY - 1, inView.minY < bounds.maxY, inView.intersects(bounds) {
                var top = inView.minY
                for frame in keyboardAccessoryFrames where !frame.isEmpty {
                    let accessory = convert(frame, from: nil)
                    if accessory.maxY > top - 44, accessory.minY < top { top = accessory.minY }
                }
                bottom = max(0, bounds.maxY - top)
            }
        }
        let insets = ViewportGeometry.Insets(bottom: bottom)
        guard insets != geometry.obscuredInsets else { return }
        let opened = insets.bottom > geometry.obscuredInsets.bottom
        geometry.updateObscuredInsets(insets)
        if reveal, opened { revealPointer() }
        geometryChanged()
    }

    /// Mouse buttons (left, middle, right) last sent, to know when a click or a drag has just finished.
    private var lastSentButtons: PointerButtons = []

    private func phase(of recognizer: UIGestureRecognizer) -> GesturePhase {
        switch recognizer.state {
        case .began: .began
        case .changed: .changed
        default: .ended
        }
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard !limitsFingers else { return }
        let location = recognizer.location(in: self)
        if usesTapDrag {
            // The click waits a moment: the finger may come back down to drag (see `TapDragRecognizer`).
            sendClicks(tapDrag.tap(at: location, time: CACurrentMediaTime()))
            scheduleTapDragExpiry()
            return
        }
        // Two consecutive taps are two clicks; macOS recognizes a double click by time and position itself.
        dispatch(.tap(location, count: 1))
    }

    @objc private func handleTwoFingerTap(_ recognizer: UITapGestureRecognizer) {
        guard !limitsFingers else { return }
        flushTapDrag()
        dispatch(.twoFingerTap(recognizer.location(in: self)))
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard !limitsFingers else { return }
        let location = recognizer.location(in: self)
        let phase = phase(of: recognizer)
        // Tap, then touch and hold: the same intent as tap-then-drag. Taking it over keeps the held-back click from turning the press into a
        // double click. Any other long press first sends a click still owed.
        switch phase {
        case .began: if tapDrag.dragBegan() == nil { flushTapDrag() }
        case .ended: _ = tapDrag.dragEnded()
        case .changed: break
        }
        dispatch(.longPress(location, phase))
        // Direct touch: the pointer is under the finger, so dragging against an edge scrolls the Mac screen along.
        if touchPolicy.mode == .directTouch {
            trackEdgeDrag(at: location, phase: phase) { .longPress($0, .changed) }
        }
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self) // send the incremental distance, not a running total
        let location = recognizer.location(in: self)
        let phase = phase(of: recognizer)
        if limitsFingers {
            // Pencil has been used and "fingers only scroll" is chosen: a one-finger drag scrolls (or pans the viewport when zoomed), like Sidecar.
            dispatch(.twoFingerPan(location: location, translation: translation, phase))
            return
        }
        // Tap, then drag: press where the finger came back down and drag with the button held, released when the finger lifts.
        if phase == .began, let start = tapDrag.dragBegan() {
            dispatch(.longPress(start, .began))
            dispatch(.longPress(location, .changed))
            return
        }
        if tapDrag.isDragging {
            if phase == .ended {
                _ = tapDrag.dragEnded()
                dispatch(.longPress(location, .ended))
            } else {
                dispatch(.longPress(location, .changed))
            }
            return
        }
        dispatch(.pan(location: location, translation: translation, phase))
        if touchPolicy.mode == .directTouch, touchMapper.isDragLocked {
            trackEdgeDrag(at: location, phase: phase) { .pan(location: $0, translation: .zero, .changed) }
        }
    }

    // MARK: Tap, then drag

    /// "Tap, then drag" (trackpad mode only): taps wait `TapDragRecognizer.window` before clicking, so a quick touch-and-move after a
    /// tap becomes a drag instead of a double click. Direct touch drags with press-and-hold instead, with no delay on taps.
    public var tapToDrag = false {
        didSet { if !tapToDrag { flushTapDrag() } }
    }

    private var tapDrag = TapDragRecognizer()

    /// Seconds a tap waits for the finger to come back and drag (`TapDragRecognizer.window`).
    public var tapToDragWindow: Double {
        get { tapDrag.window }
        set { tapDrag.window = newValue }
    }
    private var tapDragTask: Task<Void, Never>?
    /// Fingers currently on the glass (not pencil, not mouse), to know whether an armed tap-then-drag is still waiting for its finger.
    private var fingerTouches: Set<ObjectIdentifier> = []

    private var usesTapDrag: Bool {
        tapToDrag && touchPolicy.mode.isRelative && acceptsRemoteInput && !limitsFingers && !touchMapper.isDragLocked
    }

    private func sendClicks(_ points: [CGPoint]) {
        for point in points { dispatch(.tap(point, count: 1)) }
    }

    /// Sends a click still held back, before another gesture's events, so the Mac sees them in the order they happened.
    private func flushTapDrag() {
        sendClicks(tapDrag.flush())
        tapDragTask?.cancel()
        tapDragTask = nil
    }

    /// Checks again when the held-back click falls due (or shortly after the last finger lifts).
    private func scheduleTapDragExpiry(after delay: Double? = nil) {
        tapDragTask?.cancel()
        tapDragTask = nil
        guard tapDrag.isBusy else { return }
        let wait = delay ?? max(0, (tapDrag.deadline ?? CACurrentMediaTime()) - CACurrentMediaTime())
        tapDragTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.sendClicks(self.tapDrag.expire(at: CACurrentMediaTime(), isTouching: !self.fingerTouches.isEmpty))
            if self.tapDrag.deadline != nil { self.scheduleTapDragExpiry() }
        }
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        fingersLifted(touches)
        super.touchesEnded(touches, with: event)
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        fingersLifted(touches)
        super.touchesCancelled(touches, with: event)
    }

    private func fingersLifted(_ touches: Set<UITouch>) {
        for touch in touches { fingerTouches.remove(ObjectIdentifier(touch)) }
        // Give the tap recognizer a moment to report the lift first (it turns an armed touch into a double click).
        if fingerTouches.isEmpty, tapDrag.isBusy, tapDrag.deadline == nil { scheduleTapDragExpiry(after: 0.08) }
    }

    // MARK: Air pointer

    /// Where the readings come from. Set by the app, because a device without the sensors has none. `nil`: the air touch mode moves nothing.
    public var motionSource: (any MotionSource)? {
        didSet {
            oldValue?.stop()
            updateAirPointer()
        }
    }

    public var airSensitivity: Double {
        get { airPointer.sensitivity }
        set { airPointer.sensitivity = newValue }
    }

    private var airPointer = AirPointer()
    private var aimRecognizer: UILongPressGestureRecognizer!
    /// Long press and pan: what one finger does in the other modes.
    private var fingerRecognizers: [UIGestureRecognizer] = []
    private var isAiming = false
    private var isAirDragging = false
    private var lastReading: Double?

    /// Runs the sensors only in air mode, on screen and with control; and gives the resting finger its meaning for the mode.
    private func updateAirPointer() {
        guard aimRecognizer != nil else { return }
        let isAir = touchPolicy.mode == .air
        aimRecognizer.isEnabled = isAir
        for recognizer in fingerRecognizers { recognizer.isEnabled = !isAir }
        if isAir, acceptsRemoteInput, window != nil {
            motionSource?.start { [weak self] in self?.airReading($0) }
        } else {
            isAiming = false
            isAirDragging = false // the button itself is released by `releaseAllInput`
            motionSource?.stop()
        }
    }

    @objc private func handleAim(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard acceptsRemoteInput else { return }
            airPointer.reset()
            airPointer.screenRight = Self.screenRight(for: window?.windowScene?.interfaceOrientation ?? .portrait)
            lastReading = nil
            isAiming = true
            // Tap, then rest the finger: carry what is under the pointer.
            if let start = tapDrag.dragBegan() {
                isAirDragging = true
                dispatch(.longPress(start, .began))
            } else {
                flushTapDrag()
            }
        case .changed:
            break
        default:
            isAiming = false
            guard isAirDragging else { return }
            isAirDragging = false
            _ = tapDrag.dragEnded()
            dispatch(.longPress(recognizer.location(in: self), .ended))
        }
    }

    private func airReading(_ reading: MotionReading) {
        guard isAiming else { return }
        let dt = lastReading.map { reading.time - $0 } ?? 0
        lastReading = reading.time
        let movement = airPointer.delta(rotation: reading.rotation, gravity: reading.gravity, dt: dt)
        // Two fingers scroll, zoom or rotate at the pointer: it stays where it is.
        let twoFinger: [UIGestureRecognizer] = [twoFingerPanRecognizer, pinchRecognizer, rotationRecognizer]
        let isBusy = twoFinger.contains { $0.state == .began || $0.state == .changed }
        guard !isBusy, movement != .zero else { return }
        dispatch(.airMove(CGPoint(x: movement.x, y: movement.y)))
    }

    /// The right edge of the picture in the axes of the device (x to the right and y up when held upright in portrait).
    static func screenRight(for orientation: UIInterfaceOrientation) -> SIMD3<Double> {
        switch orientation {
        case .landscapeRight: SIMD3(0, -1, 0) // the top of the device is on the left
        case .landscapeLeft: SIMD3(0, 1, 0)
        case .portraitUpsideDown: SIMD3(-1, 0, 0)
        default: SIMD3(1, 0, 0)
        }
    }

    // MARK: Watch

    /// Input from the Watch: relative, like the air pointer, whatever the touch mode is.
    public func receive(_ message: WatchMessage) {
        guard acceptsRemoteInput else { return }
        switch message {
        case .move(let x, let y):
            dispatch(.airMove(CGPoint(x: x, y: y)))
            revealPointer()
        case .click: dispatch(.primaryClickAtPointer)
        case .secondaryClick: dispatch(.secondaryClickAtPointer)
        case .dragBegan:
            setDragLocked(true)
        case .dragEnded:
            setDragLocked(false)
        case .scroll(let distance):
            dispatch(.scrollAtPointer(distance))
        }
    }

    // MARK: Drag lock ("click to drag")

    /// Called when the drag lock turns on or off, including when a tap drops the dragged item or input is released.
    public var onDragLockChange: ((Bool) -> Void)?
    private var reportedDragLock = false

    public var isDragLocked: Bool { touchMapper.isDragLocked }

    /// Presses (locks) or releases the left mouse button. While locked, every one-finger swipe moves the pointer with the button held;
    /// a tap drops.
    public func setDragLocked(_ locked: Bool) {
        guard acceptsRemoteInput, locked != touchMapper.isDragLocked else { return }
        flushTapDrag()
        if locked {
            sendPointer(touchMapper.beginDragLock(in: geometry))
        } else {
            edgeDrag = nil
            sendPointer(touchMapper.endDragLock())
        }
    }

    private func reportDragLock() {
        let locked = touchMapper.isDragLocked
        guard locked != reportedDragLock else { return }
        reportedDragLock = locked
        if !locked { edgeDrag = nil }
        onDragLockChange?(locked)
    }

    // MARK: Apple Pencil, iPad mouse and trackpad

    private var pencil = PencilGesture()
    private var hasSeenPencil = false
    private var hoverRecognizer: UIHoverGestureRecognizer!
    private var wheelRecognizer: UIPanGestureRecognizer!

    /// "Fingers only scroll when using the pencil" (like Sidecar): after the first pencil stroke, fingers only scroll and zoom, taps do not click.
    public var fingersOnlyScrollWithPencil = false

    /// Double tap on Apple Pencil (2nd generation, Pro). The app chooses what to do.
    public var onPencilDoubleTap: (() -> Void)?

    private var limitsFingers: Bool { fingersOnlyScrollWithPencil && hasSeenPencil }

    @objc private func handlePencil(_ recognizer: UILongPressGestureRecognizer) {
        hasSeenPencil = true
        stopMomentum()
        if recognizer.state == .began { flushTapDrag() }
        let point = recognizer.location(in: self)
        let time = CACurrentMediaTime()
        let actions: [PencilAction] = switch recognizer.state {
        case .began: pencil.began(at: point, time: time)
        case .changed: pencil.moved(to: point, time: time)
        case .ended: pencil.ended(at: point, time: time)
        default: pencil.cancelled()
        }
        for action in actions { dispatch(.pencil(action)) }
        // The pencil is absolute: dragging it against an edge scrolls the Mac screen along.
        let dragging = actions.contains { if case .move = $0 { true } else { false } }
        if dragging, recognizer.state == .changed {
            trackEdgeDrag(at: point, phase: .changed) { .pencil(.move($0)) }
        } else if !actions.isEmpty || recognizer.state != .changed {
            edgeDrag = nil
        }
    }

    @objc private func handleMouseButton(_ recognizer: UILongPressGestureRecognizer) {
        stopMomentum()
        let location = recognizer.location(in: self)
        let phase = phase(of: recognizer)
        if phase == .began { flushTapDrag() }
        dispatch(.mouseButton(location, .primary, phase))
        trackEdgeDrag(at: location, phase: phase) { .mouseButton($0, .primary, .changed) }
    }

    @objc private func handleSecondaryClick(_ recognizer: UITapGestureRecognizer) {
        stopMomentum()
        let location = recognizer.location(in: self)
        dispatch(.mouseButton(location, .secondary, .began))
        dispatch(.mouseButton(location, .secondary, .ended))
    }

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        dispatch(.hover(recognizer.location(in: self)))
    }

    @objc private func handleWheel(_ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        let location = recognizer.location(in: self)
        let phase = phase(of: recognizer)
        if phase == .began { stopMomentum() }
        dispatch(.scroll(location: location, translation: translation, phase))
        // Trackpad: lifting two fingers mid-swipe keeps scrolling, like on a Mac. A (discrete) mouse wheel has almost no velocity.
        if recognizer.state == .ended, momentum.start(velocity: recognizer.velocity(in: self), at: location) {
            momentumIsWheel = true
            lastMomentumTick = nil
            requestFrame()
        }
    }

    /// Right click at the current pointer position (for example on a double tap of the pencil).
    public func secondaryClickAtPointer() {
        dispatch(.secondaryClickAtPointer)
    }

    /// Holds a mouse button from an external control (for example the iPad thumb pad) so the other hand or Apple Pencil can point and drag.
    public func externalMouseButtonDown(_ button: PointerButtons) {
        guard acceptsRemoteInput else { return }
        flushTapDrag()
        sendPointer(touchMapper.externalButtonDown(button, in: geometry))
    }

    /// Releases a mouse button previously held via `externalMouseButtonDown(_:)`.
    public func externalMouseButtonUp(_ button: PointerButtons) {
        sendPointer(touchMapper.externalButtonUp(button))
    }

    /// Console Mode has sent these: the drawn cursor, the visible part of the screen and the next touch follow its pointer.
    public func pointerMovedElsewhere(_ intents: [InputIntent]) {
        var hasMoved = false
        for intent in intents {
            switch intent {
            case .pointer(let point, let buttons, _): touchMapper.pointerMoved(to: point, buttons: buttons, in: geometry)
            case .scroll(let point, let buttons, _, _, _, _, _): touchMapper.pointerMoved(to: point, buttons: buttons, in: geometry)
            default: continue
            }
            hasMoved = true
        }
        guard hasMoved else { return }
        requestFrame()
        revealPointer()
    }

    /// Current remote screen dimensions in pixels, for Console Mode pointer clamping.
    public var remoteScreenSize: CGSize { geometry.remoteSize }

    /// Current remote pointer position if known, for Console Mode synchronization.
    public var currentRemotePointer: RemotePoint? {
        touchMapper.hasPointer ? RemotePoint(x: Double(touchMapper.pointer.x), y: Double(touchMapper.pointer.y)) : nil
    }

    @objc private func handleThreeFingerPan(_ recognizer: UIPanGestureRecognizer) {
        guard acceptsRemoteInput, threeFingerSwipesEnabled else { return }
        switch recognizer.state {
        case .began:
            stopMomentum()
            flushTapDrag()
            threeFingerSwipe.began()
        case .changed:
            let intents = threeFingerSwipe.changed(translation: recognizer.translation(in: self))
            if !intents.isEmpty { onIntents?(intents) }
        default:
            threeFingerSwipe.ended()
        }
    }

    @objc private func handleTwoFingerPan(_ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        let location = recognizer.location(in: self)
        let phase = phase(of: recognizer)
        if phase == .began {
            stopMomentum()
            flushTapDrag()
        }
        if isSendingMacGesture {
            // Pinching/rotating on the Mac: a real trackpad does not scroll and pinch at once. Close the open scroll (if any) then ignore.
            if scrollOpen { dispatch(.twoFingerPan(location: location, translation: .zero, .ended)) }
            scrollOpen = false
            return
        }
        scrollOpen = phase != .ended
        dispatch(.twoFingerPan(location: location, translation: translation, phase))
        // Lifting off mid-swipe: keep scrolling and slow down like a trackpad (only when the gesture ends normally, not when cancelled).
        if recognizer.state == .ended, momentum.start(velocity: recognizer.velocity(in: self), at: location) {
            momentumIsWheel = false
            lastMomentumTick = nil
            requestFrame()
        }
    }

    // MARK: Momentum

    private var momentum = MomentumScroller()
    private var lastMomentumTick: CFTimeInterval?
    /// Momentum comes from the iPad trackpad (always scrolls the Mac), not from two fingers on the screen.
    private var momentumIsWheel = false

    /// A momentum step goes through the same path as the gesture that produced it.
    private func momentumEvent(_ translation: CGPoint, _ phase: GesturePhase) -> TouchEvent {
        momentumIsWheel
            ? .scroll(location: momentum.location, translation: translation, phase)
            : .twoFingerPan(location: momentum.location, translation: translation, phase)
    }

    private func stopMomentum() {
        guard momentum.isActive else { return }
        momentum.stop()
        dispatch(momentumEvent(.zero, .ended))
    }

    /// One momentum step per display tick, going through the same path as the two-finger gesture (scroll ticks, or panning the viewport when zoomed).
    private func stepMomentum(_ link: CADisplayLink) {
        let seconds = lastMomentumTick.map { link.targetTimestamp - $0 } ?? link.duration
        lastMomentumTick = link.targetTimestamp
        let travelled = momentum.advance(by: seconds)
        dispatch(momentumEvent(travelled, .changed))
        if !momentum.isActive {
            dispatch(momentumEvent(.zero, .ended))
        }
    }

    private var pinchStartZoom = 1.0
    private var lastPinchScale = 1.0
    private var lastRotation = 0.0
    private var rotationRecognizer: UIRotationGestureRecognizer!
    /// The two-finger scroll currently open (began sent, ended not yet sent).
    private var scrollOpen = false

    /// "Pinch/rotate: send to Mac" (Apple server only, message 23): pinch becomes zoom on the Mac, rotate becomes rotate. When off, pinch zooms
    /// the viewport on the iPad as before, and rotate does nothing.
    public var pinchSendsToMac = false

    private var isSendingMacGesture: Bool {
        guard pinchSendsToMac else { return false }
        let active: (UIGestureRecognizer?) -> Bool = { $0?.state == .began || $0?.state == .changed }
        return active(pinchRecognizer) || active(rotationRecognizer)
    }

    @objc private func handleRotation(_ recognizer: UIRotationGestureRecognizer) {
        guard pinchSendsToMac, acceptsRemoteInput else { return }
        let phase = phase(of: recognizer)
        if phase == .began { lastRotation = 0 }
        let radians = Double(recognizer.rotation)
        // UIKit: radians, positive clockwise. NSEvent: degrees, positive counterclockwise.
        let degrees = -(radians - lastRotation) * 180 / .pi
        dispatch(.rotate(location: recognizer.location(in: self), degrees: degrees, phase))
        lastRotation = radians
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        if pinchSendsToMac, acceptsRemoteInput {
            // Sent to the Mac: each step is the scale change since the previous step, like `NSEvent.magnification`.
            let phase = phase(of: recognizer)
            if phase == .began { lastPinchScale = 1 }
            let scale = Double(recognizer.scale)
            dispatch(.magnify(location: recognizer.location(in: self), scaleDelta: scale - lastPinchScale, phase))
            lastPinchScale = scale
            return
        }
        switch recognizer.state {
        case .began:
            pinchStartZoom = geometry.zoom
        case .changed:
            geometry.setZoom(pinchStartZoom * Double(recognizer.scale), around: recognizer.location(in: self))
            geometryChanged()
        default:
            break
        }
    }

    /// Region (window coordinates) where the view does not accept gestures, because a floating control (the toolbar) sits on top of it.
    ///
    /// This view's gestures sit deeper in the view tree so they beat the SwiftUI button above and CANCEL it: tapping the button does
    /// nothing, and the touch becomes a click on the Mac screen right under the button. With a real Mac, pressing "Disconnect" would
    /// mistakenly click whatever lies under the toolbar.
    public var excludedRegions: [CGRect] = []

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Multi-finger gestures are not blocked: a stray finger resting on the toolbar should not break the whole gesture.
        // (The XCUITest `twoFingerTap()` places two fingers almost a full screen height apart, and one lands on the toolbar.)
        let isMultiTouch = gestureRecognizer === pinchRecognizer || gestureRecognizer === twoFingerPanRecognizer
            || gestureRecognizer === threeFingerPanRecognizer
            || gestureRecognizer === rotationRecognizer
            || ((gestureRecognizer as? UITapGestureRecognizer)?.numberOfTouchesRequired ?? 1) > 1
        if isMultiTouch { return true }
        let point = touch.location(in: nil)
        return !excludedRegions.contains { $0.contains(point) }
    }

    public func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // Pinch and two-finger drag happen together (zooming and panning at once). Hover blocks nothing (and nothing blocks it).
        // Other gestures are mutually exclusive.
        if gesture === hoverRecognizer || other === hoverRecognizer { return true }
        // Pinch, rotate and two-finger drag work together (when sending to the Mac, scrolling pauses during pinch/rotate: see `handleTwoFingerPan`).
        let twoFinger: [UIGestureRecognizer?] = [pinchRecognizer, rotationRecognizer, twoFingerPanRecognizer]
        // A second finger scrolls or zooms while the first still rests; the pointer waits meanwhile (`airReading`).
        if gesture === aimRecognizer { return twoFinger.contains { $0 === other } }
        if other === aimRecognizer { return twoFinger.contains { $0 === gesture } }
        return twoFinger.contains { $0 === gesture } && twoFinger.contains { $0 === other }
    }

    // MARK: - Keyboard

    public override var canBecomeFirstResponder: Bool { true }

    public override var inputView: UIView? { isSoftwareKeyboardVisible ? nil : emptyInputView }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { startDisplayLink() } else { stopDisplayLink() }
        if window != nil, displayMode == .native { applyDisplayMode() } // the pixel scale of the screen just entered
        updateAirPointer()
        if window != nil { _ = becomeFirstResponder() } // must be first responder to receive hardware keys
    }

    /// iPadOS keeps Escape for itself (closing floating windows, cancelling...) so it never reaches `pressesBegan`: measured on a real iPad
    /// and the simulator, a typed Escape is not seen by the server. A key command with priority over the system does receive it.
    public override var keyCommands: [UIKeyCommand]? {
        let escape = UIKeyCommand(action: #selector(escapePressed), input: UIKeyCommand.inputEscape, modifierFlags: [])
        escape.wantsPriorityOverSystemBehavior = true
        // ⌘F is the iPadOS system "Find" so it never reaches `pressesBegan` (measured on the iPad simulator); the remote Mac needs it for Safari, editors...
        let find = UIKeyCommand(action: #selector(commandChordPressed(_:)), input: "f", modifierFlags: .command)
        find.wantsPriorityOverSystemBehavior = true
        return [escape, find]
    }

    @objc private func escapePressed() {
        onIntents?(VirtualKey.escape.tap + modifierKeys.actionCompleted())
    }

    @objc private func commandChordPressed(_ sender: UIKeyCommand) {
        let commandDown = keyboard.isHolding(keysym: KeysymMapper.commandLeft) || keyboard.isHolding(keysym: KeysymMapper.commandRight)
            || modifierKeys.active.contains(.command)
        guard let input = sender.input, let character = input.first,
              let chord = KeysymMapper.commandChord(character, commandAlreadyDown: commandDown) else { return }
        onIntents?(chord + modifierKeys.actionCompleted())
    }

    /// Keyboard focus lost (a menu or another window took it): the release of a held key will arrive elsewhere, so release now,
    /// including stopping key repeat. Otherwise the Mac sees a stuck key, or Backspace repeating forever.
    public override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            let messages = keyboard.releaseAll()
            updateKeyRepeat()
            if !messages.isEmpty { onIntents?(messages) }
        }
        return resigned
    }

    @objc private func sceneDidActivate(_ notification: Notification) {
        guard isOwnScene(notification) else { return }
        reclaimKeyboardFocus()
    }

    @objc private func sceneWillDeactivate(_ notification: Notification) {
        guard isOwnScene(notification) else { return }
        releaseAllInput()
    }

    /// Whether a scene notification is about the scene this view lives in.
    private func isOwnScene(_ notification: Notification) -> Bool {
        guard let scene = notification.object as? UIScene, let own = window?.windowScene else { return false }
        return scene === own
    }

    @objc private func reclaimKeyboardFocus() {
        if window != nil, !isFirstResponder { _ = becomeFirstResponder() }
    }

    /// Touching the screen also reclaims keyboard focus: a SwiftUI control that was just used may have taken it.
    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        reclaimKeyboardFocus()
        stopMomentum() // touching again stops immediately, like scrolling on a trackpad
        let fingers = touches.filter { $0.type == .direct }
        for touch in fingers { fingerTouches.insert(ObjectIdentifier(touch)) }
        if tapDrag.isBusy, !fingers.isEmpty {
            if fingerTouches.count == 1, let touch = fingers.first {
                // The finger came back after a tap: maybe the start of a drag (it stays armed until it moves, taps or lifts).
                sendClicks(tapDrag.touchDown(at: touch.location(in: self), time: touch.timestamp))
                tapDragTask?.cancel()
                tapDragTask = nil
            } else {
                flushTapDrag() // two fingers: scrolling or zooming, not a drag
            }
        }
        super.touchesBegan(touches, with: event)
    }

    /// Hardware keyboard: each key press/release is converted to a keysym.
    public override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !handle(presses, isDown: true) { super.pressesBegan(presses, with: event) }
    }

    public override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !handle(presses, isDown: false) { super.pressesEnded(presses, with: event) }
    }

    public override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !handle(presses, isDown: false) { super.pressesCancelled(presses, with: event) }
    }

    private func handle(_ presses: Set<UIPress>, isDown: Bool) -> Bool {
        var messages: [InputIntent] = []
        var handled = false
        var releasedAPlainKey = false
        for press in presses {
            guard let key = press.key else { continue }
            var modifiers: KeyModifiers = []
            if key.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
            if key.modifierFlags.contains(.control) { modifiers.insert(.control) }
            if key.modifierFlags.contains(.alternate) { modifiers.insert(.option) }
            if key.modifierFlags.contains(.command) { modifiers.insert(.command) }

            let result = keyboard.handle(KeyPress(
                hidUsage: key.keyCode.rawValue, characters: key.characters,
                charactersIgnoringModifiers: key.charactersIgnoringModifiers, modifiers: modifiers, isDown: isDown
            ))
            if !result.isEmpty { handled = true }
            messages += result
            if !isDown, !result.isEmpty, !(0xE0...0xE7).contains(key.keyCode.rawValue) { releasedAPlainKey = true }
        }
        // A modifier latched on the sidebar or accessory bar is released after the regular key is released, so the order is Cmd↓ c↓ c↑ Cmd↑.
        if releasedAPlainKey { messages += modifierKeys.actionCompleted() }
        if !messages.isEmpty { onIntents?(messages) }
        updateKeyRepeat()
        return handled
    }

    /// Starts, changes or stops key repeat according to `keyboard.repeating`. After the initial delay, resends the press steadily until
    /// the key is released (or another key is pressed). Sends only "press", no "release" in between, exactly like a real keyboard's repeat.
    private func updateKeyRepeat() {
        guard keyboard.repeating != scheduledRepeat else { return }
        repeatTask?.cancel()
        repeatTask = nil
        scheduledRepeat = keyboard.repeating
        guard let key = scheduledRepeat else { return }
        repeatTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: KeyRepeat.initialDelay)
            let stopAt = ContinuousClock.now + KeyRepeat.maximumDuration
            // Do not hold `self` across the sleep: the view may have been destroyed.
            while !Task.isCancelled, ContinuousClock.now < stopAt, self?.repeatOnce(key) == true {
                try? await Task.sleep(for: KeyRepeat.interval)
            }
        }
    }

    /// Sends one repeat if `key` is still the held key. Returns `false` when it should stop.
    private func repeatOnce(_ key: RepeatingKey) -> Bool {
        guard keyboard.repeating == key else { return false }
        onIntents?([.key(key.keysym, isDown: true)])
        return true
    }

    /// Releases every held key and mouse button. Call on backgrounding, focus loss or disconnect.
    @objc public func releaseAllInput() {
        momentum.stop()
        tapDrag.reset()
        tapDragTask?.cancel()
        edgeDrag = nil
        threeFingerSwipe.ended()
        let messages = keyboard.releaseAll() + keyHold.releaseAll() + modifierKeys.releaseAll() + touchMapper.releaseAll()
        updateKeyRepeat()
        if !messages.isEmpty { onIntents?(messages) }
        reportDragLock()
    }

    // MARK: Hold a key

    /// The Hold button of the extra-keys bar (see `KeyHold`). Changes are reported through `onKeyHoldChange`.
    public private(set) var keyHold = KeyHold() {
        didSet { if oldValue != keyHold { onKeyHoldChange?(keyHold.state) } }
    }

    public var onKeyHoldChange: ((KeyHold.State) -> Void)?

    /// Hold button tapped: wait for the key to hold, or release the held key.
    public func toggleKeyHold() {
        let messages = keyHold.toggle()
        if !messages.isEmpty { onIntents?(messages) }
    }

    /// Sends a key tap, or holds it down instead when Hold is waiting for a key.
    private func sendKey(_ messages: [InputIntent], label: String) {
        let outgoing = keyHold.capture(messages, label: label) ?? messages
        onIntents?(outgoing + modifierKeys.actionCompleted())
    }

    // MARK: Modifier keys (sidebar, accessory bar)

    /// Modifier keys currently down on the Mac from the sidebar or accessory bar (held, latched once, locked). When they change, `onModifierStatesChange`
    /// is called.
    public private(set) var modifierKeys = ModifierKeys() {
        didSet {
            if oldValue != modifierKeys { onModifierStatesChange?(modifierKeys.states) }
        }
    }

    public var onModifierStatesChange: (([StickyModifier: ModifierState]) -> Void)?

    /// A finger rests on a sidebar modifier key: press immediately on the Mac (to ⌘-click with the other hand).
    public func modifierTouchDown(_ modifier: StickyModifier) {
        let messages = modifierKeys.touchDown(modifier, at: CACurrentMediaTime())
        if !messages.isEmpty { onIntents?(messages) }
    }

    /// Finger lifted from a modifier key: release, or become latched once if it was a short tap.
    public func modifierTouchUp(_ modifier: StickyModifier) {
        let messages = modifierKeys.touchUp(modifier, at: CACurrentMediaTime())
        if !messages.isEmpty { onIntents?(messages) }
    }

    /// Tap a modifier key on the accessory bar: latch once; two quick taps lock; tapping while latched or locked drops it.
    public func toggleModifier(_ modifier: StickyModifier) {
        let messages = modifierKeys.tap(modifier, at: CACurrentMediaTime())
        if !messages.isEmpty { onIntents?(messages) }
    }

    /// Releases every modifier key of the sidebar and accessory bar (for example when hiding the sidebar: a locked key must not stay stuck without being visible).
    public func releaseModifiers() {
        let messages = modifierKeys.releaseAll()
        if !messages.isEmpty { onIntents?(messages) }
    }

    /// Press a key on the accessory bar or sidebar. A modifier latched once is released right after.
    public func press(_ key: VirtualKey) {
        sendKey(key.tap, label: key.symbol)
    }

    /// ⌘ plus a letter (the sidebar's Undo button is ⌘Z). Do not press ⌘ again if it is held or locked: the second release would make
    /// the Mac see ⌘ released while the sidebar still reports it held. Other latched modifiers still apply (latched ⇧ + Undo = ⌘⇧Z).
    public func pressCommandChord(_ character: Character) {
        let commandDown = modifierKeys.active.contains(.command)
        guard let chord = KeysymMapper.commandChord(character, commandAlreadyDown: commandDown) else { return }
        onIntents?(chord + modifierKeys.actionCompleted())
    }

    // MARK: UIKeyInput (on-screen keyboard)

    public var hasText: Bool { true }

    public func insertText(_ text: String) {
        let typed = KeyboardState.typing(text)
        guard !typed.isEmpty else { return }
        sendKey(typed, label: KeyHold.label(forTyped: text)) // a latched Ctrl/Cmd applies only to this character
    }

    public func deleteBackward() {
        sendKey(InputIntent.tap(0xFF08, macKeyCode: 51), label: KeyHold.backspaceLabel) // Backspace
    }

    // Turn off autocorrect and autocapitalization: text goes straight to the Mac, which is where it gets processed.
    public var autocorrectionType: UITextAutocorrectionType = .no
    public var autocapitalizationType: UITextAutocapitalizationType = .none
    public var spellCheckingType: UITextSpellCheckingType = .no
    public var smartQuotesType: UITextSmartQuotesType = .no
    public var smartDashesType: UITextSmartDashesType = .no
}
/// Target of `CADisplayLink`, holding the view weakly (the display link strongly retains its target).
private final class DisplayLinkProxy: NSObject {
    private weak var view: ScreonView?

    init(_ view: ScreonView) {
        self.view = view
    }

    @MainActor @objc func tick(_ link: CADisplayLink) {
        guard let view else {
            link.invalidate()
            return
        }
        view.displayLinkTick(link)
    }
}

// MARK: - iPad pointer, pencil double tap

extension ScreonView: UIPointerInteractionDelegate, UIPencilInteractionDelegate {
    /// Hides the iPad's round pointer over the Mac screen: the Mac's cursor (drawn locally or by the server) already follows the mouse, and two
    /// overlapping cursors would only confuse. In view-only mode or with the Mac cursor off, keep the iPad pointer so you can tell where the mouse is.
    public func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        acceptsRemoteInput && showsRemoteCursor ? .hidden() : nil
    }

    public func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        guard acceptsRemoteInput else { return }
        onPencilDoubleTap?()
    }
}
#endif
