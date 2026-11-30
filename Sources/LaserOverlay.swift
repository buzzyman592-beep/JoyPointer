import AppKit
import QuartzCore
import Darwin

/// The system cursor is drawn above every window, so the dot can't cover it: we hide
/// the cursor while the dot shows. CGDisplayHideCursor only works for the frontmost
/// app unless the connection sets "SetsCursorInBackground" — an undocumented
/// WindowServer property (no extra permission). Looked up at runtime: if a macOS
/// update removes it, the dot still works and the cursor just stays visible.
enum BackgroundCursor {
    private typealias DefaultConnection = @convention(c) () -> Int32
    private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32

    static let enabled: Bool = {
        let h = dlopen(nil, RTLD_NOW)
        guard let c = dlsym(h, "_CGSDefaultConnection"), let p = dlsym(h, "CGSSetConnectionProperty") else {
            log("cursor hiding unavailable (symbols not found); the cursor stays visible over the dot")
            return false
        }
        let cid = unsafeBitCast(c, to: DefaultConnection.self)()
        let err = unsafeBitCast(p, to: SetProperty.self)(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
        log("cursor hiding in background: \(err == 0 ? "enabled" : "failed (\(err))")")
        return err == 0
    }()
}

/// A red "laser" dot that follows the air pointer. A small borderless window that
/// ignores the mouse (clicks and hovers pass through), floats above full-screen
/// slideshows and joins every Space.
final class LaserOverlay {
    private static let size: CGFloat = 70     // 1.25x of the first version (56 / 18)
    private static let dot: CGFloat = 22.5
    private let window: NSPanel

    init() {
        window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.size, height: Self.size),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        // Above slideshow windows; shielding level is what screen-capture style overlays use.
        window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let view = NSView(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        view.wantsLayer = true
        let dot = CALayer()
        let inset = (Self.size - Self.dot) / 2
        dot.frame = CGRect(x: inset, y: inset, width: Self.dot, height: Self.dot)
        dot.cornerRadius = Self.dot / 2
        dot.backgroundColor = NSColor(srgbRed: 1, green: 0.12, blue: 0.1, alpha: 0.95).cgColor
        dot.borderColor = NSColor(srgbRed: 1, green: 0.75, blue: 0.7, alpha: 0.9).cgColor
        dot.borderWidth = 1.75
        dot.shadowColor = NSColor.red.cgColor
        dot.shadowOpacity = 0.9
        dot.shadowRadius = 11.25
        dot.shadowOffset = .zero
        view.layer?.addSublayer(dot)
        window.contentView = view
    }

    var isVisible: Bool { window.isVisible }

    /// `p` in CG global coordinates (origin top-left of the main display, y down).
    func show(at p: CGPoint) {
        move(to: p)
        if !window.isVisible { window.orderFrontRegardless() }
    }

    func move(to p: CGPoint) {
        // AppKit's global space has its origin at the bottom-left of the main (menu bar) screen.
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        let ns = NSPoint(x: p.x - Self.size / 2, y: mainHeight - p.y - Self.size / 2)
        window.setFrameOrigin(ns)
    }

    func hide() { window.orderOut(nil) }
}

/// Hides / shows the system cursor, keeping CGDisplayHideCursor and ShowCursor balanced.
/// Wanted while the red dot shows and after R stops tracking (see PresentationEngine).
final class CursorHider {
    private var hidden = false
    func setHidden(_ h: Bool) {
        guard h != hidden else { return }
        if h {
            guard BackgroundCursor.enabled else { return }
            CGDisplayHideCursor(CGMainDisplayID())
        } else {
            CGDisplayShowCursor(CGMainDisplayID())
        }
        hidden = h
    }
}
