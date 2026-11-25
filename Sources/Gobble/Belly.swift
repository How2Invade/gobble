import SwiftUI
import AppKit

/// What Gobble has eaten so far. Reorder, toss things out, then spit it all out as one file.
struct BellyView: View {
    @ObservedObject var model: MascotModel
    @ObservedObject var prefs = Prefs.shared
    let close: () -> Void
    @State private var working = false
    @State private var dragging: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("my belly").font(Fonts.script(20)).foregroundStyle(Ink.pencil)
                Spacer()
                Button { close() } label: {
                    Text("×").font(Fonts.hand(22)).frame(width: 34, height: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Ink.graphite)
                .accessibilityLabel("close belly")
                .help("close")
            }
            if model.belly.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Text("empty...").font(Fonts.hand(16))
                    Text("drop pictures or PDFs on my face\nor select them in Finder and call me")
                        .font(Fonts.hand(12)).multilineTextAlignment(.center).foregroundStyle(Ink.graphite)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                Text("drag to reorder · page \(1)–\(model.belly.count)").font(Fonts.hand(11)).foregroundStyle(Ink.graphite)
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(Array(model.belly.enumerated()), id: \.element) { i, u in
                            row(i, u)
                                .onDrag { dragging = u; return NSItemProvider(object: u.absoluteString as NSString) }
                                .onDrop(of: [.text], delegate: Reorder(item: u, items: $model.belly, dragging: $dragging))
                        }
                    }
                    .padding(.vertical, 4)
                }
                ChipPicker(options: PageStyle.allCases.map { ($0, $0.label) }, selection: $prefs.pageStyle)
                if prefs.pageStyle != .screen {
                    ChipPicker(options: PDFLayout.allCases.map { ($0, $0.label) }, selection: $prefs.layout)
                }
                HStack(spacing: 8) {
                    Button("spit out PDF") { spit(.pdf) }.buttonStyle(SketchButtonStyle(fill: Ink.highlighter, seed: 21))
                    Menu {
                        Button("PNG (all stacked)") { spit(.png) }
                        Button("Word doc (.docx)") { spit(.docx) }
                        Divider()
                        Button("empty my belly") { withAnimation { model.belly.removeAll() } }
                    } label: { Text("more").font(Fonts.hand(14)) }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .sketched(radius: 9, fill: Ink.wash.opacity(0.5), seed: 33)
                }
                .disabled(working)
            }
        }
        .padding(16)
        .frame(width: 300, height: 430)
        .background(PaperBackground())
        .clipShape(SketchRect(radius: 16, roughness: 1.0, seed: 40))
        .overlay(SketchRect(radius: 16, roughness: 1.4, seed: 41).stroke(Ink.pencil, lineWidth: 2))
    }

    private func row(_ i: Int, _ u: URL) -> some View {
        HStack(spacing: 10) {
            Text("\(i + 1)").font(Fonts.hand(13)).foregroundStyle(Ink.graphite).frame(width: 18)
            Image(nsImage: Thumbs.icon(u)).resizable().aspectRatio(contentMode: .fit)
                .frame(width: 44, height: 44)
                .background(Color.white)
                .overlay(Rectangle().stroke(Ink.pencil.opacity(0.6), lineWidth: 1))
                .rotationEffect(.degrees(i % 2 == 0 ? -2 : 1.5))
            Text(u.deletingPathExtension().lastPathComponent).font(Fonts.hand(12)).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button { withAnimation { model.belly.removeAll { $0 == u } } } label: {
                Text("×").font(Fonts.hand(20)).frame(width: 34, height: 34).contentShape(Rectangle())
            }
                .buttonStyle(.plain).foregroundStyle(Ink.redPencil)
                .accessibilityLabel("take \(u.deletingPathExtension().lastPathComponent) out")
                .help("take it out")
        }
        .padding(6)
        .sketched(radius: 8, fill: dragging == u ? Ink.highlighter.opacity(0.4) : Color.white.opacity(0.4), width: 1.2, seed: i * 7 + 1)
    }

    private func spit(_ f: ExportFormat) {
        let files = model.belly
        working = true
        let name = "Gobbled \(Exporter.stamp)"
        let dest = Library.shared.newURL(name, f.ext)
        DispatchQueue.global(qos: .userInitiated).async {
            var err: Error?
            do {
                switch f {
                case .pdf: try Exporter.writeCombined(Exporter.sources(from: files), to: dest)
                case .png: if let img = Exporter.tallImage(from: files) { try Exporter.writePNG(img, to: dest) }
                case .docx: try Exporter.writeDOCX(Exporter.images(from: files), to: dest)
                }
            } catch { err = error }
            DispatchQueue.main.async {
                working = false
                if let err { model.say("oops: \(err.localizedDescription)"); return }
                Library.shared.addFile(dest, kind: .gobbled)
                Sound.play("Glass")
                model.say("blegh! there's your \(f.label)")
                withAnimation { model.belly.removeAll() }
                NSWorkspace.shared.activateFileViewerSelecting([dest])
            }
        }
    }
}

struct Reorder: DropDelegate {
    let item: URL
    @Binding var items: [URL]
    @Binding var dragging: URL?

    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != item, let from = items.firstIndex(of: d), let to = items.firstIndex(of: item) else { return }
        withAnimation(.spring(response: 0.3)) {
            items.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragging = nil; return true }
}
