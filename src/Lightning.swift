import CoreGraphics

// MARK: - Lightning bolt geometry

/// Generate a jagged lightning channel using midpoint displacement.
/// Returns points from top (y high in AppKit) to bottom (y low).
func makeLightningMain(
    topX: CGFloat,          // x origin near top of screen
    screenHeight: CGFloat,  // total screen height
    groundY: CGFloat,       // y where bolt terminates
    levels: Int = 5         // recursion depth
) -> [CGPoint] {
    // Start with a simple vertical line from top origin to ground
    var points: [CGPoint] = [
        CGPoint(x: topX, y: screenHeight * 0.15),
        CGPoint(x: topX, y: groundY)
    ]
    
    // Apply midpoint displacement recursively to create jaggedness
    for level in 1...levels {
        let factor = 0.5 * pow(0.5, Double(level - 1)) // offset halves each level
        let maxOffset = min(screenHeight, 300) * factor
        var newPoints: [CGPoint] = []
        
        for i in 0..<points.count - 1 {
            let p1 = points[i]
            let p2 = points[i + 1]
            
            // Add the original segment endpoints
            newPoints.append(p1)
            
            // Add midpoint with random offset if this is not the last level
            if level < points.count {
                let midX = (p1.x + p2.x) / 2 + CGFloat.random(in: -maxOffset...maxOffset)
                let midY = (p1.y + p2.y) / 2
                newPoints.append(CGPoint(x: midX, y: midY))
            }
        }
        
        // Don't add the last point here - it will be added as the start of the next iteration
        if !newPoints.isEmpty {
            points = newPoints
        }
    }
    
    // Ensure we end at groundY
    if points.last?.y != groundY {
        points.append(CGPoint(x: topX, y: groundY))
    }
    
    // Sort top-to-bottom (AppKit y increases downward) and deduplicate
    var deduped: [CGPoint] = []
    for p in points.sorted { $0.y < $1.y } {
        if deduped.isEmpty || abs(p.y - deduped.last!.y) > 1.0 {
            deduped.append(p)
        }
    }
    
    // Make sure we start at the top
    if deduped.first?.y != points.first?.y {
        deduped.insert(CGPoint(x: topX, y: screenHeight * 0.15), at: 0)
    }
    
    return deduped
}

/// Generate side branches off the main channel.
func makeLightningBranches(
    main: [CGPoint],        // main channel points
    screenHeight: CGFloat,
    maxBranches: Int = 5
) -> [(base: CGPoint, mid: CGPoint, tip: CGPoint)] {
    var result: [(base: CGPoint, mid: CGPoint, tip: CGPoint)] = []
    
    let count = min(maxBranches, max(1, main.count / 4))
    
    for _ in 0..<count {
        guard main.count > 4 else { break }
        let idx = Int.random(in: 2..<(main.count - 2))
        let base = main[idx]
        
        // Use the next point to determine direction
        let forward = main.count > idx + 1 ? main[idx + 1] : base
        let dy = forward.y - base.y
        let dx = forward.x - base.x
        let downAngle = atan2(dy, dx)
        
        // Fork angle varies ±25 degrees from downward direction
        let forkAngle = downAngle + CGFloat.random(in: -0.4...0.4)
        // Length is proportional to distance to ground, capped
        let length = min(dy * 0.5, screenHeight * 0.2)
        
        let midX = base.x + cos(forkAngle) * length * 0.6
        let midY = base.y + sin(forkAngle) * length * 0.6
        let tipX = base.x + cos(forkAngle) * length + CGFloat.random(in: -5...5)
        let tipY = base.y + sin(forkAngle) * length + CGFloat.random(in: -5...5)
        
        result.append((base: base, mid: CGPoint(x: midX, y: midY), tip: CGPoint(x: tipX, y: tipY)))
    }
    
    return result
}

/// Width tapering: exponential decay from core to tip
func makeLightningWidths(
    count: Int,             // number of width points
    core: CGFloat = 6.0,    // core width at base
    tip: CGFloat = 1.5      // width at tip
) -> [CGFloat] {
    return (0..<count).map { index in
        let t = CGFloat(index) / CGFloat(max(count - 1, 1))
        return core * pow(tip / core, t) + 0.5
    }
}

// MARK: - Type definitions for the renderer

/// A lightning bolt composed of a main channel, branches, and width tapering.
struct LightningBolt {
    let mainPoints: [CGPoint]      // Main channel geometry
    let branches: [(base: CGPoint, mid: CGPoint, tip: CGPoint)]  // Branch geometries
    let widths: [CGFloat]          // Width tapering per point
    
    // Duration constants for animation timing
    static let leaderDuration: TimeInterval = 0.07   // 70 ms leader
    static let reStrikeDuration: TimeInterval = 0.25 // 250 ms between re-strikes
    static let afterglowDuration: TimeInterval = 0.3   // 300 ms afterglow
}
