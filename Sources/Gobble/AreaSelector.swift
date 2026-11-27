import AppKit

/// Full-screen overlay: drag an area or click a window.
@MainActor
final class AreaSelector {
    private var windows: [OverlayWindow] = []
    private var continuation: CheckedContinuation<CGRect?, Never>?
    private static var current: AreaSelector?

    /// Esc from anywhere, since the overlay can't always get keys itself.
    static func cancel() -> Bool {
        guard let c = current else { return false }
        c.finish(nil)
        return true
    }

    /// smart: hovering a window picks just its scrolling part
    static func pick(hint: String, smart: Bool = false) async -> CGRect? {
        current?.finish(nil)
        let s = AreaSelector()
        current = s
        return await withCheckedContinuation { c in
            s.continuation = c
            s.show(hint: hint, smart: smart)
        }
    }

    private func show(hint: String, smart: Bool) {
        let wins = WindowList.visible()
        for screen in NSScreen.screens {
            let w = OverlayWindow(screen: screen)
            let v = OverlayView(frame: CGRect(origin: .zero, size: screen.frame.size))
            v.screenOrigin = screen.frame.origin
            v.windows = wins
            v.smart = smart
            v.hint = screen == NSScreen.main ? hint : nil
            v.onDone = { [weak self] r in self?.finish(r) }
            v.siblings = { [weak self] in self?.windows.compactMap { $0.contentView as? OverlayView } ?? [] }
            w.contentView = v
            w.orderFrontRegardless()
            windows.append(w)
        }
        let mouse = NSEvent.mouseLocation
        let active = windows.first { $0.frame.contains(mouse) } ?? windows.first
        active?.makeKey()
        if let v = active?.contentView as? OverlayView { active?.makeFirstResponder(v); v.mouseMovedTo(mouse) }
        NSCursor.crosshair.set()
    }

    private func finish(_ r: CGRect?) {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        NSCursor.arrow.set()
        let c = continuation
        continuation = nil
        if AreaSelector.current === self { AreaSelector.current = nil }
        // let the overlay disappear before anything gets captured
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { c?.resume(returning: r) }
    }
}

/// A panel that never activates Gobble: activating would jump to whichever desktop the sketchbook is on.
final class OverlayWindow: NSPanel {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isReleasedWhenClosed = false
    }
    override var canBecomeKey: Bool { true }
}

final class OverlayView: NSView {
    var screenOrigin: CGPoint = .zero
    var windows: [WindowList.Win] = []
    var smart = false
    private var lastProbe: CGPoint?
    var hint: String?
    var onDone: ((CGRect?) -> Void)?
    var siblings: (() -> [OverlayView])?

    private var dragStart: CGPoint?   // global
    private var dragNow: CGPoint?
    private var hover: CGRect?        // global
    private var tracking: NSTrackingArea?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self)
        addTrackingArea(t)
        tracking = t
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    private var selection: CGRect? {
        guard let a = dragStart, let b = dragNow else { return nil }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    func mouseMovedTo(_ global: CGPoint) {
        guard let win = windows.first(where: { $0.frame.contains(global) }) else {
            hover = nil
            siblings?().forEach { $0.hover = nil; $0.needsDisplay = true }
            return
        }
        var r = win.frame
        if smart {
            // asking Accessibility is slowish, so only when the mouse really moved
            if let p = lastProbe, hypot(p.x - global.x, p.y - global.y) < 20, let h = hover, win.frame.contains(h) { return }
            lastProbe = global
            if let area = ScrollArea.at(global, pid: win.pid) { r = area.intersection(win.frame) }
        }
        hover = r
        siblings?().forEach { $0.hover = r; $0.needsDisplay = true }
    }

    override func mouseMoved(with e: NSEvent) { mouseMovedTo(NSEvent.mouseLocation); NSCursor.crosshair.set() }
    override func mouseDown(with e: NSEvent) { dragStart = NSEvent.mouseLocation; dragNow = dragStart }
    override func mouseDragged(with e: NSEvent) {
        dragNow = NSEvent.mouseLocation
        siblings?().forEach { $0.dragStart = dragStart; $0.dragNow = dragNow; $0.needsDisplay = true }
    }
    override func mouseUp(with e: NSEvent) {
        dragNow = NSEvent.mouseLocation
        if let s = selection, s.width > 6, s.height > 6 {
            onDone?(s.integral)
        } else if let h = hover {
            onDone?(h)
        } else {
            dragStart = nil; dragNow = nil
            needsDisplay = true
        }
    }
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 { onDone?(nil) }                                  // esc
        else if e.keyCode == 36, let h = hover { onDone?(h) }                // return takes the hovered window
        else if e.keyCode == 49 { onDone?(window?.screen?.frame) }           // space takes the whole screen
    }
    override func rightMouseDown(with e: NSEvent) { onDone?(nil) }

    private func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -screenOrigin.x, dy: -screenOrigin.y) }

    override func draw(_ dirty: NSRect) {
        let dim = NSColor(calibratedWhite: 0.08, alpha: 0.32)
        let focus: CGRect? = selection.map(local) ?? (dragStart == nil ? hover.map(local) : nil)

        let path = NSBezierPath(rect: bounds)
        if let f = focus { path.append(NSBezierPath(rect: f)); path.windingRule = .evenOdd }
        dim.setFill()
        path.fill()

        if let f = focus {
            Doodle.sketchRect(f.insetBy(dx: -3, dy: -3), color: NSColor(red: 1, green: 0.89, blue: 0.36, alpha: 1), width: 3.5, seed: 4)
            Doodle.sketchRect(f.insetBy(dx: -3, dy: -3), color: Ink.nsPencil, width: 1.6, seed: 9)
            if let s = selection {
                let scale = window?.screen?.backingScaleFactor ?? 2
                let label = "\(Int(s.width * scale)) × \(Int(s.height * scale))"
                Doodle.tag(label, at: CGPoint(x: f.minX, y: f.minY - 30), in: bounds)
            } else if dragStart == nil {
                Doodle.tag(smart ? "click to capture this scrolling part" : "click to take this window", at: CGPoint(x: f.minX + 6, y: f.maxY - 34), in: bounds)
            }
        }
        if let hint {
            Doodle.tag(hint, at: CGPoint(x: bounds.midX, y: bounds.maxY - 90), in: bounds, centered: true, size: 17)
        }
    }
}

/// Sketchy drawing for AppKit views.
enum Doodle {
    static func sketchRect(_ r: CGRect, color: NSColor, width: CGFloat, seed: Int) {
        var rng = Wobble(seed)
        let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        color.setStroke()
        for i in 0..<4 {
            let a = corners[i], b = corners[(i + 1) % 4]
            let p = NSBezierPath()
            p.lineWidth = width
            p.lineCapStyle = .round
            // overshoot the corners a touch, like a quick pen stroke
            let dx = b.x - a.x, dy = b.y - a.y
            let len = max(hypot(dx, dy), 1)
            let ux = dx / len, uy = dy / len
            let o: CGFloat = 4
            p.move(to: CGPoint(x: a.x - ux * o + rng.next() * 1.5, y: a.y - uy * o + rng.next() * 1.5))
            let mid = CGPoint(x: (a.x + b.x) / 2 + rng.next() * 2, y: (a.y + b.y) / 2 + rng.next() * 2)
            p.curve(to: CGPoint(x: b.x + ux * o + rng.next() * 1.5, y: b.y + uy * o + rng.next() * 1.5), controlPoint1: mid, controlPoint2: mid)
            p.stroke()
        }
    }

    static func tag(_ s: String, at p: CGPoint, in bounds: CGRect, centered: Bool = false, size: CGFloat = 13) {
        let attrs: [NSAttributedString.Key: Any] = [.font: Fonts.nsHand(size), .foregroundColor: Ink.nsPencil]
        let str = NSAttributedString(string: s, attributes: attrs)
        let ts = str.size()
        var box = CGRect(x: centered ? p.x - ts.width / 2 - 12 : p.x, y: p.y, width: ts.width + 24, height: ts.height + 8)
        box.origin.x = min(max(box.minX, bounds.minX + 8), bounds.maxX - box.width - 8)
        box.origin.y = min(max(box.minY, bounds.minY + 8), bounds.maxY - box.height - 8)
        Ink.nsPaper.setFill()
        NSBezierPath(roundedRect: box, xRadius: 9, yRadius: 9).fill()
        sketchRect(box.insetBy(dx: 2, dy: 2), color: Ink.nsPencil, width: 1.5, seed: Int(box.minX) % 50)
        str.draw(at: CGPoint(x: box.minX + 12, y: box.minY + 4))
    }
}
