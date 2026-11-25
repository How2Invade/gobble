import AppKit
import Quartz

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
    }

    deinit { if let m = monitor { NSEvent.removeMonitor(m) } }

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
        // typing in the search box: leave the keys alone
        if firstResponder is NSText { return e }

        let cmd = e.modifierFlags.contains(.command)
        let shift = e.modifierFlags.contains(.shift)
        switch e.keyCode {
        case 49: toggleQuickLook(); return nil                                    // space
        case 51, 117: st.trash(st.selection); return nil                         // delete, forward delete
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
