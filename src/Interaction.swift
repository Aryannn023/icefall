import AppKit

/// Tracks the mouse with global and local monitors and routes drags to the pile
/// overlays. Only mouse events are monitored — never the keyboard. The overlay
/// windows stay click-through unless the current interaction mode (and, for the
/// default mode, the Option key) allows it, so other apps keep receiving clicks,
/// drags and scrolling.
final class InteractionController {

    /// The pile overlays, one per screen. Set after every scene rebuild.
    var views: [PileView] = []

    /// When the pointer may interact. Set from the settings before `isEnabled`.
    var mode: InteractionMode = .holdOption {
        didSet {
            guard isRunning else { return }
            if mode == .off {
                if draggingView != nil {
                    finishDrag(
                        at: NSEvent.mouseLocation,
                        time: CGFloat(CACurrentMediaTime()),
                        optionHeld: optionHeld
                    )
                }
                setClickThrough(true)
            } else {
                refreshHover(optionHeld: optionHeld)
            }
        }
    }

    var isEnabled = false {
        didSet {
            if isEnabled { start() } else { stop() }
        }
    }

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var safetyTimer: Timer?
    private var isRunning = false
    private var draggingView: PileView?
    private var lastPoint: CGPoint = .zero
    private var lastTime: CGFloat = 0
    private var lastBrush: CGFloat = 0

    private static let mask: NSEvent.EventTypeMask = [
        .mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp
    ]

    /// The current Option state, read without installing a keyboard monitor.
    private var optionHeld: Bool { NSEvent.modifierFlags.contains(.option) }

    private func allowsInteraction(optionHeld: Bool) -> Bool {
        switch mode {
        case .holdOption: return optionHeld
        case .always: return true
        case .off: return false
        }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        lastPoint = NSEvent.mouseLocation
        lastTime = CGFloat(CACurrentMediaTime())

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: Self.mask) { [weak self] event in
            self?.handle(event, local: false)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: Self.mask) { [weak self] event in
            guard let self else { return event }
            return self.handle(event, local: true) ? nil : event
        }

        // A move event may not reach us once an overlay starts accepting the mouse,
        // so poll the cursor and the Option state and restore click-through.
        let timer = Timer(timeInterval: 1.0 / 8.0, repeats: true) { [weak self] _ in
            self?.safetyTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        safetyTimer = timer
        refreshHover(optionHeld: optionHeld)
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        safetyTimer?.invalidate()
        safetyTimer = nil
        draggingView = nil
        setClickThrough(true)
    }

    deinit {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
    }

    // MARK: - Routing

    private func view(under point: CGPoint) -> PileView? {
        for view in views where view.overlayFrame.contains(point) {
            return view
        }
        return nil
    }

    private func setClickThrough(_ clickThrough: Bool) {
        for view in views where view.window?.ignoresMouseEvents != clickThrough {
            view.window?.ignoresMouseEvents = clickThrough
        }
    }

    private func refreshHover(optionHeld: Bool) {
        guard allowsInteraction(optionHeld: optionHeld) else {
            setClickThrough(true)
            return
        }
        let point = NSEvent.mouseLocation
        guard let target = view(under: point) else {
            setClickThrough(true)
            return
        }
        let over = target.store.containsObject(at: point)
        for candidate in views {
            let ignore = !(candidate === target && over)
            if candidate.window?.ignoresMouseEvents != ignore {
                candidate.window?.ignoresMouseEvents = ignore
            }
        }
    }

    private func safetyTick() {
        let option = optionHeld
        if draggingView != nil {
            // Option released mid-drag: finish the drag and never leave the overlay
            // accepting mouse events.
            if mode == .holdOption, !option {
                finishDrag(
                    at: NSEvent.mouseLocation,
                    time: CGFloat(CACurrentMediaTime()),
                    optionHeld: option
                )
            }
            return
        }
        refreshHover(optionHeld: option)
    }

    private func finishDrag(at point: CGPoint, time: CGFloat, optionHeld: Bool) {
        guard let target = draggingView else { return }
        target.store.endDrag(at: point, time: time)
        target.needsDisplay = true
        draggingView = nil
        refreshHover(optionHeld: optionHeld)
    }

    // MARK: - Events

    @discardableResult
    private func handle(_ event: NSEvent, local: Bool) -> Bool {
        let point = NSEvent.mouseLocation
        let time = CGFloat(event.timestamp)
        let option = event.modifierFlags.contains(.option)
        switch event.type {
        case .mouseMoved:
            handleMove(point: point, time: time, optionHeld: option)
            return false
        case .leftMouseDown:
            return handleDown(point: point, time: time, optionHeld: option)
        case .leftMouseDragged:
            return handleDrag(point: point, time: time, optionHeld: option)
        case .leftMouseUp:
            return handleUp(point: point, time: time, optionHeld: option)
        default:
            return false
        }
    }

    private func handleMove(point: CGPoint, time: CGFloat, optionHeld: Bool) {
        let dt = max(0.001, time - lastTime)
        let dx = point.x - lastPoint.x
        let dy = point.y - lastPoint.y
        let speed = (dx * dx + dy * dy).squareRoot() / dt
        lastPoint = point
        lastTime = time

        if draggingView == nil {
            // Brushing is the only per-move work; 30 Hz is plenty for a hand.
            if allowsInteraction(optionHeld: optionHeld), time - lastBrush > 1.0 / 30.0 {
                lastBrush = time
                if let target = view(under: point) {
                    target.store.brush(at: point, speed: speed)
                }
            }
            refreshHover(optionHeld: optionHeld)
        }
    }

    private func handleDown(point: CGPoint, time: CGFloat, optionHeld: Bool) -> Bool {
        guard allowsInteraction(optionHeld: optionHeld) else {
            refreshHover(optionHeld: optionHeld)
            return false
        }
        guard let target = view(under: point) else {
            refreshHover(optionHeld: optionHeld)
            return false
        }
        // A click in a window's title bar is almost always a window drag. Even in
        // Always mode it needs Option, so snow never blocks moving a window.
        if !optionHeld, target.store.isOnWindowTitleBar(point) {
            refreshHover(optionHeld: optionHeld)
            return false
        }
        if target.store.beginDrag(at: point, time: time) {
            draggingView = target
            target.window?.ignoresMouseEvents = false
            target.needsDisplay = true
            return true
        }
        refreshHover(optionHeld: optionHeld)
        return false
    }

    private func handleDrag(point: CGPoint, time: CGFloat, optionHeld: Bool) -> Bool {
        guard draggingView != nil else { return false }
        if mode == .holdOption, !optionHeld {
            // Option was released mid-drag: finish cleanly, then restore
            // click-through in `finishDrag`.
            finishDrag(at: point, time: time, optionHeld: optionHeld)
            return true
        }
        guard let target = draggingView else { return false }
        target.store.drag(to: point, time: time)
        target.needsDisplay = true
        return true
    }

    private func handleUp(point: CGPoint, time: CGFloat, optionHeld: Bool) -> Bool {
        guard draggingView != nil else { return false }
        finishDrag(at: point, time: time, optionHeld: optionHeld)
        return true
    }
}
