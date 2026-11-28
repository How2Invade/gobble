import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum LibFilter: String, CaseIterable { case all, shots, long, pages, gobbled, starred }
enum LibSort: String, CaseIterable { case newest, oldest, name }
enum LibMode: String { case grid, list }

extension Thumbs {
    private static let covers = NSCache<NSString, NSImage>()

    /// for tall images, the top of the page instead of a thin sliver
    static func cover(_ u: URL) -> NSImage {
        let mod = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        let key = "\(u.path)|\(mod)" as NSString
        if let hit = covers.object(forKey: key) { return hit }
        var out: NSImage
        if let src = CGImageSourceCreateWithURL(u as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
           h > w * 3 / 2, let full = CGImageSourceCreateImageAtIndex(src, 0, nil),
           let top = Pixels.crop(full, top: 0, height: w * 5 / 4) {
            let tw = 520, th = tw * 5 / 4
            let ctx = CGContext(data: nil, width: tw, height: th, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            ctx?.interpolationQuality = .high
            ctx?.draw(top, in: CGRect(x: 0, y: 0, width: tw, height: th))
            out = ctx?.makeImage().map { NSImage(cgImage: $0, size: .zero) } ?? icon(u, size: 520)
        } else {
            out = icon(u, size: 520)
        }
        covers.setObject(out, forKey: key)
        return out
    }
}

/// Thumbnail loaded off the main thread.
struct ThumbView: View {
    let url: URL
    var cover = true   // top of the page for tall shots; false = the whole thing, small
    var fill = false
    @State private var img: NSImage?

    var body: some View {
        Group {
            if let img {
                Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: fill ? .fill : .fit)
            } else {
                Color.white
            }
        }
        .task(id: url) {
            let u = url, c = cover
            img = await Task.detached(priority: .userInitiated) { c ? Thumbs.cover(u) : Thumbs.icon(u) }.value
        }
    }
}

/// Search, filter, selection and preview state for the sketchbook.
@MainActor
final class LibraryState: ObservableObject {
    static let shared = LibraryState()
    @Published var query = ""
    @Published var filter: LibFilter = .all
    @Published var sort: LibSort = .newest
    @Published var mode: LibMode = LibMode(rawValue: UserDefaults.standard.string(forKey: "libMode") ?? "") ?? .grid {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "libMode") }
    }
    @Published var selected: Set<UUID> = []
    @Published var toast: String?
    @Published var renaming: Shot?
    @Published var peeking: Shot?
    @Published var format: ExportFormat = ExportFormat(rawValue: UserDefaults.standard.string(forKey: "exportFormat") ?? "") ?? .pdf {
        didSet { UserDefaults.standard.set(format.rawValue, forKey: "exportFormat") }
    }
    var anchor: UUID?
    var columns = 4

    var lib: Library { Library.shared }

    var shown: [Shot] {
        var list = lib.items
        switch filter {
        case .all: break
        case .shots: list = list.filter { $0.kind == .shot }
        case .long: list = list.filter { $0.kind == .long }
        case .pages: list = list.filter { $0.kind == .pages }
        case .gobbled: list = list.filter { $0.kind == .gobbled || $0.kind == .other }
        case .starred: list = list.filter { $0.starred }
        }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            let words = q.split(separator: " ")
            list = list.filter { s in
                let hay = (s.title + " " + s.text + " " + s.kind.label).lowercased()
                return words.allSatisfy { hay.contains($0) }
            }
        }
        switch sort {
        case .newest: list.sort { $0.created > $1.created }
        case .oldest: list.sort { $0.created < $1.created }
        case .name: list.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        return list
    }

    /// Today, Yesterday, This week, then by month
    var sections: [(title: String, items: [Shot])] {
        let list = shown
        guard sort != .name else { return list.isEmpty ? [] : [("A to Z", list)] }
        let cal = Calendar.current
        let now = Date()
        let month = DateFormatter(); month.dateFormat = "MMMM yyyy"
        func bucket(_ d: Date) -> String {
            if cal.isDateInToday(d) { return "Today" }
            if cal.isDateInYesterday(d) { return "Yesterday" }
            if let days = cal.dateComponents([.day], from: d, to: now).day, days < 7 { return "Earlier this week" }
            return month.string(from: d)
        }
        var out: [(String, [Shot])] = []
        for s in list {
            let b = bucket(s.created)
            if out.last?.0 == b { out[out.count - 1].1.append(s) } else { out.append((b, [s])) }
        }
        return out
    }

    var selection: [Shot] { shown.filter { selected.contains($0.id) } }

    func click(_ s: Shot) {
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            if selected.contains(s.id) { selected.remove(s.id) } else { selected.insert(s.id) }
            anchor = s.id
        } else if mods.contains(.shift), let a = anchor, let i = shown.firstIndex(where: { $0.id == a }), let j = shown.firstIndex(where: { $0.id == s.id }) {
            selected = Set(shown[min(i, j)...max(i, j)].map(\.id))
        } else {
            selected = [s.id]
            anchor = s.id
        }
    }

    /// arrow keys: a row at a time in the grid, one at a time in the preview
    func move(_ dx: Int, _ dy: Int, extend: Bool) {
        let list = shown
        guard !list.isEmpty else { return }
        let step = peeking != nil ? dx + dy : mode == .list ? dy : dx + dy * max(columns, 1)
        let current = list.firstIndex { $0.id == (anchor ?? list[0].id) } ?? 0
        let next = min(max(current + step, 0), list.count - 1)
        let id = list[next].id
        if extend { selected.insert(id) } else { selected = [id] }
        anchor = id
        if peeking != nil { withAnimation(.easeInOut(duration: 0.18)) { peeking = list[next] } }
    }

    func togglePeek() {
        if peeking != nil { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { peeking = nil }; return }
        let list = shown
        guard let s = list.first(where: { $0.id == anchor && selected.contains($0.id) }) ?? selection.first ?? list.first else { return }
        selected = [s.id]
        anchor = s.id
        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { peeking = s }
    }

    func flash(_ s: String) {
        withAnimation(.spring()) { toast = s }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { withAnimation { if self.toast == s { self.toast = nil } } }
    }

    // MARK: actions

    func open(_ s: Shot) { NSWorkspace.shared.open(lib.url(s)) }

    func copy(_ list: [Shot]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if list.count == 1, let img = lib.fullImage(list[0]) { pb.writeObjects([NSImage(cgImage: img, size: .zero)]) }
        pb.writeObjects(list.map { lib.url($0) as NSURL })
        flash(list.count == 1 ? "copied!" : "copied \(list.count) files")
    }

    func trash(_ list: [Shot]) {
        guard !list.isEmpty else { return }
        lib.trash(list)
        selected.subtract(list.map(\.id))
        Sound.play("Pop")
        flash(list.count == 1 ? "in the trash" : "\(list.count) things in the trash")
    }

    func feed(_ list: [Shot]) {
        let m = AppController.shared.mascot
        m.show()
        m.eat(list.map { lib.url($0) }, from: nil)
    }

    /// saves to Downloads in the chosen format, like a browser download
    @discardableResult
    /// same as download, but straight to the clipboard: paste it in Finder, Mail, Slack or a doc
    func copyAs(_ list: [Shot]) -> Bool {
        guard !list.isEmpty else { return false }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Gobble", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = Exporter.freeURL(dir, list.count == 1 ? list[0].title : "Gobble \(Exporter.stamp)", format.ext)
        do {
            try lib.export(list, as: format, to: dest)
        } catch {
            flash("oops: \(error.localizedDescription)")
            return false
        }
        let item = NSPasteboardItem()
        item.setString(dest.absoluteString, forType: .fileURL)
        if let data = try? Data(contentsOf: dest) {
            if format == .pdf { item.setData(data, forType: .pdf) }
            if format == .png { item.setData(data, forType: .png) }
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
        Sound.play("Pop")
        return true
    }

    func download(_ list: [Shot]) -> Bool {
        guard !list.isEmpty else { return false }
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let dest = Exporter.freeURL(dir, list.count == 1 ? list[0].title : "Gobble \(Exporter.stamp)", format.ext)
        do {
            try lib.export(list, as: format, to: dest)
        } catch {
            flash("oops: \(error.localizedDescription)")
            return false
        }
        // bounces the Downloads stack in the Dock
        DistributedNotificationCenter.default().post(name: Notification.Name("com.apple.DownloadFileFinished"), object: dest.path)
        Sound.play("Glass")
        return true
    }

    func export(_ list: [Shot], _ f: ExportFormat) {
        guard !list.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [f == .pdf ? .pdf : f == .png ? .png : UTType(filenameExtension: "docx") ?? .data]
        panel.nameFieldStringValue = (list.count == 1 ? list[0].title : "Gobble \(Exporter.stamp)") + "." + f.ext
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            try lib.export(list, as: f, to: dest)
            flash("saved as \(f.label)!")
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        } catch { flash("oops: \(error.localizedDescription)") }
    }
}

struct LibraryView: View {
    @ObservedObject var lib = Library.shared
    @ObservedObject var st = LibraryState.shared
    @ObservedObject var prefs = Prefs.shared
    @State private var newName = ""
    @State private var dropping = false
    @State private var bob = false
    @State private var viewHeight: CGFloat = 0
    @State private var frames: [UUID: CGRect] = [:]
    @State private var box: CGRect?
    @State private var before: Set<UUID> = []
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack(alignment: .bottom) {
            PaperBackground().ignoresSafeArea()

            VStack(alignment: .leading, spacing: 16) {
                header
                toolbar
                if st.shown.isEmpty { empty } else { content }
            }
            .padding(.horizontal, 44).padding(.top, 30)

            if !st.selected.isEmpty { ActionBar(st: st).padding(.bottom, 18).transition(.move(edge: .bottom).combined(with: .opacity)) }

            if let t = st.toast {
                Bubble(text: t).padding(.bottom, st.selected.isEmpty ? 22 : 86)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }

            if let p = st.peeking {
                PeekView(shot: p, st: st)
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
                    .zIndex(5)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: st.selected.isEmpty)
        .frame(minWidth: 720, minHeight: 520)
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 16).stroke(Ink.bluePencil, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    .padding(10)
                    .overlay(Bubble(text: "drop to add to your sketchbook"))
                    .allowsHitTesting(false)
            }
        }
        .sheet(item: $st.renaming) { s in renameSheet(s) }
    }

    // MARK: header

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            Greeting(subtitle: subtitle)
            Spacer(minLength: 20)
            SearchBox(text: $st.query)
        }
    }

    private var subtitle: String {
        let n = lib.items.count
        let starred = lib.items.filter(\.starred).count
        if n == 0 { return "your sketchbook is empty" }
        return "\(n) thing\(n == 1 ? "" : "s") in your sketchbook" + (starred > 0 ? " · \(starred) starred" : "")
    }

    // MARK: toolbar

    private var toolbar: some View {
        HStack(spacing: 12) {
            ChipPicker(options: [(.all, "all"), (.shots, "shots"), (.long, "long"), (.pages, "pages"), (.gobbled, "gobbled"), (.starred, "★ starred")], selection: $st.filter)
            Spacer()
            Menu {
                Picker("sort", selection: $st.sort) {
                    Text("newest first").tag(LibSort.newest)
                    Text("oldest first").tag(LibSort.oldest)
                    Text("by name").tag(LibSort.name)
                }.pickerStyle(.inline)
            } label: { Text("sort: \(st.sort.rawValue)").font(Fonts.hand(14)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .padding(.horizontal, 12).frame(height: 32)
            .sketched(radius: 9, fill: Color.white.opacity(0.4), width: 1.3, seed: 70)
            .accessibilityLabel("sort order")

            ModeToggle(mode: $st.mode)

            Button("open folder") { NSWorkspace.shared.open(lib.folder) }
                .buttonStyle(SketchButtonStyle(seed: 90, size: 14))

            Button { AppController.shared.showSettings() } label: {
                DialIcon(action: .settings).frame(width: 30, height: 30)
            }
            .buttonStyle(SketchButtonStyle(seed: 91, size: 14))
            .help("settings (⌘,)")
            .accessibilityLabel("settings")
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Spacer()
            if let f = Art.mascot("blink") {
                Image(nsImage: f).resizable().aspectRatio(contentMode: .fit).frame(width: 90).opacity(0.85)
                    .offset(y: bob ? -5 : 3)
                    .onAppear { if !still { withAnimation(.easeInOut(duration: 1.6).repeatForever()) { bob = true } } }
            }
            Text(st.query.isEmpty ? "nothing here yet" : "couldn't find \"\(st.query)\"").font(Fonts.script(20))
            Text(st.query.isEmpty ? "double tap \(prefs.trigger.label) to call me, or drop pictures right here" : "try fewer words, I also search the text inside shots")
                .font(Fonts.hand(14)).foregroundStyle(Ink.graphite)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in importFiles(providers); return true }
    }

    // MARK: content

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                ForEach(st.sections, id: \.title) { sec in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text(sec.title).font(Fonts.hand(16)).foregroundStyle(Ink.pencil)
                            Text("\(sec.items.count)").font(Fonts.hand(12)).foregroundStyle(Ink.graphite)
                                .contentTransition(.numericText())
                        }
                        .accessibilityAddTraits(.isHeader)
                        if st.mode == .grid { grid(sec.items) } else { list(sec.items) }
                    }
                }
            }
            .padding(.bottom, st.selected.isEmpty ? 30 : 100)
            .padding(.horizontal, 8).padding(.top, 4)
            .frame(maxWidth: .infinity, minHeight: viewHeight, alignment: .topLeading)
            .contentShape(Rectangle()) // empty space can start a selection box
            .animation(still ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: st.shown.map(\.id))
            .animation(still ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: st.mode)
        }
        .coordinateSpace(name: "sketch")
        .onPreferenceChange(CardFrames.self) { frames = $0 }
        .simultaneousGesture(boxSelect)
        .overlay(alignment: .topLeading) {
            if let r = box {
                Rectangle().fill(Ink.bluePencil.opacity(0.1))
                    .overlay(Rectangle().stroke(Ink.bluePencil, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
                    .allowsHitTesting(false)
            }
        }
        .background(GeometryReader { g in
            Color.clear
                .onAppear { cols(g.size.width); viewHeight = g.size.height }
                .onChange(of: g.size) { _, s in cols(s.width); viewHeight = s.height }
        })
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in importFiles(providers); return true }
    }

    /// drag on empty space: everything the box touches gets picked. ⌘ or ⇧ adds to what's picked.
    private var boxSelect: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("sketch"))
            .onChanged { v in
                let adding = NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift)
                if box == nil { before = adding ? st.selected : [] }
                let r = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y),
                               width: abs(v.location.x - v.startLocation.x), height: abs(v.location.y - v.startLocation.y))
                guard r.width > 3 || r.height > 3 else { return }
                box = r
                let hit = frames.filter { $0.value.intersects(r) }.map(\.key)
                st.selected = before.union(hit)
                if let last = hit.last { st.anchor = last }
            }
            .onEnded { _ in
                let adding = NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift)
                if box == nil && !adding { st.selected.removeAll() } // plain click on empty space
                box = nil
            }
    }

    private func cols(_ w: CGFloat) { st.columns = max(1, Int((w - 16 + 24) / (210 + 24))) }

    private func grid(_ items: [Shot]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 280), spacing: 24)], alignment: .leading, spacing: 24) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, s in
                DocCard(shot: s, url: lib.url(s), picked: st.selected.contains(s.id), query: st.query, order: i)
                    .reportFrame(s.id)
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
                    .contextMenu { ShotMenu(st: st, shot: s) }
            }
        }
    }

    private func list(_ items: [Shot]) -> some View {
        VStack(spacing: 2) {
            ForEach(items) { s in
                ShotRow(shot: s, url: lib.url(s), picked: st.selected.contains(s.id), query: st.query)
                    .reportFrame(s.id)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .contextMenu { ShotMenu(st: st, shot: s) }
            }
        }
        .padding(4)
        .background(Color.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Ink.pencil.opacity(0.15), lineWidth: 1))
    }

    private func importFiles(_ providers: [NSItemProvider]) {
        for p in providers {
            _ = p.loadObject(ofClass: URL.self) { u, _ in
                guard let u else { return }
                DispatchQueue.main.async { Library.shared.importFile(u) }
            }
        }
    }

    private func renameSheet(_ s: Shot) -> some View {
        VStack(spacing: 14) {
            Text("rename").font(Fonts.script(18))
            TextField("name", text: $newName).textFieldStyle(.plain).font(Fonts.hand(16))
                .padding(10).sketched(radius: 8, fill: .white.opacity(0.7), seed: 3)
                .onSubmit { lib.rename(s, to: newName); st.renaming = nil }
            HStack {
                Button("cancel") { st.renaming = nil }.buttonStyle(SketchButtonStyle(seed: 2)).keyboardShortcut(.cancelAction)
                Button("rename") { lib.rename(s, to: newName); st.renaming = nil }.buttonStyle(SketchButtonStyle(fill: Ink.highlighter, seed: 9)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(26).frame(width: 360)
        .background(PaperBackground())
        .onAppear { newName = s.title }
    }
}

// MARK: - pieces

/// where each card is, so the selection box knows what it touches
struct CardFrames: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) { value.merge(nextValue()) { $1 } }
}

extension View {
    func reportFrame(_ id: UUID) -> some View {
        background(GeometryReader { g in Color.clear.preference(key: CardFrames.self, value: [id: g.frame(in: .named("sketch"))]) })
    }
}

/// Your face and "hey Meet". Hover the face and it says hi.
struct Greeting: View {
    let subtitle: String
    var alwaysTalk = false // for the test render
    @State private var hover = false
    @State private var blink = false
    @State private var breathe = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            Image(nsImage: Art.mascot(hover ? "happy" : blink ? "blink" : "idle") ?? NSImage())
                .resizable().aspectRatio(contentMode: .fit).frame(width: 62)
                .scaleEffect(breathe ? 1.025 : 1, anchor: .bottom)
                .rotationEffect(.degrees(hover && !still ? -8 : 0), anchor: .bottom)
                .scaleEffect(hover && !still ? 1.08 : 1)
                .onHover { h in withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { hover = h } }
                // the bubble sits up and to the right, its tail touching the top of the head
                .overlay(alignment: .topLeading) {
                    if hover || alwaysTalk {
                        ComicBubble(text: "hey \(Persona.firstName)!")
                            .fixedSize()
                            .offset(x: 34, y: -40)
                            .transition(.asymmetric(insertion: .scale(scale: 0.2, anchor: UnitPoint(x: 0.6, y: 0.6)).combined(with: .opacity),
                                                    removal: .opacity))
                            .allowsHitTesting(false)
                    }
                }
                .task {
                    guard !still else { return }
                    withAnimation(.easeInOut(duration: 2.2).repeatForever()) { breathe = true }
                    // blink every few seconds
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: UInt64.random(in: 2_500_000_000...5_000_000_000))
                        blink = true
                        try? await Task.sleep(nanoseconds: 140_000_000)
                        blink = false
                    }
                }
                .zIndex(1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("hey \(Persona.firstName)").font(Fonts.script(30)).foregroundStyle(Ink.pencil)
                Text(subtitle).font(Fonts.hand(14)).foregroundStyle(Ink.graphite)
                    .contentTransition(.numericText())
                    .animation(.spring(response: 0.4), value: subtitle)
            }
        }
    }
}

/// Speech bubble with a tail pointing down at whoever's talking.
struct ComicBubble: View {
    let text: String
    var body: some View {
        Text(text)
            .font(Fonts.hand(14))
            .foregroundStyle(Ink.pencil)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Ink.pencil, lineWidth: 1.8))
            .overlay(alignment: .bottomLeading) {
                // white fill hides the border under the tail, then only the tail's two sides get a line
                ZStack {
                    Tail(closed: true).fill(Color.white)
                    Tail(closed: false).stroke(Ink.pencil, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                }
                .frame(width: 18, height: 12)
                .offset(x: 12, y: 10)
            }
            .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
    }
}

struct Tail: Shape {
    let closed: Bool
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + 2, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX - 4, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        if closed { p.closeSubpath() }
        return p
    }
}

struct SearchBox: View {
    @Binding var text: String
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 8) {
            Canvas { ctx, size in
                var p = Path()
                p.addEllipse(in: CGRect(x: 2, y: 2, width: 11, height: 11))
                p.move(to: CGPoint(x: 11.5, y: 11.5)); p.addLine(to: CGPoint(x: 16, y: 16))
                ctx.stroke(p, with: .color(Ink.graphite), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            }
            .frame(width: 18, height: 18)
            .rotationEffect(.degrees(focused ? -14 : 0))
            .scaleEffect(focused ? 1.12 : 1)
            .accessibilityHidden(true)
            TextField("search, even words inside shots  ⌘F", text: $text)
                .textFieldStyle(.plain)
                .font(Fonts.hand(15))
                .frame(minWidth: 200, idealWidth: 260)
                .focused($focused)
                .onExitCommand { focused = false }
                .onReceive(NotificationCenter.default.publisher(for: .gobbleFocusSearch)) { _ in focused = true }
                .accessibilityLabel("search")
            if !text.isEmpty {
                Button { text = "" } label: { Text("×").font(Fonts.hand(18)).frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Ink.graphite)
                    .accessibilityLabel("clear search")
            }
        }
        .padding(.horizontal, 12).frame(height: 40)
        .sketched(radius: 11, fill: Color.white.opacity(focused ? 0.9 : 0.6), width: focused ? 2.3 : 1.8, seed: 77)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: focused)
    }
}

/// grid / list switch, drawn like the one in the doodle kit
struct ModeToggle: View {
    @Binding var mode: LibMode
    @Namespace private var ns
    var body: some View {
        HStack(spacing: 0) {
            seg(.grid) { ctx, s in
                for (x, y) in [(0.22, 0.22), (0.56, 0.22), (0.22, 0.56), (0.56, 0.56)] {
                    ctx.stroke(Path(roundedRect: CGRect(x: s.width * x, y: s.height * y, width: s.width * 0.24, height: s.height * 0.24), cornerRadius: 1.5),
                               with: .color(Ink.pencil), lineWidth: 1.5)
                }
            }
            seg(.list) { ctx, s in
                var p = Path()
                for y in [0.3, 0.5, 0.7] { p.move(to: CGPoint(x: s.width * 0.22, y: s.height * y)); p.addLine(to: CGPoint(x: s.width * 0.78, y: s.height * y)) }
                ctx.stroke(p, with: .color(Ink.pencil), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            }
        }
        .sketched(radius: 9, fill: Color.white.opacity(0.4), width: 1.3, seed: 66)
    }

    private func seg(_ m: LibMode, draw: @escaping (inout GraphicsContext, CGSize) -> Void) -> some View {
        Button { withAnimation(.spring(response: 0.3)) { mode = m } } label: {
            Canvas { ctx, size in draw(&ctx, size) }
                .frame(width: 34, height: 32)
                .background {
                    if mode == m { RoundedRectangle(cornerRadius: 7).fill(Ink.highlighter.opacity(0.85)).matchedGeometryEffect(id: "on", in: ns) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(m == .grid ? "grid view" : "list view")
        .accessibilityAddTraits(mode == m ? .isSelected : [])
    }
}

/// tiny doodle telling you what kind of capture it is
struct KindGlyph: View {
    let kind: ShotKind
    var body: some View {
        Canvas { ctx, s in
            var p = Path()
            let w = s.width, h = s.height
            switch kind {
            case .shot:
                p.addRoundedRect(in: CGRect(x: w * 0.12, y: h * 0.22, width: w * 0.76, height: h * 0.56), cornerSize: CGSize(width: 2, height: 2))
                p.addEllipse(in: CGRect(x: w * 0.38, y: h * 0.38, width: w * 0.24, height: h * 0.24))
            case .long:
                p.addRoundedRect(in: CGRect(x: w * 0.28, y: h * 0.06, width: w * 0.44, height: h * 0.88), cornerSize: CGSize(width: 2, height: 2))
                p.move(to: CGPoint(x: w * 0.5, y: h * 0.4)); p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.72))
                p.move(to: CGPoint(x: w * 0.38, y: h * 0.6)); p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.72)); p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.6))
            case .pages:
                p.addRect(CGRect(x: w * 0.3, y: h * 0.08, width: w * 0.56, height: h * 0.66))
                p.move(to: CGPoint(x: w * 0.14, y: h * 0.26)); p.addLine(to: CGPoint(x: w * 0.14, y: h * 0.92)); p.addLine(to: CGPoint(x: w * 0.7, y: h * 0.92))
            case .gobbled, .other:
                p.addEllipse(in: CGRect(x: w * 0.12, y: h * 0.12, width: w * 0.76, height: h * 0.76))
                p.move(to: CGPoint(x: w * 0.32, y: h * 0.56)); p.addQuadCurve(to: CGPoint(x: w * 0.68, y: h * 0.56), control: CGPoint(x: w * 0.5, y: h * 0.78))
            }
            ctx.stroke(p, with: .color(Ink.pencil), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

extension Shot {
    var meta: String {
        let time = created.formatted(date: Calendar.current.isDateInToday(created) ? .omitted : .abbreviated, time: .shortened)
        let what = pages > 1 ? "\(kind.label) · \(pages) pages" : kind.label
        return "\(what) · \(time)"
    }
    func snippet(for query: String) -> String? {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty, let first = q.split(separator: " ").first, let r = text.lowercased().range(of: first) else { return nil }
        let start = text.index(r.lowerBound, offsetBy: -min(24, text.distance(from: text.startIndex, to: r.lowerBound)))
        let end = text.index(r.upperBound, offsetBy: min(30, text.distance(from: r.upperBound, to: text.endIndex)))
        return "…" + text[start..<end] + "…"
    }
}

/// One capture in the grid.
struct DocCard: View {
    let shot: Shot
    let url: URL
    let picked: Bool
    let query: String
    var order = 0
    @State private var hover = false
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // the picture lives in an overlay so it can never make the card wider than its slot
            Color.white
                .frame(height: 168)
                .overlay(alignment: .top) { ThumbView(url: url, fill: true) }
                .clipped()
            .overlay(alignment: .topTrailing) {
                if shot.starred { Text("★").font(.system(size: 15)).foregroundStyle(Ink.redPencil).padding(8).accessibilityLabel("starred") }
            }
            .overlay(alignment: .topLeading) {
                if picked {
                    Text("✓").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(Ink.bluePencil, in: Circle()).padding(8)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                }
            }
            Rectangle().fill(Ink.pencil.opacity(0.12)).frame(height: 1)
            HStack(alignment: .top, spacing: 9) {
                KindGlyph(kind: shot.kind).padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(shot.title).font(Fonts.hand(13)).foregroundStyle(Ink.pencil).lineLimit(1).truncationMode(.middle)
                    if let snip = shot.snippet(for: query) {
                        Text(snip).font(Fonts.hand(11)).foregroundStyle(Ink.pencil).lineLimit(2)
                            .padding(.horizontal, 3).background(Ink.highlighter.opacity(0.55))
                    } else {
                        Text(shot.meta).font(Fonts.hand(11)).foregroundStyle(Ink.graphite).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(picked ? Ink.bluePencil : Ink.pencil.opacity(hover ? 0.4 : 0.16), lineWidth: picked ? 2.5 : 1))
        .shadow(color: .black.opacity(hover ? 0.12 : 0.04), radius: hover ? 10 : 2, y: hover ? 5 : 1)
        .offset(y: hover ? -2 : 0)
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: hover)
        .animation(.spring(response: 0.25, dampingFraction: 0.55), value: picked)
        .opacity(shown || still ? 1 : 0)
        .offset(y: shown || still ? 0 : 12)
        .onAppear { withAnimation(.easeOut(duration: 0.35).delay(Double(min(order, 10)) * 0.035)) { shown = true } }
        .overlay(DragOut(shot: shot, hover: $hover))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAction { LibraryState.shared.click(shot) }
        .accessibilityLabel("\(shot.title), \(shot.meta)")
        .accessibilityAddTraits(picked ? [.isSelected, .isButton] : .isButton)
    }
}

/// One capture in the list view.
struct ShotRow: View {
    let shot: Shot
    let url: URL
    let picked: Bool
    let query: String
    @State private var hover = false

    var body: some View {
        HStack(spacing: 14) {
            ThumbView(url: url, fill: true)
                .frame(width: 60, height: 42, alignment: .top).clipped()
                .background(Color.white)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Ink.pencil.opacity(0.2), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            KindGlyph(kind: shot.kind)
            VStack(alignment: .leading, spacing: 1) {
                Text(shot.title).font(Fonts.hand(14)).foregroundStyle(Ink.pencil).lineLimit(1).truncationMode(.middle)
                if let snip = shot.snippet(for: query) {
                    Text(snip).font(Fonts.hand(11)).lineLimit(1).padding(.horizontal, 3).background(Ink.highlighter.opacity(0.55))
                }
            }
            Spacer()
            if shot.starred { Text("★").foregroundStyle(Ink.redPencil).accessibilityLabel("starred") }
            Text(shot.pages > 1 ? "\(shot.pages) pages" : shot.kind.label).font(Fonts.hand(12)).foregroundStyle(Ink.graphite).frame(width: 90, alignment: .leading)
            Text(shot.created.formatted(date: .abbreviated, time: .shortened)).font(Fonts.hand(12)).foregroundStyle(Ink.graphite).frame(width: 150, alignment: .trailing)
        }
        .padding(.horizontal, 10).frame(height: 54)
        .background(picked ? Ink.bluePencil.opacity(0.14) : hover ? Ink.wash.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay(DragOut(shot: shot, hover: $hover))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAction { LibraryState.shared.click(shot) }
        .accessibilityLabel("\(shot.title), \(shot.meta)")
        .accessibilityAddTraits(picked ? [.isSelected, .isButton] : .isButton)
    }
}

/// right-click menu, acts on the whole selection when the item is part of it
struct ShotMenu: View {
    @ObservedObject var st: LibraryState
    let shot: Shot
    var targets: [Shot] { st.selected.contains(shot.id) ? st.selection : [shot] }

    var body: some View {
        Button("open") { st.open(shot) }
        Button(shot.starred ? "unstar" : "star") { targets.forEach { Library.shared.toggleStar($0) } }
        Button("rename…") { st.renaming = shot }.disabled(targets.count > 1)
        Button("copy") { st.copy(targets) }
        Button("copy text") { Clip.copyText(targets) { ok in st.flash(ok ? "copied the text" : "no text in there") } }
        Button("pin to screen") { Pins.pin(targets) }
        Button("mark up…") { AppController.shared.showMarkup(shot) }.disabled(targets.count > 1)
        Menu("save as…") { ForEach(ExportFormat.allCases) { f in Button(f == .docx ? "Word (.docx)" : f.label) { st.export(targets, f) } } }
        Button("feed to Gobble") { st.feed(targets) }
        Button("show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(targets.map { Library.shared.url($0) }) }
        Divider()
        Button("move to Trash") { st.trash(targets) }
    }
}

/// Copies the words in shots: the text already read for search, or read now if it isn't yet.
@MainActor
enum Clip {
    static func copyText(_ shots: [Shot], done: @escaping (Bool) -> Void) {
        let lib = Library.shared
        let jobs = shots.map { ($0.ocrDone ? $0.text : nil, lib.sourceURL($0) ?? lib.url($0)) }
        Task.detached(priority: .userInitiated) {
            let text = jobs.map { $0.0 ?? Library.recognize($0.1) }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
            await MainActor.run {
                if !text.isEmpty {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                done(!text.isEmpty)
            }
        }
    }
}

struct CopyTextButton: View {
    let shots: [Shot]
    var size: CGFloat = 14
    @State private var label: String?

    var body: some View {
        Button {
            label = "reading…"
            Clip.copyText(shots) { ok in
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { label = ok ? "✓ copied" : "no text" }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withAnimation { label = nil } }
            }
        } label: {
            Text(label ?? "copy text").contentTransition(.opacity)
        }
        .buttonStyle(SketchButtonStyle(seed: 47, size: size))
        .disabled(label == "reading…")
        .help("copy the words in this shot")
    }
}

/// pick a format, then download
struct DownloadBar: View {
    @ObservedObject var st: LibraryState
    let list: [Shot]
    var size: CGFloat = 14
    @State private var done = false
    @State private var copied = false

    var body: some View {
        HStack(spacing: 6) {
            ChipPicker(options: [(.pdf, "PDF"), (.png, "PNG"), (.docx, "Word")], selection: $st.format)
            Button {
                guard st.download(list) else { return }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { done = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { withAnimation { done = false } }
            } label: {
                HStack(spacing: 5) {
                    Text(done ? "✓" : "↓").font(.system(size: size - 1, weight: .semibold))
                    Text(done ? "in Downloads" : "download")
                }
                .contentTransition(.opacity)
            }
            .buttonStyle(SketchButtonStyle(fill: done ? Ink.greenPencil.opacity(0.35) : Ink.highlighter, seed: 44, size: size))
            .accessibilityLabel("download as \(st.format.label)")
            Button {
                guard st.copyAs(list) else { return }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { copied = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { withAnimation { copied = false } }
            } label: {
                Text(copied ? "✓ copied" : "copy").contentTransition(.opacity)
            }
            .buttonStyle(SketchButtonStyle(fill: copied ? Ink.greenPencil.opacity(0.35) : Ink.wash.opacity(0.55), seed: 45, size: size))
            .accessibilityLabel("copy as \(st.format.label)")
        }
    }
}

/// shows up at the bottom when something's picked
struct ActionBar: View {
    @ObservedObject var st: LibraryState

    var body: some View {
        let list = st.selection
        HStack(spacing: 8) {
            Text("\(list.count) picked").font(Fonts.hand(14)).foregroundStyle(Ink.pencil).padding(.horizontal, 6)
            DownloadBar(st: st, list: list)
            divider
            CopyTextButton(shots: list)
            bar("pin") { Pins.pin(list) }
            bar("feed Gobble") { st.feed(list) }
            bar("trash", fill: Ink.redPencil.opacity(0.25)) { st.trash(list) }
            divider
            Button { st.selected.removeAll() } label: { Text("×").font(Fonts.hand(20)).frame(width: 34, height: 34).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(Ink.graphite)
                .accessibilityLabel("clear selection")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(PaperBackground())
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(SketchRect(radius: 16, seed: 12).stroke(Ink.pencil, lineWidth: 1.8))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    }

    private var divider: some View { Rectangle().fill(Ink.pencil.opacity(0.2)).frame(width: 1, height: 24) }

    private func bar(_ t: String, fill: Color = Ink.wash.opacity(0.5), _ a: @escaping () -> Void) -> some View {
        Button(t, action: a).buttonStyle(SketchButtonStyle(fill: fill, seed: t.count * 3, size: 14))
    }
}
