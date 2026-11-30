import AppKit

/// Pen strokes drawn over one screen: a transparent, click-through window covering
/// the presentation screen, above slideshows, on every Space (like LaserOverlay).
final class InkOverlay {
    private let window: NSPanel
    private let view = InkView()
    private var screenRect = CGRect.zero     // CG global coordinates of the covered screen

    init() {
        window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        // One below the laser dot, so the dot stays on top of the ink.
        window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.contentView = view
    }

    /// Redraws `strokes` (CG global points) over `screen`; hides the window when empty.
    func show(_ strokes: [[CGPoint]], on screen: CGRect) {
        guard !strokes.isEmpty else { hide(); return }
        if screen != screenRect || !window.isVisible {
            screenRect = screen
            let mainHeight = NSScreen.screens.first?.frame.height ?? 0
            window.setFrame(NSRect(x: screen.minX, y: mainHeight - screen.maxY, width: screen.width, height: screen.height), display: false)
        }
        view.origin = screen.origin
        view.strokes = strokes
        view.needsDisplay = true
        if !window.isVisible { window.orderFrontRegardless() }
    }

    func hide() {
        view.strokes = []
        window.orderOut(nil)
    }
}

private final class InkView: NSView {
    var strokes: [[CGPoint]] = []
    var origin = CGPoint.zero

    override var isFlipped: Bool { true }   // y down, like CG global coordinates

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.set()
        dirtyRect.fill()
        let color = NSColor(srgbRed: 1, green: 0.17, blue: 0.13, alpha: 0.95)
        color.setStroke()
        color.setFill()
        for s in strokes {
            let pts = s.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) }
            if pts.count == 1 {
                NSBezierPath(ovalIn: NSRect(x: pts[0].x - 2.5, y: pts[0].y - 2.5, width: 5, height: 5)).fill()
                continue
            }
            let path = NSBezierPath()
            path.lineWidth = 5
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: pts[0])
            for p in pts.dropFirst() { path.line(to: p) }
            path.stroke()
        }
    }
}
