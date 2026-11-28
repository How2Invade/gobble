import AppKit
import ApplicationServices
import ScreenCaptureKit
import os

private let scrollLog = Logger(subsystem: "me.meetmangaonkar.gobble", category: "scroll")

enum Geo {
    /// height of the main display, both coordinate systems start from it
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// AppKit rect (origin bottom-left) -> CoreGraphics rect (origin top-left)
    static func toCG(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }
    static func toCocoa(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }
    static func screen(for r: CGRect) -> NSScreen? {
        NSScreen.screens.max { a, b in area(a.frame.intersection(r)) < area(b.frame.intersection(r)) }
    }
    static func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
}

enum CaptureError: LocalizedError {
    case noDisplay
    var errorDescription: String? {
        switch self {
        case .noDisplay: return "couldn't find that screen"
        }
    }
}

/// Screen capture, always leaving Gobble's own windows out.
final class ScreenCapturer {
    static let shared = ScreenCapturer()
    private var content: SCShareableContent?

    func refresh() async throws {
        content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    /// rect is in AppKit global coordinates
    func capture(_ rect: CGRect) async throws -> CGImage {
        if content == nil { try await refresh() }
        guard let content else { throw CaptureError.noDisplay }
        let cg = Geo.toCG(rect)
        guard let display = content.displays.max(by: { Geo.area($0.frame.intersection(cg)) < Geo.area($1.frame.intersection(cg)) }),
              Geo.area(display.frame.intersection(cg)) > 0
        else { throw CaptureError.noDisplay }

        let me = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
        let local = cg.intersection(display.frame).offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        let scale = CGFloat(filter.pointPixelScale)

        let cfg = SCStreamConfiguration()
        cfg.sourceRect = local
        cfg.width = Int((local.width * scale).rounded())
        cfg.height = Int((local.height * scale).rounded())
        cfg.showsCursor = false
        cfg.captureResolution = .best
        cfg.colorSpaceName = CGColorSpace.sRGB
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
    }

    func scale(for rect: CGRect) -> CGFloat {
        Geo.screen(for: rect)?.backingScaleFactor ?? 2
    }
}

/// On-screen windows, front to back, for click-to-pick-a-window.
enum WindowList {
    struct Win { let frame: CGRect; let pid: pid_t } // AppKit coords

    static func visible() -> [Win] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let mine = ProcessInfo.processInfo.processIdentifier
        return info.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? Int32) != mine,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let width = b["Width"], let height = b["Height"],
                  width > 60, height > 60
            else { return nil }
            return Win(frame: Geo.toCocoa(CGRect(x: x, y: y, width: width, height: height)), pid: w[kCGWindowOwnerPID as String] as? pid_t ?? 0)
        }
    }
}

/// The scrollable part of a window (a web page without the browser toolbar, a list without its sidebar).
/// Asks Accessibility; nil if the app doesn't say.
enum ScrollArea {
    static func at(_ p: CGPoint, pid: pid_t) -> CGRect? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(p.x), Float(Geo.primaryHeight - p.y), &hit) == .success, var el = hit else { return nil }
        for _ in 0..<15 {
            if string(el, kAXRoleAttribute) == kAXScrollAreaRole, let r = frame(el), r.width > 120, r.height > 120 { return Geo.toCocoa(r) }
            guard let up = value(el, kAXParentAttribute), CFGetTypeID(up) == AXUIElementGetTypeID() else { return nil }
            el = up as! AXUIElement
        }
        return nil
    }

    private static func value(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }
    private static func string(_ el: AXUIElement, _ name: String) -> String? { value(el, name) as? String }
    private static func frame(_ el: AXUIElement) -> CGRect? {
        guard let pv = value(el, kAXPositionAttribute), let sv = value(el, kAXSizeAttribute) else { return nil }
        var pt = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(pv as! AXValue, .cgPoint, &pt), AXValueGetValue(sv as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: pt, size: size)
    }
}

// MARK: - pixel helpers

enum Pixels {
    /// Copies rows into new memory so the full frame can be freed.
    static func copy(_ img: CGImage, top: Int, height: Int) -> CGImage? {
        guard height > 0, let ctx = CGContext(data: nil, width: img.width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // shift the image so only the wanted rows land in the context
        ctx.draw(img, in: CGRect(x: 0, y: -(img.height - top - height), width: img.width, height: img.height))
        return ctx.makeImage()
    }

    /// Stacks strips on top of each other into one tall image.
    static func stack(_ strips: [CGImage]) -> CGImage? {
        guard let w = strips.first?.width else { return nil }
        let total = strips.reduce(0) { $0 + $1.height }
        guard let ctx = CGContext(data: nil, width: w, height: total, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        var y = total
        for s in strips {
            y -= s.height
            ctx.draw(s, in: CGRect(x: 0, y: y, width: s.width, height: s.height))
        }
        return ctx.makeImage()
    }

    /// Covers the side columns with the row above stretched down, so sidebars that don't scroll show up once.
    static func coverSides(_ s: CGImage, left: Int, right: Int, above: CGImage) -> CGImage? {
        guard left > 0 || right > 0, let row = above.cropping(to: CGRect(x: 0, y: above.height - 1, width: above.width, height: 1)),
              let ctx = CGContext(data: nil, width: s.width, height: s.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return s }
        let h = CGFloat(s.height), w = CGFloat(s.width)
        ctx.draw(s, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .none
        for (x, width) in [(0, left), (s.width - right, right)] where width > 0 {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: CGFloat(x), y: 0, width: CGFloat(width), height: h))
            ctx.draw(row, in: CGRect(x: 0, y: 0, width: w, height: h))
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }

    static func crop(_ img: CGImage, top: Int, height: Int) -> CGImage? {
        img.cropping(to: CGRect(x: 0, y: top, width: img.width, height: height))
    }
}

/// A frame shrunk to a narrow grayscale strip, cheap to compare.
struct Signature {
    static let cols = 96
    let rows: Int
    let px: [UInt8]
    let busy: [Int] // how much is going on in each row (0 = blank)

    init(_ img: CGImage) {
        rows = img.height
        var buf = [UInt8](repeating: 0, count: Signature.cols * img.height)
        buf.withUnsafeMutableBytes { raw in
            if let ctx = CGContext(data: raw.baseAddress, width: Signature.cols, height: img.height, bitsPerComponent: 8,
                                   bytesPerRow: Signature.cols, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) {
                ctx.interpolationQuality = .medium
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: Signature.cols, height: img.height))
            }
        }
        px = buf
        var b = [Int](repeating: 0, count: img.height)
        for r in 0..<img.height {
            let o = r * Signature.cols
            var lo: UInt8 = 255, hi: UInt8 = 0, edges = 0
            for c in 0..<Signature.cols {
                let v = buf[o + c]
                lo = min(lo, v); hi = max(hi, v)
                if c > 0 { edges += abs(Int(v) - Int(buf[o + c - 1])) }
            }
            b[r] = Int(hi - lo) + edges / 8
        }
        busy = b
    }

    func rowDiff(_ r: Int, _ other: Signature, _ r2: Int) -> Int {
        var s = 0
        let a = r * Signature.cols, b = r2 * Signature.cols
        for c in 0..<Signature.cols { s += abs(Int(px[a + c]) - Int(other.px[b + c])) }
        return s
    }
}

enum Matcher {
    /// signature columns at each edge that stayed put while the middle scrolled (sidebars)
    static func stillSides(_ a: Signature, _ b: Signature, top: Int, bottom: Int) -> (left: Int, right: Int) {
        let rows = top..<(min(a.rows, b.rows) - bottom)
        guard rows.count > 60 else { return (0, 0) }
        func still(_ c: Int) -> Bool {
            var d = 0
            for r in rows { d += abs(Int(a.px[r * Signature.cols + c]) - Int(b.px[r * Signature.cols + c])) }
            return d < rows.count // under 1 grey level per row on average
        }
        var l = 0; while l < Signature.cols / 2 && still(l) { l += 1 }
        var r = 0; while r < Signature.cols / 2 && still(Signature.cols - 1 - r) { r += 1 }
        return (l, r)
    }

    /// rows at the top that did not move (sticky headers, toolbars)
    static func fixedTop(_ a: Signature, _ b: Signature) -> Int {
        let cap = Int(Double(a.rows) * 0.35)
        var n = 0
        while n < cap && a.rowDiff(n, b, n) <= Signature.cols * 2 { n += 1 }
        return n
    }
    static func fixedBottom(_ a: Signature, _ b: Signature) -> Int {
        let cap = Int(Double(a.rows) * 0.25)
        var n = 0
        while n < cap && a.rowDiff(a.rows - 1 - n, b, b.rows - 1 - n) <= Signature.cols * 2 { n += 1 }
        return n
    }

    struct Hit { let shift: Int; let score: Double; let samples: Int }

    /// How many pixels did content move up between `prev` and `next`?
    /// Positive means scrolled down. Ignores sticky headers and footers.
    static func shift(_ prev: Signature, _ next: Signature, top: Int, bottom: Int, allowNegative: Bool, expected: Int?) -> Hit? {
        let h = min(prev.rows, next.rows)
        let band = h - top - bottom
        guard band > 60 else { return nil }
        let minOverlap = max(24, band / 12)
        let maxS = band - minOverlap

        // blank rows match anything, so only compare rows with content
        let textured = (0..<band).filter { next.busy[top + $0] > 24 }
        guard textured.count >= 6 else { return nil }

        func score(_ s: Int, stride step: Int) -> (Double, Int) {
            var total = 0, n = 0, i = 0
            for k in textured {
                i += 1
                if i % step != 0 { continue }
                let pr = top + k + s
                if pr < top || pr >= top + band { continue }
                total += prev.rowDiff(pr, next, top + k)
                n += 1
                // clearly wrong, stop wasting time on it
                if n >= 24 && total > 45 * Signature.cols * n { return (.infinity, n) }
            }
            guard n >= 4 else { return (.infinity, n) }
            return (Double(total) / Double(n * Signature.cols), n)
        }

        let lo = allowNegative ? -maxS : 0
        let coarseStep = 1 // every distance: a stride can step over the exact answer and land on a lookalike in repeating lists
        let sampleStride = max(1, textured.count / 220)
        var candidates: [(Int, Double)] = []
        var s = lo
        while s <= maxS {
            let (sc, _) = score(s, stride: sampleStride)
            if sc.isFinite { candidates.append((s, sc)) }
            s += coarseStep
        }
        guard !candidates.isEmpty else { return nil }
        let best = candidates.min { $0.1 < $1.1 }!.1
        // repeating content gives several matches: take the one nearest the expected shift
        let near = candidates.filter { $0.1 <= best + 1.0 }
        let pick = expected.map { e in near.min { abs($0.0 - e) < abs($1.0 - e) }! } ?? near.min { $0.1 < $1.1 }!

        var bestHit = Hit(shift: pick.0, score: pick.1, samples: 0)
        for f in (pick.0 - coarseStep)...(pick.0 + coarseStep) where f >= lo && f <= maxS {
            let (sc, n) = score(f, stride: 1)
            if sc < bestHit.score || bestHit.samples == 0 && sc.isFinite { bestHit = Hit(shift: f, score: sc, samples: n) }
        }
        return bestHit
    }
}

// MARK: - the scrolling capture

/// Scrolls the selected area, grabbing a frame each step.
@MainActor
final class ScrollSession {
    struct Result {
        let image: CGImage        // the whole thing, top to bottom
        let frameHeight: Int      // height of one screen, in pixels
        let scale: CGFloat
        let scrolled: Bool        // false: it never moved and you didn't stop it
    }

    let rect: CGRect
    var onProgress: ((Int, Int) -> Void)? // frames, total pixel height
    var onStrip: ((CGImage) -> Void)?     // each newly captured piece, for the live ribbon
    private(set) var cancelled = false
    private var finishEarly = false

    init(rect: CGRect) { self.rect = rect }

    func stop() { finishEarly = true }
    func cancel() { cancelled = true; finishEarly = true }

    private var watchers: [Any] = []
    private var lastPost = Date.distantPast

    /// any scroll, click or key from the user stops it (keeping what we have). Our own scroll events are skipped.
    private func watchUser() {
        let stopper: (NSEvent) -> Void = { [weak self] e in
            guard let self, e.cgEvent?.getIntegerValueField(.eventSourceUserData) != Self.tag else { return }
            // our own scroll landing in the target app, in case the tag got lost on the way
            if e.type == .scrollWheel, Date().timeIntervalSince(self.lastPost) < 0.3 { return }
            scrollLog.notice("stopped by user (\(e.type.rawValue))")
            Task { @MainActor in self.stop() }
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown], handler: stopper) {
            watchers.append(m)
        }
        // keys reaching Gobble itself (clicks on Gobble are its own buttons, so those stay)
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { e in stopper(e); return nil }) { watchers.append(m) }
    }

    private func unwatchUser() {
        watchers.forEach(NSEvent.removeMonitor)
        watchers.removeAll()
    }

    func run() async throws -> Result? {
        let capturer = ScreenCapturer.shared
        try await capturer.refresh()
        let scale = capturer.scale(for: rect)

        // scroll events go to whatever is under the cursor
        let cgRect = Geo.toCG(rect)
        let target = CGPoint(x: cgRect.midX, y: cgRect.midY)
        let oldMouse = CGEvent(source: nil)?.location ?? target
        CGWarpMouseCursorPosition(target)
        CGAssociateMouseAndMouseCursorPosition(1)
        defer { CGWarpMouseCursorPosition(oldMouse); CGAssociateMouseAndMouseCursorPosition(1) }
        try await Task.sleep(nanoseconds: 120_000_000)
        hover(target)
        try await Task.sleep(nanoseconds: 80_000_000)

        watchUser()
        defer { unwatchUser() }

        let first = try await settledFrame(capturer, first: true)
        let stitcher = Stitcher(first: first)
        stitcher.onStrip = onStrip
        var direction: Int32 = 1        // flips if this app scrolls the other way
        var step = Int32(rect.height * 0.55) // in points
        var stuck = 0
        var ratio: CGFloat = 1         // how many pixels this app really moves per pixel we ask for
        onProgress?(stitcher.frames, stitcher.totalHeight)

        while !finishEarly && stitcher.frames < 400 && stitcher.totalHeight < 120_000 {
            postScroll(step * direction, at: target)
            let img = try await settledFrame(capturer, first: false)
            if cancelled { return nil }

            let asked = CGFloat(step) * scale
            let outcome = stitcher.add(img, expected: Int(asked * ratio))
            scrollLog.notice("step \(step)pt -> \(String(describing: outcome), privacy: .public)")
            switch outcome {
            case .added(let shift):
                stuck = 0
                ratio = ratio * 0.5 + CGFloat(shift) / asked * 0.5
                onProgress?(stitcher.frames, stitcher.totalHeight)
            case .noMove:
                stuck += 1
                try await Task.sleep(nanoseconds: 700_000_000) // give lazy loading pages a moment
            case .reversed:
                direction = -direction
            case .noMatch:
                // no overlap: scroll back and use smaller steps
                postScroll(-step * direction, at: target)
                step = max(40, step / 2)
                _ = try await settledFrame(capturer, first: false)
                if step <= 40 { stuck += 1 }
            }
            if stuck >= 2 { break }
        }

        if cancelled { return nil }
        guard let full = stitcher.result() else { return nil }
        // stopped by you: keep whatever there is, even one screen
        return Result(image: full, frameHeight: first.height, scale: scale, scrolled: stitcher.frames > 1 || finishEarly)
    }

    /// marks our own events, so the "stop when the user does something" watcher can skip them
    static let tag: Int64 = 0x6_0BB1E

    private func postScroll(_ points: Int32, at p: CGPoint) {
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -points, wheel2: 0, wheel3: 0) else { return }
        e.location = p
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1) // trackpad-style, which more apps accept
        e.setIntegerValueField(.eventSourceUserData, value: Self.tag)
        lastPost = Date()
        e.post(tap: .cghidEventTap)
    }

    /// some apps only scroll what the mouse was last seen over
    private func hover(_ p: CGPoint) {
        guard let e = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left) else { return }
        e.setIntegerValueField(.eventSourceUserData, value: Self.tag)
        e.post(tap: .cghidEventTap)
    }

    /// waits for smooth scrolling to settle (two matching frames in a row)
    private func settledFrame(_ c: ScreenCapturer, first: Bool) async throws -> CGImage {
        if !first { try await Task.sleep(nanoseconds: UInt64(Prefs.shared.scrollDelay * 1_000_000_000)) }
        var a = try await c.capture(rect)
        if first { return a }
        for _ in 0..<5 {
            try await Task.sleep(nanoseconds: 70_000_000)
            let b = try await c.capture(rect)
            let sa = Signature(a), sb = Signature(b)
            var same = sa.rows == sb.rows
            if same {
                var diff = 0
                for r in stride(from: 0, to: sa.rows, by: 4) { diff += sa.rowDiff(r, sb, r) }
                same = diff < sa.rows / 4 * 40
            }
            a = b
            if same { break }
        }
        return a
    }
}

/// Glues frames of a scrolling area into one tall picture.
/// Works out how far each frame moved and keeps only the new rows.
final class Stitcher {
    enum Step: Equatable { case added(Int), noMove, noMatch, reversed }

    private var strips: [CGImage] = [] { didSet { if let s = strips.last, strips.count > oldValue.count { onStrip?(s) } } }
    var onStrip: ((CGImage) -> Void)?
    private var prevImg: CGImage
    private var prev: Signature
    private var accEnd = 0            // where what we already have ends, in the latest frame's rows
    private var started = false
    private var footer: CGImage?
    private var lastShift: Int?
    private var directionKnown = false
    private(set) var frames = 1
    private(set) var totalHeight: Int

    init(first: CGImage) {
        prevImg = first
        prev = Signature(first)
        totalHeight = first.height
    }

    func add(_ img: CGImage, expected: Int?) -> Step {
        let sig = Signature(img)
        let top = Matcher.fixedTop(prev, sig)
        let bottom = Matcher.fixedBottom(prev, sig)
        // nothing between the header and footer changed: end of the page
        if top + bottom >= min(prev.rows, sig.rows) - 60 { return .noMove }

        guard let hit = Matcher.shift(prev, sig, top: top, bottom: bottom, allowNegative: !directionKnown, expected: expected ?? lastShift),
              hit.score < 7.5
        else { return .noMatch }

        if hit.shift < 0 {
            // this app scrolls the other way with synthetic events
            directionKnown = true
            prevImg = img; prev = sig
            return .reversed
        }
        directionKnown = true
        if hit.shift < 2 { return .noMove }
        lastShift = hit.shift

        if !started {
            if let s = Pixels.copy(prevImg, top: 0, height: prevImg.height - bottom) { strips.append(s) }
            accEnd = prevImg.height - bottom
            totalHeight = accEnd
            started = true
        }
        let from = accEnd - hit.shift
        let to = sig.rows - bottom
        if to > from, var s = Pixels.copy(img, top: from, height: to - from) {
            let (l, r) = Matcher.stillSides(prev, sig, top: top, bottom: bottom)
            if let above = strips.last, let c = Pixels.coverSides(s, left: l * img.width / Signature.cols, right: r * img.width / Signature.cols, above: above) { s = c }
            strips.append(s)
            totalHeight += to - from
            accEnd = to
        } else {
            accEnd = from
        }
        footer = Pixels.copy(img, top: accEnd, height: img.height - accEnd)
        frames += 1
        prevImg = img
        prev = sig
        return .added(hit.shift)
    }

    func result() -> CGImage? {
        guard started else { return prevImg }
        var all = strips
        if let f = footer { all.append(f) }
        return Pixels.stack(all)
    }
}

// MARK: - pages

enum Paginator {
    /// Cuts a tall image into pages, preferring blank rows over text.
    static func cuts(for img: CGImage, pageHeight: Int) -> [(top: Int, height: Int)] {
        guard pageHeight > 50, img.height > pageHeight else { return [(0, img.height)] }
        let sig = Signature(img)
        var out: [(Int, Int)] = []
        var start = 0
        while start < img.height {
            let ideal = start + pageHeight
            if ideal >= img.height { out.append((start, img.height - start)); break }
            let floor = ideal - pageHeight / 5
            var cut = ideal
            var bestBusy = Int.max
            var y = ideal
            while y > floor {
                // a blank row with blank neighbours is a safe cut
                let b = sig.busy[y] + (y > 0 ? sig.busy[y - 1] : 0) + (y + 1 < sig.rows ? sig.busy[y + 1] : 0)
                if b < bestBusy { bestBusy = b; cut = y }
                if b == 0 { break }
                y -= 1
            }
            out.append((start, cut - start))
            start = cut
        }
        return out
    }

    /// page height in pixels so a slice of this width fills the page nicely
    static func pageHeight(forWidth w: Int, frameHeight: Int, style: PageStyle, margin: CGFloat) -> Int {
        guard let size = style.size else { return frameHeight }
        let cw = size.width - margin * 2, ch = size.height - margin * 2
        return Int(CGFloat(w) * ch / cw)
    }

    static func pages(from img: CGImage, frameHeight: Int) -> [CGImage] {
        let p = Prefs.shared
        let h = pageHeight(forWidth: img.width, frameHeight: frameHeight, style: p.pageStyle, margin: p.pageMargin)
        return cuts(for: img, pageHeight: h).compactMap { Pixels.crop(img, top: $0.top, height: $0.height) }
    }
}
