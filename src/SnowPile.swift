import AppKit

/// Snow that stopped being on a window and went back into the air.
struct ReleasedSnow {
    /// Global AppKit coordinates, on top of where the column was.
    var point: CGPoint
    var mass: CGFloat
}

/// A horizontal surface that is not a window: the top edge of the Dock or the
/// bottom edge of a display. Snow settles on it exactly like a window's top edge.
struct PileSurface {
    enum Kind: Hashable {
        case dock
        case screenBottom
    }

    let kind: Kind
    /// Global AppKit rect. `maxY` is the line snow lands on; `minX` and `width`
    /// give the span. Only the top edge and the width are used.
    let frame: CGRect
}

/// A snowball the user gathered from a settled pile. Coordinates are global
/// AppKit, and `radius` grows as it rolls through snow.
struct Snowball {
    var x: CGFloat
    var y: CGFloat
    var radius: CGFloat
    var vx: CGFloat = 0
    var vy: CGFloat = 0
    var held: Bool = false
    var settled: Bool = false
    var restingWindow: CGWindowID? = nil
    var restingKind: PileSurface.Kind? = nil
}

/// Three stacked balls that became a snowman. `y` is the ground line under it.
struct Snowman {
    var x: CGFloat
    var y: CGFloat
    var scale: CGFloat
}

/// A clay lamp on a window's top edge. Positions are recomputed from the current
/// visible edge intervals, so a diya follows its window and vanishes when it closes.
struct Diya {
    var x: CGFloat
    /// Global AppKit y of the edge the diya sits on.
    var y: CGFloat
    /// A stable phase for this diya's flame flicker.
    var seed: UInt32
}

/// A decorated Christmas tree dragged onto an edge. `y` is its base and `relativeX`
/// keeps it in the same place on a window as that window moves.
struct Tree {
    var x: CGFloat
    var y: CGFloat
    var restingWindow: CGWindowID? = nil
    var restingKind: PileSurface.Kind? = nil
    var relativeX: CGFloat = 0
}

/// One window's worth of settled snow: a height map in ~3 pt columns, with x
/// measured from the window's left edge so the pile rides along when the window
/// moves.
final class SnowPile {

    static let columnWidth: CGFloat = 3
    /// A drift deeper than this would swallow the window's title bar.
    static let maximumHeight: CGFloat = 20
    /// The tallest a drift may ever get, approached during a focus session.
    static let focusMaximumHeight: CGFloat = 28
    /// Faster than this and the snow is flung off instead of following the window.
    static let releaseSpeed: CGFloat = 700

    let windowNumber: CGWindowID
    private(set) var frame: CGRect
    private(set) var columns: [CGFloat]
    /// Per-column visibility: a column is hidden when a window in front of this
    /// one covers that part of the top edge, so snow neither settles nor draws there.
    private(set) var visibleColumns: [Bool]
    /// Current drift cap: 20 normally, up to 28 while a focus session builds.
    var heightLimit: CGFloat = SnowPile.maximumHeight
    private(set) var velocityX: CGFloat = 0
    private(set) var velocityY: CGFloat = 0

    init(id: CGWindowID, frame: CGRect) {
        windowNumber = id
        self.frame = frame
        columns = Array(repeating: 0, count: SnowPile.columnCount(for: frame.width))
        visibleColumns = Array(repeating: true, count: columns.count)
    }

    convenience init(window: TrackedWindow) {
        self.init(id: window.number, frame: window.frame)
    }

    static func columnCount(for width: CGFloat) -> Int {
        max(1, min(4096, Int((width / columnWidth).rounded(.up))))
    }

    var speed: CGFloat { (velocityX * velocityX + velocityY * velocityY).squareRoot() }
    var isEmpty: Bool { !columns.contains { $0 > 0.05 } }
    var mass: CGFloat { columns.reduce(0, +) }

    /// Follow the window. Velocity is measured here so the store can decide to
    /// throw the snow off without keeping its own history.
    func move(to newFrame: CGRect, dt: CGFloat) {
        if dt > 0.001 {
            velocityX = (newFrame.minX - frame.minX) / dt
            velocityY = (newFrame.minY - frame.minY) / dt
        } else {
            velocityX = 0
            velocityY = 0
        }
        if abs(newFrame.width - frame.width) > 0.5, newFrame.width > 0 {
            let newCount = SnowPile.columnCount(for: newFrame.width)
            columns = SnowPile.resample(columns, to: newCount)
            visibleColumns = SnowPile.resampleBool(visibleColumns, to: newCount)
        }
        frame = newFrame
    }

    /// Resizing a window keeps the shape of the drift rather than dropping it.
    private static func resample(_ source: [CGFloat], to count: Int) -> [CGFloat] {
        guard !source.isEmpty, source.count > 1 else {
            return Array(repeating: source.first ?? 0, count: count)
        }
        var next = [CGFloat](repeating: 0, count: count)
        for index in 0..<count {
            let fraction = count > 1 ? CGFloat(index) / CGFloat(count - 1) : 0
            let sourceIndex = Int((fraction * CGFloat(source.count - 1)).rounded())
            next[index] = source[max(0, min(source.count - 1, sourceIndex))]
        }
        return next
    }

    private static func resampleBool(_ source: [Bool], to count: Int) -> [Bool] {
        guard !source.isEmpty, source.count > 1 else {
            return Array(repeating: source.first ?? true, count: count)
        }
        var next = [Bool](repeating: true, count: count)
        for index in 0..<count {
            let fraction = count > 1 ? CGFloat(index) / CGFloat(count - 1) : 0
            let sourceIndex = Int((fraction * CGFloat(source.count - 1)).rounded())
            next[index] = source[max(0, min(source.count - 1, sourceIndex))]
        }
        return next
    }

    func index(forRelativeX x: CGFloat) -> Int? {
        guard !columns.isEmpty else { return nil }
        let index = Int(x / SnowPile.columnWidth)
        guard index >= 0, index < columns.count else { return nil }
        return index
    }

    func height(atRelativeX x: CGFloat) -> CGFloat {
        guard let index = index(forRelativeX: x) else { return 0 }
        return columns[index]
    }

    /// Global y of the snow surface at a relative x.
    func surface(atRelativeX x: CGFloat) -> CGFloat {
        frame.maxY + height(atRelativeX: x)
    }

    var isFull: Bool { columns.contains { $0 >= heightLimit - 0.05 } }

    /// Adds snow, tallest in the landing column and tapering into its neighbours so
    /// the pile grows as a drift rather than a spike. Returns false when the column
    /// is already at the cap, which lets the crystal keep falling.
    @discardableResult
    func add(atRelativeX x: CGFloat, mass: CGFloat) -> Bool {
        guard let index = index(forRelativeX: x) else { return false }
        guard columns[index] < heightLimit - 0.05 else { return false }

        let neighbours: [(Int, CGFloat)] = [(0, 0.5), (-1, 0.25), (1, 0.25)]
        for (offset, weight) in neighbours {
            let target = index + offset
            guard columns.indices.contains(target) else { continue }
            columns[target] = min(heightLimit, columns[target] + mass * weight)
        }
        // Smooth neighbouring columns so the drift reads as round and soft rather
        // than a row of spikes.
        smoothColumns()
        return true
    }

    func melt(_ amount: CGFloat) {
        guard amount > 0 else { return }
        for index in columns.indices where columns[index] > 0 {
            columns[index] = max(0, columns[index] - amount)
        }
    }

    /// Lowers every visible column whose centre falls within `range` (global x) by
    /// `amount`, returning those columns and the heights they had before. The
    /// cleaner uses the returned heights to decide what to flick into the air.
    func lower(inGlobalX range: ClosedRange<CGFloat>, by amount: CGFloat) -> [(x: CGFloat, height: CGFloat)] {
        guard amount > 0, !columns.isEmpty else { return [] }
        var removed: [(x: CGFloat, height: CGFloat)] = []
        let width = SnowPile.columnWidth
        for index in columns.indices {
            let x = frame.minX + CGFloat(index) * width + width / 2
            guard range.contains(x) else { continue }
            guard visibleColumns.indices.contains(index), visibleColumns[index] else { continue }
            let before = columns[index]
            guard before > 0 else { continue }
            columns[index] = max(0, before - amount)
            removed.append((x, before))
        }
        return removed
    }

    /// Recompute which columns are visible, given the windows in front of this one.
    func updateVisibleColumns(occluders: [TrackedWindow]) {
        guard visibleColumns.count == columns.count else {
            visibleColumns = Array(repeating: true, count: columns.count)
            return
        }
        for j in columns.indices {
            let x = frame.minX + CGFloat(j) * SnowPile.columnWidth + SnowPile.columnWidth / 2
            let point = CGPoint(x: x, y: frame.maxY)
            var occluded = false
            for occ in occluders {
                if occ.frame.contains(point) {
                    occluded = true
                    break
                }
            }
            visibleColumns[j] = !occluded
        }
    }

    private func smoothColumns() {
        guard columns.count > 2 else { return }
        var next = columns
        for i in 1..<(columns.count - 1) {
            next[i] = columns[i - 1] * 0.15 + columns[i] * 0.7 + columns[i + 1] * 0.15
            if next[i] > heightLimit { next[i] = heightLimit }
            if next[i] < 0 { next[i] = 0 }
        }
        columns = next
    }
}

/// Owns every pile on one screen and answers the two questions the simulation
/// asks: "may this crystal land, and where?" and "what should the overlay draw?".
final class PileStore {

    private var piles: [CGWindowID: SnowPile] = [:]
    /// Front-to-back, as CoreGraphics reports it.
    private(set) var windows: [TrackedWindow] = []
    private var released: [ReleasedSnow] = []
    private var lastRefresh: CFTimeInterval = 0
    private var changed = false

    /// Piles that are not attached to a window: the Dock and the bottom of the
    /// screen. Keyed by kind so there is at most one of each.
    private var surfacePiles: [PileSurface.Kind: SnowPile] = [:]
    /// Where the app thinks the Dock's top edge is, for the diagnostic line.
    private(set) var dockEdge: (minX: CGFloat, maxX: CGFloat, y: CGFloat)?
    /// Set from the settings; `PileView` draws the green line while this is on.
    var showDockEdge = false

    /// Snow on more than a couple of dozen windows is invisible, so cap it.
    private let maximumPiles = 28

    /// Reserved window numbers for the synthetic surfaces. They are far above any
    /// real `CGWindowID`, so they can never collide with a window.
    private static func surfaceID(_ kind: PileSurface.Kind) -> CGWindowID {
        switch kind {
        case .dock: return 0xFFFF_FFF0
        case .screenBottom: return 0xFFFF_FFF1
        }
    }

    /// True only when there is nothing to draw on any surface. Dock and
    /// screen-bottom piles count too, so the overlay's sparkle and redraw timer keeps
    /// running when no window pile exists.
    /// True only when there is nothing to draw on any surface or in the air.
    var isEmpty: Bool {
        let noSnow = piles.values.allSatisfy { $0.isEmpty } && surfacePiles.values.allSatisfy { $0.isEmpty }
        return noSnow && balls.isEmpty && snowmen.isEmpty && trees.isEmpty
    }
    var pileCount: Int { piles.count }

    /// Global rect of the display this store belongs to, used for the cleaner's exit
    /// and for keeping snowballs on screen.
    var screenBounds: CGRect = .zero
    /// The cleaner vehicle. Drawn by `PileView`, driven from `IceView`.
    lazy var cleaner = Cleaner(store: self)
    private var flickClock: CGFloat = 0

    // Phase 4 — snowballs and snowmen.
    private(set) var balls: [Snowball] = []
    private(set) var snowmen: [Snowman] = []
    private(set) var trees: [Tree] = []
    private var heldBallIndex: Int? = nil
    private var heldSnowmanIndex: Int? = nil
    private var heldTreeIndex: Int? = nil
    private var dragHistory: [(point: CGPoint, time: CGFloat)] = []
    private var dragOffset: CGPoint = .zero
    private let maxBalls = 14
    private let maxSnowmen = 6
    private let maxTrees = 4
    /// Strands of lights along window edges; set from the settings.
    var showChristmasLights = false
    /// Diwali decorations, set from the config. Diyas are computed from the live
    /// window list, so they follow movement and disappear with their window.
    private(set) var showDiyas = false
    private(set) var showRangoli = false
    /// Warm bulb palette while the Diwali weather is selected.
    private(set) var warmLights = false
    private var diyaSuppressed = false

    /// Something in this store needs a redraw while the window list changes.
    var showsDiwaliDecor: Bool { (showDiyas && !diyaSuppressed) || showRangoli }
    /// Flames and the rangoli shimmer animate unless Reduce Motion is on.
    var animatedDecoration: Bool { showsDiwaliDecor && !reduceMotion }

    /// Applies the Diwali settings. Clearing the diyas is undone by changing the
    /// diya toggle, so "Clear Objects" really removes them instead of having them
    /// reappear on the next refresh.
    func configureDiwali(diyas: Bool, rangoli: Bool, warmPalette: Bool) {
        if diyas != showDiyas { diyaSuppressed = false }
        showDiyas = diyas
        showRangoli = rangoli
        warmLights = warmPalette
    }
    /// Set from the config: suppress cosmetic flicking and sparkle.
    var reduceMotion = false
    /// Set from the config: 0…1, raises every pile's cap during a focus session.
    var focusBoost: CGFloat = 0

    var hasMovingObjects: Bool { balls.contains { !$0.settled && !$0.held } }

    /// Rebuilds the window list and updates, drops or flicks away piles accordingly.
    ///
    /// - Parameters:
    ///   - windows: front-to-back windows intersecting this screen.
    ///   - now: used to measure window movement speed.
    ///   - melt: slow melt lets existing piles shrink instead of lasting forever.
    func refresh(windows: [TrackedWindow], surfaces: [PileSurface] = [], now: CFTimeInterval, melt: Bool) {
        let dt = lastRefresh > 0 ? max(0, min(0.5, CGFloat(now - lastRefresh))) : 0
        lastRefresh = now
        self.windows = windows

        let alive = Set(windows.map { $0.number })
        for (number, pile) in piles where !alive.contains(number) {
            release(pile)
            piles.removeValue(forKey: number)
            changed = true
        }

        var frontWindows: [TrackedWindow] = []
        for window in windows {
            if window.isFullScreen {
                if let pile = piles.removeValue(forKey: window.number) {
                    release(pile)
                    changed = true
                }
                frontWindows.append(window)
                continue
            }
            if let pile = piles[window.number] {
                pile.move(to: window.frame, dt: dt)
                pile.updateVisibleColumns(occluders: frontWindows)
                if pile.speed > SnowPile.releaseSpeed {
                    // Flicked away: the snow keeps falling where the window left it.
                    release(pile)
                    piles.removeValue(forKey: window.number)
                    changed = true
                }
            } else if piles.count < maximumPiles, window.frame.width >= 160 {
                let newPile = SnowPile(window: window)
                newPile.updateVisibleColumns(occluders: frontWindows)
                piles[window.number] = newPile
            }
            frontWindows.append(window)
        }

        // Dock and screen-bottom surfaces. They are updated after the windows so
        // a flake still lands on the front-most window first, and are occluded by
        // every window so snow never appears on a Dock part a window covers.
        var seen: Set<PileSurface.Kind> = []
        for surface in surfaces {
            seen.insert(surface.kind)
            if let pile = surfacePiles[surface.kind] {
                pile.move(to: surface.frame, dt: dt)
                pile.updateVisibleColumns(occluders: windows)
            } else {
                let pile = SnowPile(id: PileStore.surfaceID(surface.kind), frame: surface.frame)
                pile.updateVisibleColumns(occluders: windows)
                surfacePiles[surface.kind] = pile
            }
            if surface.kind == .dock {
                dockEdge = (surface.frame.minX, surface.frame.maxX, surface.frame.maxY)
            }
        }
        let removed = surfacePiles.keys.filter { !seen.contains($0) }
        for kind in removed {
            if let pile = surfacePiles.removeValue(forKey: kind) {
                release(pile)
                changed = true
            }
        }
        if !seen.contains(.dock) { dockEdge = nil }

        let limit = SnowPile.maximumHeight
            + (SnowPile.focusMaximumHeight - SnowPile.maximumHeight) * min(1, max(0, focusBoost))
        for pile in piles.values { pile.heightLimit = limit }
        for pile in surfacePiles.values { pile.heightLimit = limit }

        // Under Reduce Motion there is no decoration timer, so the window refresh is
        // what keeps diyas following their windows. With the timer running, this
        // would only cause duplicate full-screen redraws.
        if showsDiwaliDecor && reduceMotion { changed = true }

        if melt {
            let amount = 0.55 * CGFloat(max(dt, 1.0 / 120.0))
            for pile in piles.values {
                pile.melt(amount)
            }
            for pile in surfacePiles.values {
                pile.melt(amount)
            }
            changed = true
        }
    }

    /// Called once per crystal per frame. `fromY`/`toY` are global AppKit y values,
    /// so a downward fall means `fromY > toY`.
    ///
    /// Returns true when the crystal stopped on a window and should be respawned.
    func trySettle(globalX: CGFloat, fromY: CGFloat, toY: CGFloat, radius: CGFloat) -> Bool {
        let inset: CGFloat = 4
        for window in windows {
            guard globalX >= window.frame.minX + inset,
                  globalX <= window.frame.maxX - inset
            else { continue }

            let top = window.frame.maxY
            guard fromY >= top, toY <= top, toY >= window.frame.minY else { continue }
            guard let pile = piles[window.number] else { continue }

            let relativeX = globalX - window.frame.minX
            guard let columnIndex = pile.index(forRelativeX: relativeX) else { continue }
            guard pile.visibleColumns.indices.contains(columnIndex), pile.visibleColumns[columnIndex] else { continue }

            let landed = pile.add(atRelativeX: relativeX, mass: min(1.6, 0.35 + radius * 0.12))
            changed = true
            // Even a full column stops the crystal: it has hit the drift.
            return landed || pile.isFull
        }

        // No window caught it: try the Dock, then the bottom of the screen. The
        // Dock is higher, so check it first.
        for kind in [PileSurface.Kind.dock, .screenBottom] {
            guard let pile = surfacePiles[kind] else { continue }
            let frame = pile.frame
            guard globalX >= frame.minX, globalX <= frame.maxX else { continue }
            let top = frame.maxY
            guard fromY >= top, toY <= top else { continue }

            let relativeX = globalX - frame.minX
            guard let columnIndex = pile.index(forRelativeX: relativeX) else { continue }
            guard pile.visibleColumns.indices.contains(columnIndex), pile.visibleColumns[columnIndex] else { continue }

            let landed = pile.add(atRelativeX: relativeX, mass: min(1.6, 0.35 + radius * 0.12))
            changed = true
            return landed || pile.isFull
        }
        return false
    }

    /// Piles for the overlay to draw, in global AppKit coordinates.
    func drawablePiles() -> [(frame: CGRect, columns: [CGFloat], visible: [Bool])] {
        var result = piles.values.compactMap { pile -> (frame: CGRect, columns: [CGFloat], visible: [Bool])? in
            pile.isEmpty ? nil : (pile.frame, pile.columns, pile.visibleColumns)
        }
        result.append(contentsOf: surfacePiles.values.compactMap { pile -> (frame: CGRect, columns: [CGFloat], visible: [Bool])? in
            pile.isEmpty ? nil : (pile.frame, pile.columns, pile.visibleColumns)
        })
        return result
    }

    // MARK: - Cleaner

    func startCleaner() {
        guard !cleaner.isRunning else { return }
        cleaner.start()
    }

    func updateCleaner(_ dt: CGFloat) {
        cleaner.update(dt)
    }

    /// The edges worth cleaning right now: the Dock, the screen bottom and every
    /// window that has snow on it, lowest first so the plow climbs.
    func cleanerTargets() -> [Cleaner.Target] {
        var targets: [Cleaner.Target] = []
        if let dock = surfacePiles[.dock], !dock.isEmpty { targets.append(.dock) }
        if let bottom = surfacePiles[.screenBottom], !bottom.isEmpty { targets.append(.screenBottom) }
        let windows = piles
            .filter { !$0.value.isEmpty }
            .sorted { $0.value.frame.maxY < $1.value.frame.maxY }
            .map { Cleaner.Target.window($0.key) }
        targets.append(contentsOf: windows)
        return targets
    }

    func windowPile(_ id: CGWindowID) -> SnowPile? { piles[id] }
    func surfacePile(_ kind: PileSurface.Kind) -> SnowPile? { surfacePiles[kind] }

    /// True when `point` sits in the top 40 pt of a tracked window — the strip a
    /// title-bar drag starts from. Only window geometry is read, as everywhere else.
    func isOnWindowTitleBar(_ point: CGPoint, within height: CGFloat = 40) -> Bool {
        for window in windows {
            let frame = window.frame
            if point.x >= frame.minX, point.x <= frame.maxX,
               point.y <= frame.maxY, point.y >= frame.maxY - height {
                return true
            }
        }
        return false
    }

    /// Total settled snow, used by the automatic cleaner's threshold.
    var totalMass: CGFloat {
        piles.values.reduce(0) { $0 + $1.mass } + surfacePiles.values.reduce(0) { $0 + $1.mass }
    }

    /// Lowers settled snow along an edge the cleaner has just driven over and
    /// flicks a little of it back into the air.
    func cleanerSweep(pile: SnowPile, fromX: CGFloat, toX: CGFloat, dt: CGFloat) {
        let range = min(fromX, toX)...max(fromX, toX)
        let removed = pile.lower(inGlobalX: range, by: 150 * dt + 0.3)
        guard !removed.isEmpty else { return }
        changed = true
        flickClock += dt
        if !reduceMotion, flickClock >= 0.08, let spot = removed.first(where: { $0.height > 0.9 }) {
            flickClock = 0
            released.append(ReleasedSnow(
                point: CGPoint(x: spot.x, y: pile.frame.maxY + spot.height),
                mass: min(3, spot.height)
            ))
        }
    }

    // MARK: - Snowballs and snowmen

    func containsObject(at point: CGPoint) -> Bool {
        for snowman in snowmen where snowmanContains(snowman, point) { return true }
        for tree in trees where treeContains(tree, point) { return true }
        for ball in balls where distance(point, CGPoint(x: ball.x, y: ball.y)) <= ball.radius + 3 { return true }
        return false
    }

    /// Starts a drag. Returns true when the drag grabbed a ball, grabbed a snowman
    /// or gathered enough snow on an edge to form a new ball.
    @discardableResult
    func beginDrag(at point: CGPoint, time: CGFloat) -> Bool {
        for i in snowmen.indices.reversed() where snowmanContains(snowmen[i], point) {
            heldSnowmanIndex = i
            dragOffset = CGPoint(x: point.x - snowmen[i].x, y: point.y - snowmen[i].y)
            changed = true
            return true
        }
        for i in trees.indices.reversed() where treeContains(trees[i], point) {
            heldTreeIndex = i
            dragOffset = CGPoint(x: point.x - trees[i].x, y: point.y - trees[i].y)
            changed = true
            return true
        }
        for i in balls.indices.reversed() where distance(point, CGPoint(x: balls[i].x, y: balls[i].y)) <= balls[i].radius + 3 {
            heldBallIndex = i
            balls[i].held = true
            balls[i].settled = false
            balls[i].vx = 0
            balls[i].vy = 0
            dragOffset = CGPoint(x: point.x - balls[i].x, y: point.y - balls[i].y)
            dragHistory = [(point, time)]
            changed = true
            return true
        }

        // Dragging straight through a settled pile gathers a new ball.
        let gained = gatherSnow(at: point, radius: 12, amount: 3)
        guard gained > 0.4 else { return false }
        let radius = min(16, 5 + gained * 0.5)
        var ball = Snowball(x: point.x, y: point.y, radius: radius)
        ball.held = true
        if balls.count >= maxBalls { balls.removeFirst() }
        balls.append(ball)
        heldBallIndex = balls.count - 1
        dragOffset = .zero
        dragHistory = [(point, time)]
        changed = true
        return true
    }

    func drag(to point: CGPoint, time: CGFloat) {
        if let i = heldTreeIndex, trees.indices.contains(i) {
            trees[i].x = point.x - dragOffset.x
            trees[i].y = point.y - dragOffset.y
            trees[i].restingWindow = nil
            trees[i].restingKind = nil
            changed = true
            return
        }
        if let i = heldSnowmanIndex, snowmen.indices.contains(i) {
            snowmen[i].x = point.x - dragOffset.x
            snowmen[i].y = point.y - dragOffset.y
            changed = true
            return
        }
        guard let i = heldBallIndex, balls.indices.contains(i) else { return }
        let target = CGPoint(x: point.x - dragOffset.x, y: point.y - dragOffset.y)
        let previous = CGPoint(x: balls[i].x, y: balls[i].y)
        let travel = distance(previous, target)
        let steps = max(1, min(24, Int(travel / 6)))
        for step in 1...steps {
            let fraction = CGFloat(step) / CGFloat(steps)
            let sample = CGPoint(
                x: previous.x + (target.x - previous.x) * fraction,
                y: previous.y + (target.y - previous.y) * fraction
            )
            let gained = gatherSnow(at: sample, radius: max(6, balls[i].radius), amount: 1.4)
            if gained > 0 {
                balls[i].radius = min(34, balls[i].radius + gained * 0.3)
            }
        }
        balls[i].x = target.x
        balls[i].y = target.y
        dragHistory.append((point, time))
        while dragHistory.count > 8 { dragHistory.removeFirst() }
        changed = true
    }

    func endDrag(at point: CGPoint, time: CGFloat) {
        if let i = heldTreeIndex, trees.indices.contains(i) {
            attachTree(at: i)
        }
        if let i = heldBallIndex, balls.indices.contains(i) {
            balls[i].held = false
            if dragHistory.count >= 2, let first = dragHistory.first, let last = dragHistory.last {
                let dt = max(0.02, last.time - first.time)
                balls[i].vx = clamp((last.point.x - first.point.x) / dt, -900, 900)
                balls[i].vy = clamp((last.point.y - first.point.y) / dt, -900, 900)
            }
            changed = true
        }
        heldBallIndex = nil
        heldSnowmanIndex = nil
        heldTreeIndex = nil
        dragHistory.removeAll(keepingCapacity: true)
    }

    /// Simple gravity plus resting: snowballs sit on a window top edge, the Dock or
    /// the screen bottom, or on another settled ball, and fall when that support goes.
    func updateObjects(_ dt: CGFloat) {
        guard dt > 0 else { return }
        updateTrees()
        guard !balls.isEmpty else { return }
        let gravity: CGFloat = 1600
        let bounds = screenBounds

        for i in balls.indices where !balls[i].held {
            if balls[i].settled && supportExists(for: i) { continue }
            balls[i].settled = false
            balls[i].vy -= gravity * dt
            balls[i].x += balls[i].vx * dt
            balls[i].y += balls[i].vy * dt
            balls[i].vx *= 0.998
            if bounds != .zero {
                let r = balls[i].radius
                if balls[i].x - r < bounds.minX {
                    balls[i].x = bounds.minX + r
                    balls[i].vx = abs(balls[i].vx) * 0.4
                } else if balls[i].x + r > bounds.maxX {
                    balls[i].x = bounds.maxX - r
                    balls[i].vx = -abs(balls[i].vx) * 0.4
                }
            }
            resolveRest(index: i)
            changed = true
        }
        detectSnowman()
    }

    /// `includeDiyas` is false for the automatic cleanup when interactive snow is
    /// turned off: that should not make the Diwali lamps disappear too.
    func clearObjects(includeDiyas: Bool = true) {
        let hadDiyas = includeDiyas && showDiyas && !diyaSuppressed && !windows.isEmpty
        guard !balls.isEmpty || !snowmen.isEmpty || !trees.isEmpty || hadDiyas else { return }
        balls.removeAll()
        snowmen.removeAll()
        trees.removeAll()
        if includeDiyas { diyaSuppressed = true }
        heldBallIndex = nil
        heldSnowmanIndex = nil
        heldTreeIndex = nil
        changed = true
    }

    /// A quick pointer sweep through loose snow brushes it off the edge.
    func brush(at point: CGPoint, speed: CGFloat) {
        guard speed > 900 else { return }
        for pile in allPiles where !pile.isEmpty {
            guard point.x >= pile.frame.minX - 12, point.x <= pile.frame.maxX + 12 else { continue }
            guard abs(point.y - pile.frame.maxY) < 34 else { continue }
            let range = (point.x - 12)...(point.x + 12)
            let removed = pile.lower(inGlobalX: range, by: 4)
            guard !removed.isEmpty else { continue }
            changed = true
            for spot in removed where spot.height > 0.8 {
                released.append(ReleasedSnow(
                    point: CGPoint(x: spot.x, y: pile.frame.maxY + spot.height),
                    mass: min(2, spot.height)
                ))
            }
        }
    }

    private var allPiles: [SnowPile] {
        Array(piles.values) + Array(surfacePiles.values)
    }

    private func gatherSnow(at point: CGPoint, radius: CGFloat, amount: CGFloat) -> CGFloat {
        var gained: CGFloat = 0
        for pile in allPiles where !pile.isEmpty {
            guard point.x >= pile.frame.minX - radius, point.x <= pile.frame.maxX + radius else { continue }
            guard abs(point.y - pile.frame.maxY) < 46 else { continue }
            let range = (point.x - radius)...(point.x + radius)
            let removed = pile.lower(inGlobalX: range, by: amount)
            gained += removed.reduce(0) { $0 + $1.height }
        }
        if gained > 0 { changed = true }
        return gained
    }

    private func supportExists(for i: Int) -> Bool {
        let ball = balls[i]
        if let id = ball.restingWindow, let pile = piles[id] {
            return ball.x >= pile.frame.minX && ball.x <= pile.frame.maxX
                && abs(ball.y - (pile.frame.maxY + ball.radius)) < 2
        }
        if let kind = ball.restingKind, let pile = surfacePiles[kind] {
            return ball.x >= pile.frame.minX && ball.x <= pile.frame.maxX
                && abs(ball.y - (pile.frame.maxY + ball.radius)) < 2
        }
        for j in balls.indices where j != i && !balls[j].held && balls[j].settled {
            let other = balls[j]
            if abs(ball.x - other.x) < (ball.radius + other.radius) * 0.75,
               abs(ball.y - (other.y + other.radius + ball.radius)) < 2 {
                return true
            }
        }
        return false
    }

    private func resolveRest(index i: Int) {
        let ball = balls[i]
        guard !ball.held else { return }
        var bestTop: CGFloat? = nil
        var bestWindow: CGWindowID? = nil
        var bestKind: PileSurface.Kind? = nil

        for (id, pile) in piles {
            guard ball.x >= pile.frame.minX, ball.x <= pile.frame.maxX else { continue }
            let top = pile.frame.maxY
            if ball.y - ball.radius <= top + 2, bestTop == nil || top > bestTop! {
                bestTop = top
                bestWindow = id
                bestKind = nil
            }
        }
        for (kind, pile) in surfacePiles {
            guard ball.x >= pile.frame.minX, ball.x <= pile.frame.maxX else { continue }
            let top = pile.frame.maxY
            if ball.y - ball.radius <= top + 2, bestTop == nil || top > bestTop! {
                bestTop = top
                bestWindow = nil
                bestKind = kind
            }
        }
        for j in balls.indices where j != i && !balls[j].held && balls[j].settled {
            let other = balls[j]
            guard abs(ball.x - other.x) < (ball.radius + other.radius) * 0.75 else { continue }
            let top = other.y + other.radius
            guard top <= ball.y + 1 else { continue }
            if ball.y - ball.radius <= top + 2, bestTop == nil || top > bestTop! {
                bestTop = top
                bestWindow = nil
                bestKind = nil
            }
        }

        if let top = bestTop {
            balls[i].y = top + ball.radius
            balls[i].vy = 0
            balls[i].settled = true
            balls[i].restingWindow = bestWindow
            balls[i].restingKind = bestKind
        } else {
            balls[i].settled = false
            balls[i].restingWindow = nil
            balls[i].restingKind = nil
        }
    }

    private func detectSnowman() {
        guard snowmen.count < maxSnowmen else { return }
        let settled = balls.indices.filter { balls[$0].settled && !balls[$0].held }
        guard settled.count >= 3 else { return }
        for a in settled {
            for b in settled where b != a {
                for c in settled where c != a && c != b {
                    let A = balls[a], B = balls[b], C = balls[c]
                    guard A.radius > B.radius + 1.5, B.radius > C.radius + 1.5 else { continue }
                    guard abs(A.x - B.x) < A.radius * 0.9, abs(B.x - C.x) < B.radius * 0.9 else { continue }
                    guard A.y < B.y, B.y < C.y else { continue }
                    let base = A.y - A.radius
                    let scale = min(1.8, max(0.7, A.radius / 16))
                    snowmen.append(Snowman(x: A.x, y: base, scale: scale))
                    for index in [a, b, c].sorted(by: >) { balls.remove(at: index) }
                    changed = true
                    return
                }
            }
        }
    }

    private func snowmanContains(_ snowman: Snowman, _ point: CGPoint) -> Bool {
        let scale = snowman.scale
        return abs(point.x - snowman.x) <= 30 * scale
            && point.y >= snowman.y
            && point.y <= snowman.y + 58 * scale
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = a.x - b.x
        let dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }

    private func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        min(high, max(low, value))
    }

    // MARK: - Decorations

    /// Window edges with the columns that are not hidden, for the light strands.
    func lightStrings() -> [(frame: CGRect, visible: [Bool])] {
        piles.values.map { (frame: $0.frame, visible: $0.visibleColumns) }
    }

    /// Diyas on the visible runs of each window's top edge. Evenly spaced, capped
    /// per window (6) and overall (24), and never placed in an occluded gap.
    func diyas() -> [Diya] {
        guard showDiyas, !diyaSuppressed else { return [] }
        let perWindow = 6
        let overall = 24
        let columnWidth = SnowPile.columnWidth
        var result: [Diya] = []
        result.reserveCapacity(overall)

        for window in windows {
            if result.count >= overall { break }
            guard window.frame.width >= 160,
                  let pile = piles[window.number],
                  !pile.visibleColumns.isEmpty
            else { continue }

            var index = 0
            var placed = 0
            while index < pile.visibleColumns.count, placed < perWindow, result.count < overall {
                guard pile.visibleColumns[index] else { index += 1; continue }
                let start = index
                while index < pile.visibleColumns.count, pile.visibleColumns[index] { index += 1 }
                let runLength = index - start
                let runWidth = CGFloat(runLength) * columnWidth
                guard runWidth >= 26 else { continue }

                let slots = min(perWindow - placed, max(1, Int(runWidth / 120)))
                for slot in 0..<slots {
                    let fraction = (CGFloat(slot) + 0.5) / CGFloat(slots)
                    let column = start + min(runLength - 1, Int(fraction * CGFloat(runLength)))
                    let x = window.frame.minX + CGFloat(column) * columnWidth + columnWidth / 2
                    let seed = window.number &* 2_654_435_761 &+ UInt32(truncatingIfNeeded: column)
                    result.append(Diya(x: x, y: window.frame.maxY, seed: seed))
                    placed += 1
                    if placed >= perWindow || result.count >= overall { break }
                }
            }
        }
        return result
    }

    func addChristmasTree() {
        guard trees.count < maxTrees else { return }
        let bounds = screenBounds
        let x = bounds == .zero ? 400 : bounds.midX
        let baseY = bounds == .zero ? 0 : bounds.minY
        trees.append(Tree(x: x, y: baseY))
        attachTree(at: trees.count - 1)
        changed = true
    }

    /// Trees follow the window or Dock they sit on, and drop to the nearest surface
    /// if that support disappears.
    private func updateTrees() {
        guard !trees.isEmpty else { return }
        for i in trees.indices {
            let oldX = trees[i].x
            let oldY = trees[i].y
            if let id = trees[i].restingWindow, let pile = piles[id] {
                trees[i].x = pile.frame.minX + trees[i].relativeX
                trees[i].y = pile.frame.maxY
            } else if let kind = trees[i].restingKind, let pile = surfacePiles[kind] {
                trees[i].x = min(max(trees[i].x, pile.frame.minX + 10), pile.frame.maxX - 10)
                trees[i].y = pile.frame.maxY
            } else {
                attachTree(at: i)
            }
            if abs(oldX - trees[i].x) > 0.01 || abs(oldY - trees[i].y) > 0.01 {
                changed = true
            }
        }
    }

    /// Snaps a tree to the surface whose edge is closest to where it was dropped.
    private func attachTree(at i: Int) {
        guard trees.indices.contains(i) else { return }
        let x = trees[i].x
        let dropY = trees[i].y
        var bestDelta: CGFloat = .greatestFiniteMagnitude
        var bestTop: CGFloat? = nil
        var bestWindow: CGWindowID? = nil
        var bestKind: PileSurface.Kind? = nil

        for (id, pile) in piles where x >= pile.frame.minX && x <= pile.frame.maxX {
            let top = pile.frame.maxY
            let delta = abs(top - dropY)
            if delta < bestDelta {
                bestDelta = delta
                bestTop = top
                bestWindow = id
                bestKind = nil
            }
        }
        for (kind, pile) in surfacePiles where x >= pile.frame.minX && x <= pile.frame.maxX {
            let top = pile.frame.maxY
            let delta = abs(top - dropY)
            if delta < bestDelta {
                bestDelta = delta
                bestTop = top
                bestWindow = nil
                bestKind = kind
            }
        }

        if let top = bestTop {
            trees[i].y = top
            trees[i].restingWindow = bestWindow
            trees[i].restingKind = bestKind
            if let id = bestWindow, let pile = piles[id] {
                trees[i].relativeX = x - pile.frame.minX
            }
        } else {
            trees[i].y = screenBounds == .zero ? dropY : screenBounds.minY
            trees[i].restingWindow = nil
            trees[i].restingKind = nil
        }
        changed = true
    }

    private func treeContains(_ tree: Tree, _ point: CGPoint) -> Bool {
        abs(point.x - tree.x) <= 26 && point.y >= tree.y - 4 && point.y <= tree.y + 84
    }

    func takeReleased() -> [ReleasedSnow] {
        defer { released.removeAll(keepingCapacity: true) }
        return released
    }

    /// True once after anything changed, so the overlay only redraws when needed.
    func consumeChange() -> Bool {
        defer { changed = false }
        return changed
    }

    private func release(_ pile: SnowPile) {
        let width = SnowPile.columnWidth
        for (index, height) in pile.columns.enumerated() where height > 0.25 {
            let x = pile.frame.minX + CGFloat(index) * width + width / 2
            released.append(ReleasedSnow(point: CGPoint(x: x, y: pile.frame.maxY), mass: height))
        }
    }
}
