import AppKit

/// A little snowplow that drives along the Dock and the top edges of windows,
/// lowering the settled snow as it passes and flicking a few crystals back into
/// the air. It is drawn entirely in code by `PileView`, so it works whether the
/// falling snow is drawn through Metal or Core Graphics.
final class Cleaner {

    enum State {
        case idle
        case cleaning
        case leaving
    }

    enum Target: Equatable {
        case dock
        case screenBottom
        case window(CGWindowID)
    }

    /// Speed along an edge, in points per second.
    static let speed: CGFloat = 320
    /// Half-width of the strip the blade clears, in points.
    static let blade: CGFloat = 26
    /// Drawn size. `PileView` uses these to lay the sprite out.
    static let width: CGFloat = 54
    static let height: CGFloat = 30

    private unowned let store: PileStore
    private(set) var state: State = .idle
    private(set) var position = CGPoint.zero
    private(set) var facing: CGFloat = 1
    /// Called when the cleaner reaches idle again, so the menu can re-enable.
    var onFinished: (() -> Void)?

    private var targets: [Target] = []
    private var targetIndex = 0
    private var direction: CGFloat = 1
    private var onRoute = false
    private var exitX: CGFloat = 0

    init(store: PileStore) {
        self.store = store
    }

    var isRunning: Bool { state != .idle }
    var isCleaning: Bool { state == .cleaning }

    /// Begins a run. With no piles it still drives across the bottom and off, so
    /// the action never looks broken.
    func start() {
        guard state == .idle else { return }
        targets = store.cleanerTargets()
        targetIndex = 0
        onRoute = false
        direction = 1
        facing = 1

        if let firstTarget = targets.first, let first = geometry(for: firstTarget) {
            position = CGPoint(x: first.minX - Cleaner.width * 0.5, y: first.y)
        } else {
            let bounds = store.screenBounds
            position = CGPoint(x: bounds.minX + Cleaner.width, y: bounds.minY)
        }
        state = .cleaning
    }

    func update(_ dt: CGFloat) {
        guard state != .idle, dt > 0 else { return }
        switch state {
        case .cleaning: stepCleaning(dt)
        case .leaving: stepLeaving(dt)
        case .idle: break
        }
    }

    private struct Geometry {
        let minX: CGFloat
        let maxX: CGFloat
        let y: CGFloat
        let pile: SnowPile
    }

    /// Resolved fresh every frame, so a window that moves or closes is handled
    /// without any stored index into the pile store.
    private func geometry(for target: Target) -> Geometry? {
        let pile: SnowPile?
        switch target {
        case .dock: pile = store.surfacePile(.dock)
        case .screenBottom: pile = store.surfacePile(.screenBottom)
        case .window(let id): pile = store.windowPile(id)
        }
        guard let pile, pile.frame.width > 1 else { return nil }
        return Geometry(minX: pile.frame.minX, maxX: pile.frame.maxX, y: pile.frame.maxY, pile: pile)
    }

    private func stepCleaning(_ dt: CGFloat) {
        // Skip targets whose window closed or whose Dock edge went away.
        var current: Geometry?
        while targetIndex < targets.count {
            if let found = geometry(for: targets[targetIndex]) {
                current = found
                break
            }
            targetIndex += 1
        }
        guard let current else {
            beginLeaving()
            return
        }

        // Follow the edge: a moved window's new y is picked up here.
        position.y = current.y
        let startX = current.minX - Cleaner.width * 0.5
        let endX = current.maxX + Cleaner.width * 0.5
        if !onRoute || position.x < startX - 2 {
            position.x = startX
            onRoute = true
        }

        let previousX = position.x
        var nextX = previousX + direction * Cleaner.speed * dt
        var finished = false
        if nextX >= endX {
            nextX = endX
            finished = true
        }
        position.x = nextX
        store.cleanerSweep(
            pile: current.pile,
            fromX: previousX - Cleaner.blade,
            toX: nextX + Cleaner.blade,
            dt: dt
        )

        if finished {
            onRoute = false
            targetIndex += 1
            if targetIndex >= targets.count {
                beginLeaving()
            }
        }
    }

    private func beginLeaving() {
        state = .leaving
        onRoute = false
        let bounds = store.screenBounds
        let goRight = bounds == .zero || position.x < bounds.midX
        direction = goRight ? 1 : -1
        facing = direction
        if bounds == .zero {
            exitX = position.x + direction * 400
        } else {
            exitX = goRight ? bounds.maxX + Cleaner.width + 40 : bounds.minX - Cleaner.width - 40
        }
    }

    private func stepLeaving(_ dt: CGFloat) {
        position.x += direction * Cleaner.speed * dt
        let reached = direction > 0 ? position.x >= exitX : position.x <= exitX
        if reached {
            state = .idle
            onFinished?()
        }
    }
}
