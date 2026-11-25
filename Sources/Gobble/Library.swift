import AppKit
import PDFKit
import Vision

enum ShotKind: String, Codable, CaseIterable {
    case shot, long, pages, gobbled, other
    var label: String {
        switch self {
        case .shot: return "shot"
        case .long: return "long shot"
        case .pages: return "page shot"
        case .gobbled: return "gobbled"
        case .other: return "file"
        }
    }
}

struct Shot: Codable, Identifiable, Hashable {
    var id = UUID()
    var file: String            // name inside the library folder
    var source: String?         // the tall png behind a page shot
    var kind: ShotKind
    var created: Date
    var title: String
    var text: String = ""       // words found in the picture, for search
    var starred = false
    var pages = 1
    var ocrDone = false
    var frameHeight: Int?       // one screen's height, so "Screen size" pages match what you saw
}

/// All captures live as normal files in one folder (Pictures/Gobble by default).
/// A small index next to them keeps titles, stars and the searchable text.
@MainActor
final class Library: ObservableObject {
    static let shared = Library()
    @Published private(set) var items: [Shot] = []

    var folder: URL { Prefs.shared.saveFolder }
    private var indexURL: URL { folder.appendingPathComponent(".gobble-index.json") }
    private var ocrRunning = false

    private init() { load() }

    func url(_ s: Shot) -> URL { folder.appendingPathComponent(s.file) }
    func sourceURL(_ s: Shot) -> URL? { s.source.map { folder.appendingPathComponent($0) } }

    func load() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL),
           let list = try? JSONDecoder().decode([Shot].self, from: data) {
            items = list
        } else {
            items = []
        }
        sync()
    }

    /// picks up files you dropped in the folder yourself and forgets ones you deleted in Finder
    func sync() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles])) ?? []
        let known = Set(items.map(\.file) + items.compactMap(\.source))
        // gone from the folder (trashed in Finder, dragged to the Trash): forget it,
        // and take a page shot's tall picture with it, or it would come back as a new item
        let gone = items.filter { !fm.fileExists(atPath: url($0).path) }
        for s in gone { if let src = sourceURL(s) { try? fm.trashItem(at: src, resultingItemURL: nil) } }
        items.removeAll { s in gone.contains { $0.id == s.id } }
        var changed = !gone.isEmpty
        for f in files where !known.contains(f.lastPathComponent) {
            let ext = f.pathExtension.lowercased()
            guard ["png", "jpg", "jpeg", "heic", "pdf", "tiff", "webp", "docx"].contains(ext) else { continue }
            let date = (try? f.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            items.append(Shot(file: f.lastPathComponent, kind: .other, created: date, title: f.deletingPathExtension().lastPathComponent))
            changed = true
        }
        if changed { save() }
        runOCR()
    }

    func save() {
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: indexURL, options: .atomic) }
    }

    // MARK: adding

    private func uniqueURL(_ name: String, _ ext: String) -> URL {
        var u = folder.appendingPathComponent("\(name).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: u.path) {
            u = folder.appendingPathComponent("\(name) \(n).\(ext)"); n += 1
        }
        return u
    }

    @discardableResult
    func addImage(_ img: CGImage, kind: ShotKind) throws -> Shot {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "\(kind == .long ? "Long Shot" : "Shot") \(Exporter.stamp)"
        let u = uniqueURL(name, "png")
        try Exporter.writePNG(img, to: u)
        let s = Shot(file: u.lastPathComponent, kind: kind, created: Date(), title: name)
        items.insert(s, at: 0)
        save(); runOCR()
        return s
    }

    /// page shot: keeps the tall picture and writes the paged PDF next to it
    @discardableResult
    func addPages(tall: CGImage, frameHeight: Int, scale: CGFloat) throws -> Shot {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "Page Shot \(Exporter.stamp)"
        let src = uniqueURL(name, "png")
        try Exporter.writePNG(tall, to: src)
        let pages = Paginator.pages(from: tall, frameHeight: frameHeight)
        let pdf = uniqueURL(name, "pdf")
        try Exporter.writePDF(pages.map { .image($0, scale: scale) }, to: pdf)
        var s = Shot(file: pdf.lastPathComponent, source: src.lastPathComponent, kind: .pages, created: Date(), title: name, pages: pages.count)
        s.frameHeight = frameHeight
        items.insert(s, at: 0)
        save(); runOCR()
        return s
    }

    @discardableResult
    func addFile(_ u: URL, kind: ShotKind, pages: Int = 1) -> Shot {
        let s = Shot(file: u.lastPathComponent, kind: kind, created: Date(), title: u.deletingPathExtension().lastPathComponent, pages: pages)
        items.insert(s, at: 0)
        save(); runOCR()
        return s
    }

    /// a file dropped into the sketchbook window gets copied in (or just indexed, if it already lives here)
    func importFile(_ u: URL) {
        guard MascotModel.edible(u) || u.pathExtension.lowercased() == "docx" else { return }
        if u.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL { sync(); return }
        let dest = uniqueURL(u.deletingPathExtension().lastPathComponent, u.pathExtension)
        do {
            try FileManager.default.copyItem(at: u, to: dest)
            addFile(dest, kind: .other)
        } catch { NSLog("import: \(error)") }
    }

    func newURL(_ name: String, _ ext: String) -> URL {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return uniqueURL(name, ext)
    }

    // MARK: editing

    func toggleStar(_ s: Shot) { update(s) { $0.starred.toggle() } }

    func rename(_ s: Shot, to title: String) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
        guard !clean.isEmpty else { return }
        let old = url(s)
        let new = uniqueURL(clean, old.pathExtension)
        do {
            try FileManager.default.moveItem(at: old, to: new)
            update(s) { $0.file = new.lastPathComponent; $0.title = clean }
        } catch { NSLog("rename: \(error)") }
    }

    func trash(_ list: [Shot]) {
        for s in list {
            try? FileManager.default.trashItem(at: url(s), resultingItemURL: nil)
            if let src = sourceURL(s) { try? FileManager.default.trashItem(at: src, resultingItemURL: nil) }
        }
        let ids = Set(list.map(\.id))
        items.removeAll { ids.contains($0.id) }
        save()
    }

    private func update(_ s: Shot, _ f: (inout Shot) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == s.id }) else { return }
        f(&items[i])
        save()
    }

    // MARK: export

    /// the pages that make up an item, in whatever page style is set right now
    func pageImages(_ s: Shot) -> [CGImage] {
        if let src = sourceURL(s), let tall = Exporter.loadImage(src) {
            return Paginator.pages(from: tall, frameHeight: s.frameHeight ?? Int(CGFloat(tall.width) * 0.62))
        }
        return Exporter.images(from: [url(s)])
    }

    func sources(_ s: Shot) -> [PageSource] {
        if let src = sourceURL(s), let img = Exporter.loadImage(src) { return [.image(img, scale: Exporter.imageScale(img))] }
        return Exporter.sources(from: [url(s)])
    }

    func fullImage(_ s: Shot) -> CGImage? {
        if let src = sourceURL(s), let img = Exporter.loadImage(src) { return img }
        if url(s).pathExtension.lowercased() == "pdf" { return Exporter.tallImage(from: [url(s)]) }
        return Exporter.loadImage(url(s))
    }

    func export(_ list: [Shot], as format: ExportFormat, to dest: URL) throws {
        switch format {
        case .pdf:
            if list.count == 1, list[0].kind == .pages {
                // a page shot is already cut into pages
                try Exporter.writePDF(pageImages(list[0]).map { .image($0, scale: Exporter.imageScale($0)) }, to: dest)
            } else {
                try Exporter.writeCombined(list.flatMap { sources($0) }, to: dest)
            }
        case .png:
            let imgs = list.compactMap { fullImage($0) }
            guard let img = imgs.count == 1 ? imgs.first : Pixels.stack(imgs.map { $0 }) else { return }
            try Exporter.writePNG(img, to: dest)
        case .docx:
            try Exporter.writeDOCX(list.flatMap { pageImages($0) }, to: dest)
        }
    }

    // MARK: search text

    func runOCR() {
        guard !ocrRunning, let next = items.first(where: { !$0.ocrDone }) else { return }
        ocrRunning = true
        let target = sourceURL(next) ?? url(next)
        let id = next.id
        Task.detached(priority: .utility) {
            let text = Library.recognize(target)
            await MainActor.run {
                if let i = self.items.firstIndex(where: { $0.id == id }) {
                    self.items[i].text = text
                    self.items[i].ocrDone = true
                    self.save()
                }
                self.ocrRunning = false
                self.runOCR()
            }
        }
    }

    nonisolated static func recognize(_ u: URL) -> String {
        var images: [CGImage] = []
        if u.pathExtension.lowercased() == "pdf" {
            if let doc = PDFDocument(url: u), let s = doc.string, s.count > 20 { return s }
            if let doc = CGPDFDocument(u as CFURL) {
                for i in 1...min(max(doc.numberOfPages, 1), 12) { if let p = doc.page(at: i), let img = Exporter.render(p) { images.append(img) } }
            }
        } else if let img = Exporter.loadImage(u) {
            // tall pictures go in chunks so the text isn't squashed to nothing
            let chunk = max(img.width, 1400)
            var y = 0
            while y < img.height && images.count < 30 {
                if let c = Pixels.crop(img, top: y, height: min(chunk, img.height - y)) { images.append(c) }
                y += chunk
            }
        }
        var out: [String] = []
        for img in images {
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            try? VNImageRequestHandler(cgImage: img).perform([req])
            out += (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        }
        return out.joined(separator: " ")
    }
}
