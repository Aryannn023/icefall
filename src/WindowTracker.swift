import AppKit
import CoreGraphics

/// A normal, visible window belonging to another app, expressed in AppKit's
/// global coordinate space (origin bottom-left of the primary display, y up).
///
/// Note what is *not* here: titles, contents, or anything that would need Screen
/// Recording permission. `CGWindowListCopyWindowInfo` exposes bounds, layer,
/// owner PID and alpha without any privacy prompt; we only ever read those.
struct TrackedWindow {
    let number: CGWindowID
    let ownerPID: pid_t
    let frame: CGRect
    let alpha: CGFloat
    let isFullScreen: Bool
}

/// Reads the on-screen window list and converts it into something a snow physics
/// step can collide against.
///
/// The window list that CoreGraphics returns is front-to-back, which is exactly
/// the order needed to stop a flake at the first window it touches instead of
/// letting it settle on a window hidden behind another one.
final class WindowTracker {

    /// Windows smaller than this are popovers, tooltips, palettes and the like —
    /// nothing a flake should be able to visibly land on.
    static let minimumSize = CGSize(width: 120, height: 60)

    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private var primaryHeight: CGFloat = 0

    /// Updates the cached height of the primary display, which is the anchor for
    /// the CG (top-left) to AppKit (bottom-left) flip.
    private func refreshPrimaryHeight() {
        let primary = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first
        primaryHeight = primary?.frame.maxY ?? 0
    }

    /// Every ordinary window intersecting `screen`, front-most first.
    ///
    /// - Parameter screen: the screen the caller draws on. Coordinates stay
    ///   global so a window straddling two displays is handled by both overlays.
    func windows(on screen: CGRect) -> [TrackedWindow] {
        refreshPrimaryHeight()

        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        var result: [TrackedWindow] = []
        result.reserveCapacity(24)

        for info in raw {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let owner = info[kCGWindowOwnerPID as String] as? pid_t, owner != ownPID else { continue }
            guard let number = info[kCGWindowNumber as String] as? CGWindowID else { continue }

            let alpha = (info[kCGWindowAlpha as String] as? Double).map { CGFloat($0) } ?? 1
            guard alpha > 0.05 else { continue }

            guard let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { continue }

            guard cgRect.width >= Self.minimumSize.width,
                  cgRect.height >= Self.minimumSize.height,
                  cgRect.width.isFinite, cgRect.height.isFinite
            else { continue }

            // Flip: CG's y grows downwards from the top of the primary display,
            // AppKit's grows upwards from its bottom.
            let frame = CGRect(
                x: cgRect.minX,
                y: primaryHeight - cgRect.maxY,
                width: cgRect.width,
                height: cgRect.height
            )

            guard frame.intersects(screen) else { continue }

            result.append(
                TrackedWindow(
                    number: number,
                    ownerPID: owner,
                    frame: frame,
                    alpha: alpha,
                    isFullScreen: Self.coversWholeScreen(frame)
                )
            )
        }

        return result
    }

    /// True when another app has a layer-0 window covering a whole display, i.e. a
    /// full-screen app. Used to pause the snow while someone is watching a film or
    /// presenting.
    static func hasFullScreenApp() -> Bool {
        let primary = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first
        let primaryHeight = primary?.frame.maxY ?? 0
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for info in raw {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let owner = info[kCGWindowOwnerPID as String] as? pid_t, owner != ownPID else { continue }
            guard let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { continue }
            let frame = CGRect(
                x: cgRect.minX,
                y: primaryHeight - cgRect.maxY,
                width: cgRect.width,
                height: cgRect.height
            )
            if coversWholeScreen(frame) { return true }
        }
        return false
    }

    /// A full-screen app (or a maximised window that swallowed the menu bar)
    /// still has layer 0, but has no visible top edge to pile snow on.
    private static func coversWholeScreen(_ frame: CGRect) -> Bool {
        NSScreen.screens.contains { screen in
            let f = screen.frame
            return abs(frame.minX - f.minX) < 2
                && abs(frame.minY - f.minY) < 2
                && frame.width >= f.width - 2
                && frame.height >= f.height - 2
        }
    }
}
