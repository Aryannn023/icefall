import AppKit

/// Snow that stopped being on a window and went back into the air.
struct ReleasedSnow {
    /// Global AppKit coordinates, on top of where the column was.
    var point: CGPoint
    var mass: CGFloat
}

/// One window's worth of settled snow: a height map in ~3 pt columns, with x
/// measured from the window's left edge so the pile rides along when the window
/// moves.
final class SnowPile {

    static let columnWidth: CGFloat = 3
    /// A drift deeper than this would swallow the window's title bar.
    static let maximumHeight: CGFloat = 9
    /// Faster than this and the snow is flung off instead of following the window.
    static let releaseSpeed: CGFloat = 700

    let windowNumber: CGWindowID
    private(set) var frame: CGRect
    private(set) var columns: [CGFloat]
    private(set) var velocityX: CGFloat = 0
    private(set) var velocityY: CGFloat = 0

    init(window: TrackedWindow) {
        windowNumber = window.number
        frame = window.frame
        columns = Array(repeating: 0, count: SnowPile.columnCount(for: window.frame.width))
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
            columns = SnowPile.resample(columns, to: SnowPile.columnCount(for: newFrame.width))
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

    var isFull: Bool { columns.contains { $0 >= SnowPile.maximumHeight - 0.05 } }

    /// Adds snow, tallest in the landing column and tapering into its neighbours so
    /// the pile grows as a drift rather than a spike. Returns false when the column
    /// is already at the cap, which lets the crystal keep falling.
    @discardableResult
    func add(atRelativeX x: CGFloat, mass: CGFloat) -> Bool {
        guard let index = index(forRelativeX: x) else { return false }
        guard columns[index] < SnowPile.maximumHeight - 0.05 else { return false }

        let neighbours: [(Int, CGFloat)] = [(0, 0.5), (-1, 0.25), (1, 0.25)]
        for (offset, weight) in neighbours {
            let target = index + offset
            guard columns.indices.contains(target) else { continue }
            columns[target] = min(SnowPile.maximumHeight, columns[target] + mass * weight)
        }
        return true
    }

    func melt(_ amount: CGFloat) {
        guard amount > 0 else { return }
        for index in columns.indices where columns[index] > 0 {
            columns[index] = max(0, columns[index] - amount)
        }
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

    /// Snow on more than a couple of dozen windows is invisible, so cap it.
    private let maximumPiles = 28

    var isEmpty: Bool { piles.isEmpty }
    var pileCount: Int { piles.count }

    /// Rebuilds the window list and updates, drops or flicks away piles accordingly.
    ///
    /// - Parameters:
    ///   - windows: front-to-back windows intersecting this screen.
    ///   - now: used to measure window movement speed.
    ///   - melt: slow melt lets existing piles shrink instead of lasting forever.
    func refresh(windows: [TrackedWindow], now: CFTimeInterval, melt: Bool) {
        let dt = lastRefresh > 0 ? max(0, min(0.5, CGFloat(now - lastRefresh))) : 0
        lastRefresh = now
        self.windows = windows

        let alive = Set(windows.map { $0.number })
        for (number, pile) in piles where !alive.contains(number) {
            release(pile)
            piles.removeValue(forKey: number)
            changed = true
        }

        for window in windows {
            if window.isFullScreen {
                if let pile = piles.removeValue(forKey: window.number) {
                    release(pile)
                    changed = true
                }
                continue
            }
            if let pile = piles[window.number] {
                pile.move(to: window.frame, dt: dt)
                if pile.speed > SnowPile.releaseSpeed {
                    // Flicked away: the snow keeps falling where the window left it.
                    release(pile)
                    piles.removeValue(forKey: window.number)
                    changed = true
                }
            } else if piles.count < maximumPiles, window.frame.width >= 160 {
                piles[window.number] = SnowPile(window: window)
            }
        }

        if melt {
            let amount = 0.55 * CGFloat(max(dt, 1.0 / 120.0))
            for pile in piles.values {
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

            let landed = pile.add(atRelativeX: globalX - window.frame.minX, mass: min(1.6, 0.35 + radius * 0.12))
            changed = true
            // Even a full column stops the crystal: it has hit the drift.
            return landed || pile.isFull
        }
        return false
    }

    /// Piles for the overlay to draw, in global AppKit coordinates.
    func drawablePiles() -> [(frame: CGRect, columns: [CGFloat])] {
        piles.values.compactMap { pile in
            pile.isEmpty ? nil : (pile.frame, pile.columns)
        }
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
