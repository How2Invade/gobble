import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum LibFilter: String, CaseIterable { case all, shots, long, pages, gobbled, starred }
enum LibSort: String, CaseIterable { case newest, oldest, name }

extension Thumbs {
    private static let covers = NSCache<NSString, NSImage>()

    /// card thumbnail: for long pictures show the top of the page instead of a skinny sliver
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

struct LibraryView: View {
    @ObservedObject var lib = Library.shared
    @ObservedObject var prefs = Prefs.shared
    @State private var query = ""
    @State private var filter: LibFilter = .all
    @State private var sort: LibSort = .newest
    @State private var selected: Set<UUID> = []
    @State private var preview: Shot?
    @State private var renaming: Shot?
    @State private var newName = ""
    @State private var toast: String?

    private var shown: [Shot] {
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

    private var selection: [Shot] { lib.items.filter { selected.contains($0.id) } }

    var body: some View {
        ZStack {
            PaperBackground().ignoresSafeArea()
            // notebook margin line
            HStack { Rectangle().fill(Ink.redPencil.opacity(0.35)).frame(width: 1.5).padding(.leading, 26); Spacer() }.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 14) {
                header
                controls
                if shown.isEmpty { empty } else { grid }
            }
            .padding(.horizontal, 40).padding(.top, 26)

            if let toast {
                VStack { Spacer(); Bubble(text: toast).padding(.bottom, 24) }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(minWidth: 760, minHeight: 520)
        .sheet(item: $preview) { s in PreviewSheet(shot: s, close: { preview = nil }, export: { f in exportPanel([s], f) }) }
        .sheet(item: $renaming) { s in renameSheet(s) }
        .onExitCommand { selected.removeAll() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            if let face = Art.mascot("happy") {
                Image(nsImage: face).resizable().aspectRatio(contentMode: .fit).frame(width: 54).rotationEffect(.degrees(-6))
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("Gobble").font(Fonts.script(30)).foregroundStyle(Ink.pencil)
                Text("\(lib.items.count) things in the sketchbook").font(Fonts.hand(12)).foregroundStyle(Ink.graphite)
            }
            Spacer()
            HStack(spacing: 6) {
                Text("⌕").font(Fonts.hand(18)).foregroundStyle(Ink.graphite)
                TextField("search, even words inside shots", text: $query)
                    .textFieldStyle(.plain)
                    .font(Fonts.hand(14))
                    .frame(width: 240)
                if !query.isEmpty {
                    Button { query = "" } label: { Text("×").font(Fonts.hand(15)) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .sketched(radius: 10, fill: Color.white.opacity(0.5), seed: 77)
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            ChipPicker(options: [(.all, "all"), (.shots, "shots"), (.long, "long"), (.pages, "pages"), (.gobbled, "gobbled"), (.starred, "★")], selection: $filter)
            Spacer()
            if !selected.isEmpty {
                Text("\(selected.count) picked").font(Fonts.hand(13)).foregroundStyle(Ink.graphite)
                Menu {
                    ForEach(ExportFormat.allCases) { f in Button("as \(f.label)") { exportPanel(selection, f) } }
                    Divider()
                    Button("feed to Gobble") { AppController.shared.mascot.eat(selection.map { lib.url($0) }, from: nil); AppController.shared.mascot.show() }
                    Button("move to Trash") { lib.trash(selection); selected.removeAll() }
                } label: { Text("combine & save").font(Fonts.hand(13)) }
                .menuStyle(.borderlessButton).fixedSize()
                .padding(.horizontal, 10).padding(.vertical, 3)
                .sketched(radius: 9, fill: Ink.highlighter.opacity(0.8), seed: 61)
            }
            Menu {
                Picker("sort", selection: $sort) {
                    Text("newest first").tag(LibSort.newest)
                    Text("oldest first").tag(LibSort.oldest)
                    Text("by name").tag(LibSort.name)
                }.pickerStyle(.inline)
            } label: { Text("sort: \(sort.rawValue)").font(Fonts.hand(13)) }
            .menuStyle(.borderlessButton).fixedSize()
            Button("open folder") { NSWorkspace.shared.open(lib.folder) }.buttonStyle(SketchButtonStyle(seed: 90, size: 13))
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Spacer()
            Text(query.isEmpty ? "nothing here yet" : "couldn't find \"\(query)\"").font(Fonts.script(20))
            Text("double tap \(prefs.trigger.label) and I'll pop up").font(Fonts.hand(14)).foregroundStyle(Ink.graphite)
            Spacer()
        }.frame(maxWidth: .infinity)
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 240), spacing: 26)], spacing: 30) {
                ForEach(shown) { s in
                    Card(shot: s, url: lib.url(s), picked: selected.contains(s.id), query: query)
                        .onTapGesture(count: 2) { preview = s }
                        .onTapGesture { if NSEvent.modifierFlags.contains(.command) { toggle(s) } else { selected = selected == [s.id] ? [] : [s.id] } }
                        .onDrag { NSItemProvider(contentsOf: lib.url(s)) ?? NSItemProvider() }
                        .contextMenu { menu(s) }
                }
            }
            .padding(.vertical, 18).padding(.horizontal, 6)
        }
    }

    @ViewBuilder private func menu(_ s: Shot) -> some View {
        Button("open") { preview = s }
        Button(s.starred ? "unstar" : "star ★") { lib.toggleStar(s) }
        Button("rename…") { newName = s.title; renaming = s }
        Button("copy") { copy(s) }
        Menu("save as") { ForEach(ExportFormat.allCases) { f in Button(f.label) { exportPanel([s], f) } } }
        Button("feed to Gobble") { AppController.shared.mascot.eat([lib.url(s)], from: nil); AppController.shared.mascot.show() }
        Button("show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([lib.url(s)]) }
        Divider()
        Button("move to Trash") { lib.trash([s]); selected.remove(s.id) }
    }

    private func toggle(_ s: Shot) { if selected.contains(s.id) { selected.remove(s.id) } else { selected.insert(s.id) } }

    private func copy(_ s: Shot) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let img = lib.fullImage(s) { pb.writeObjects([NSImage(cgImage: img, size: .zero)]) }
        pb.writeObjects([lib.url(s) as NSURL])
        flash("copied!")
    }

    private func flash(_ s: String) {
        withAnimation(.spring()) { toast = s }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withAnimation { if toast == s { toast = nil } } }
    }

    private func exportPanel(_ list: [Shot], _ f: ExportFormat) {
        guard !list.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [f == .pdf ? .pdf : f == .png ? .png : UTType(filenameExtension: "docx") ?? .data]
        panel.nameFieldStringValue = (list.count == 1 ? list[0].title : "Gobble bundle \(Exporter.stamp)") + "." + f.ext
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            try lib.export(list, as: f, to: dest)
            flash("saved \(f.label)!")
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        } catch { flash("oops: \(error.localizedDescription)") }
    }

    private func renameSheet(_ s: Shot) -> some View {
        VStack(spacing: 14) {
            Text("new name").font(Fonts.script(18))
            TextField("", text: $newName).textFieldStyle(.plain).font(Fonts.hand(15))
                .padding(8).sketched(radius: 8, fill: .white.opacity(0.6), seed: 3)
                .onSubmit { lib.rename(s, to: newName); renaming = nil }
            HStack {
                Button("nah") { renaming = nil }.buttonStyle(SketchButtonStyle(seed: 2))
                Button("rename") { lib.rename(s, to: newName); renaming = nil }.buttonStyle(SketchButtonStyle(fill: Ink.highlighter, seed: 9))
            }
        }
        .padding(24).frame(width: 340)
        .background(PaperBackground())
    }
}

/// A taped polaroid of one capture.
struct Card: View {
    let shot: Shot
    let url: URL
    let picked: Bool
    let query: String
    @State private var hover = false

    private var tilt: Double {
        let h = Int(shot.id.uuid.0) + Int(shot.id.uuid.5)
        return Double(h % 7) * 0.45 - 1.4
    }
    private var snippet: String? {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty, let first = q.split(separator: " ").first,
              let r = shot.text.lowercased().range(of: first) else { return nil }
        let start = shot.text.index(r.lowerBound, offsetBy: -min(24, shot.text.distance(from: shot.text.startIndex, to: r.lowerBound)))
        let end = shot.text.index(r.upperBound, offsetBy: min(30, shot.text.distance(from: r.upperBound, to: shot.text.endIndex)))
        return "…" + shot.text[start..<end] + "…"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(nsImage: Thumbs.cover(url))
                .resizable().aspectRatio(contentMode: .fill)
                .frame(height: 150).frame(maxWidth: .infinity)
                .clipped()
                .overlay(Rectangle().stroke(Ink.pencil.opacity(0.25), lineWidth: 1))
                .overlay(alignment: .bottomTrailing) {
                    if shot.pages > 1 || shot.kind != .shot {
                        Text(shot.pages > 1 ? "\(shot.pages) pages" : shot.kind.label)
                            .font(Fonts.hand(10)).padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Ink.paper.opacity(0.92)).overlay(Rectangle().stroke(Ink.pencil.opacity(0.5), lineWidth: 0.8))
                            .padding(6)
                    }
                }
            HStack(alignment: .firstTextBaseline) {
                Text(shot.title).font(Fonts.hand(12)).foregroundStyle(Ink.pencil).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if shot.starred { Text("★").font(.system(size: 12)).foregroundStyle(Ink.redPencil) }
            }
            if let snippet {
                Text(snippet).font(Fonts.hand(10)).foregroundStyle(Ink.graphite).lineLimit(2)
                    .padding(.horizontal, 3).background(Ink.highlighter.opacity(0.45))
            } else {
                Text(shot.created.formatted(date: .abbreviated, time: .shortened)).font(Fonts.hand(10)).foregroundStyle(Ink.graphite)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.92))
        .overlay(Rectangle().stroke(picked ? Ink.bluePencil : Ink.pencil.opacity(0.18), lineWidth: picked ? 2.5 : 1))
        .shadow(color: .black.opacity(hover ? 0.22 : 0.12), radius: hover ? 10 : 4, x: 1, y: hover ? 6 : 3)
        .overlay(alignment: .top) { Tape(color: shot.kind == .pages ? Ink.bluePencil : shot.kind == .long ? Ink.greenPencil : Ink.highlighter, angle: tilt * 2).offset(y: -9) }
        .rotationEffect(.degrees(hover ? 0 : tilt))
        .scaleEffect(hover ? 1.03 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.65), value: hover)
        .onHover { hover = $0 }
        .contentShape(Rectangle())
    }
}

struct PreviewSheet: View {
    let shot: Shot
    let close: () -> Void
    let export: (ExportFormat) -> Void
    @State private var pages: [CGImage] = []

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(shot.title).font(Fonts.script(16)).lineLimit(1)
                Spacer()
                ForEach(ExportFormat.allCases) { f in
                    Button(f.label) { export(f) }.buttonStyle(SketchButtonStyle(fill: f == .pdf ? Ink.highlighter : Ink.wash.opacity(0.5), seed: f.label.count, size: 13))
                }
                Button("done") { close() }.buttonStyle(SketchButtonStyle(seed: 50, size: 13))
            }
            ScrollView {
                VStack(spacing: 16) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { i, img in
                        VStack(spacing: 4) {
                            Image(nsImage: NSImage(cgImage: img, size: .zero)).resizable().aspectRatio(contentMode: .fit)
                                .background(Color.white)
                                .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
                            if pages.count > 1 { Text("page \(i + 1)").font(Fonts.hand(11)).foregroundStyle(Ink.graphite) }
                        }
                    }
                }
                .padding(20)
            }
            .background(Ink.wash.opacity(0.35))
            .overlay { if pages.isEmpty { Text("flipping pages…").font(Fonts.hand(14)) } }
        }
        .task {
            try? await Task.sleep(nanoseconds: 50_000_000) // let the sheet appear first
            pages = Library.shared.pageImages(shot)
        }
        .padding(18)
        .frame(width: 720, height: 640)
        .background(PaperBackground())
    }
}
