import AppKit
import Quartz
import SwiftUI

/// The sketchbook's window. Owns the keyboard (space, arrows, delete…) and the Quick Look panel,
/// so it behaves like a Finder window does.
final class LibraryWindow: NSWindow, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private var monitor: Any?
    private var items: [URL] = []
    private var ids: [UUID] = []

    convenience init() {
        self.init(contentRect: CGRect(x: 0, y: 0, width: 980, height: 680),
                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated { self?.key(e) ?? e }
        }
        // coming back to the window picks up anything changed in Finder meanwhile
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: self, queue: .main) { _ in
            MainActor.assumeIsolated { Library.shared.sync() }
        }
    }

    deinit { if let m = monitor { NSEvent.removeMonitor(m) } }

    /// AppKit puts the cursor in the first text field when a window opens, which is the search box.
    /// Then space types a space instead of opening Quick Look. Start with nothing focused instead.
    override func makeKeyAndOrderFront(_ sender: Any?) {
        super.makeKeyAndOrderFront(sender)
        DispatchQueue.main.async { if self.firstResponder is NSText, LibraryState.shared.query.isEmpty { self.makeFirstResponder(nil) } }
    }

    @MainActor private var st: LibraryState { LibraryState.shared }

    private var quickLookOpen: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }

    // MARK: keys

    @MainActor private func key(_ e: NSEvent) -> NSEvent? {
        let ql = quickLookOpen ? QLPreviewPanel.shared() : nil
        // while Quick Look is up it handles its own arrows; space or esc closes it
        if let ql, e.window === ql {
            if e.keyCode == 49 || e.keyCode == 53 { ql.orderOut(nil); return nil }
            return e
        }
        guard e.window === self, attachedSheet == nil else { return e }
        // typing in the search box: leave the keys alone, unless it's empty and you're browsing
        if firstResponder is NSText {
            let browsing = st.query.isEmpty && [49, 123, 124, 125, 126].contains(e.keyCode)
            if !browsing { return e }
            makeFirstResponder(nil)
        }

        let cmd = e.modifierFlags.contains(.command)
        let shift = e.modifierFlags.contains(.shift)
        switch e.keyCode {
        case 49: toggleQuickLook(); return nil                                    // space
        case 51, 117:                                                            // ⌘⌫ moves to Trash, like Finder
            guard cmd else { return e }
            st.trash(st.selection); return nil
        case 123: st.move(-1, 0, extend: shift); refreshQuickLook(); return nil  // ←
        case 124: st.move(1, 0, extend: shift); refreshQuickLook(); return nil   // →
        case 125:                                                                // ↓
            if cmd { st.selection.forEach(st.open) } else { st.move(0, 1, extend: shift); refreshQuickLook() }
            return nil
        case 126: st.move(0, -1, extend: shift); refreshQuickLook(); return nil  // ↑
        case 36, 76: if let s = st.selection.first, st.selection.count == 1 { st.renaming = s }; return nil // return: rename, like Finder
        case 53: st.selected.removeAll(); return nil                             // esc
        default: break
        }
        if cmd, let c = e.charactersIgnoringModifiers?.lowercased() {
            switch c {
            case "a": st.selected = Set(st.shown.map(\.id)); return nil
            case "o": st.selection.forEach(st.open); return nil
            case "c": if !st.selection.isEmpty { st.copy(st.selection); return nil }
            case "f": makeFirstResponder(nil); NotificationCenter.default.post(name: .gobbleFocusSearch, object: nil); return nil
            default: break
            }
        }
        return e
    }

    // MARK: Quick Look

    @MainActor func toggleQuickLook() {
        guard let panel = QLPreviewPanel.shared() else { return }
        if quickLookOpen { panel.orderOut(nil); return }
        guard !st.shown.isEmpty else { return }
        if st.selected.isEmpty, let first = st.shown.first { st.selected = [first.id]; st.anchor = first.id }
        panel.makeKeyAndOrderFront(nil)
    }

    @MainActor private func loadItems(_ panel: QLPreviewPanel) {
        let list = st.shown
        items = list.map { Library.shared.url($0) }
        ids = list.map(\.id)
        panel.reloadData()
        if let a = st.anchor ?? st.selection.first?.id, let i = ids.firstIndex(of: a) { panel.currentPreviewItemIndex = i }
    }

    @MainActor private func refreshQuickLook() {
        guard quickLookOpen, let panel = QLPreviewPanel.shared() else { return }
        loadItems(panel)
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
        MainActor.assumeIsolated { loadItems(panel) }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { items.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        items.indices.contains(index) ? items[index] as NSURL : nil
    }

    /// arrows inside Quick Look move the selection in the sketchbook too
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        if event.type == .keyDown {
            DispatchQueue.main.async {
                let i = panel.currentPreviewItemIndex
                guard self.ids.indices.contains(i) else { return }
                MainActor.assumeIsolated {
                    self.st.selected = [self.ids[i]]
                    self.st.anchor = self.ids[i]
                }
            }
        }
        return false
    }
}

extension Notification.Name {
    static let gobbleFocusSearch = Notification.Name("gobbleFocusSearch")
}

// MARK: - dragging shots out

/// Sits on top of a card. Clicks select (double click opens), dragging carries the file(s) out:
/// to the Trash, Finder, Mail, Slack, his face, anywhere that takes files.
struct DragOut: NSViewRepresentable {
    let shot: Shot
    @Binding var hover: Bool
    func makeNSView(context: Context) -> DragOutView { let v = DragOutView(); v.shot = shot; v.onHover = { hover = $0 }; return v }
    func updateNSView(_ v: DragOutView, context: Context) { v.shot = shot; v.onHover = { hover = $0 } }
}

final class DragOutView: NSView, NSDraggingSource {
    var shot: Shot?
    var onHover: (Bool) -> Void = { _ in }
    private var down: NSEvent?
    private var dragging = false
    private var carried: [URL] = []
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // right click (or ctrl-click) falls through to the card's menu
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let e = NSApp.currentEvent, e.type == .rightMouseDown || (e.type == .leftMouseDown && e.modifierFlags.contains(.control)) { return nil }
        return super.hitTest(point)
    }

    override func updateTrackingAreas() {
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }
    override func mouseEntered(with e: NSEvent) { onHover(true) }
    override func mouseExited(with e: NSEvent) { onHover(false) }

    override func mouseDown(with e: NSEvent) {
        down = e
        dragging = false
        if window?.firstResponder is NSText { window?.makeFirstResponder(nil) }
    }

    override func mouseDragged(with e: NSEvent) {
        guard let d = down, !dragging else { return }
        let a = d.locationInWindow, b = e.locationInWindow
        guard hypot(a.x - b.x, a.y - b.y) > 4 else { return }
        dragging = true
        MainActor.assumeIsolated { startDrag(d) }
    }

    override func mouseUp(with e: NSEvent) {
        defer { down = nil }
        guard !dragging, let s = shot else { return }
        MainActor.assumeIsolated {
            let st = LibraryState.shared
            if e.clickCount >= 2 { st.open(s) } else { st.click(s) }
        }
    }

    @MainActor private func startDrag(_ e: NSEvent) {
        guard let s = shot else { return }
        let st = LibraryState.shared
        // dragging something that isn't picked drags just that one
        if !st.selected.contains(s.id) { st.selected = [s.id]; st.anchor = s.id }
        let list = st.selection
        carried = list.map { Library.shared.url($0) }
        let p = convert(e.locationInWindow, from: nil)
        let items: [NSDraggingItem] = carried.enumerated().map { i, u in
            let item = NSDraggingItem(pasteboardWriter: u as NSURL)
            let img = Thumbs.icon(u, size: 240)
            let scale = min(130 / max(img.size.width, 1), 130 / max(img.size.height, 1), 1)
            let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
            let o = CGFloat(min(i, 4)) * 6
            item.setDraggingFrame(CGRect(x: p.x - size.width / 2 + o, y: p.y - size.height / 2 - o, width: size.width, height: size.height), contents: img)
            return item
        }
        guard !items.isEmpty else { return }
        let session = beginDraggingSession(with: items, event: e, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .pile
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .move, .delete, .generic] : [.copy, .generic]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let urls = carried
        carried = []
        dragging = false
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let fm = FileManager.default
                if operation == .delete {
                    // dropped on the Trash: if nobody moved them yet, we do it
                    for u in urls where fm.fileExists(atPath: u.path) { try? fm.trashItem(at: u, resultingItemURL: nil) }
                }
                let gone = urls.filter { !fm.fileExists(atPath: $0.path) }.count
                Library.shared.sync()
                if gone > 0 {
                    LibraryState.shared.selected.removeAll()
                    Sound.play("Pop")
                    LibraryState.shared.flash(gone == 1 ? "tossed it" : "tossed \(gone)")
                }
            }
        }
    }
}
