import AppKit

/// A borderless, transparent window that ignores every mouse event.
final class IceWindow: NSWindow {

    init(frame frameRect: NSRect, view: NSView, level: NSWindow.Level) {
        super.init(
            contentRect: frameRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        // Needed so the pile overlay can report the cursor while it briefly accepts
        // the mouse over a snowball.
        acceptsMouseMovedEvents = true
        isMovable = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        self.level = level
        contentView = view
        setFrame(frameRect, display: true)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
