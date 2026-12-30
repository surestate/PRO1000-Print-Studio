import SwiftUI
import AppKit
import ImageIO

// Digital negatives. The file arrives already inverted, flipped and curved, so nothing here
// converts, resamples or adjusts it. Positive printing does not use any of this.

enum NegativeSize: String, CaseIterable, Identifiable {
    case exact810, fourUp, fileSize
    var id: String { rawValue }
    var label: String {
        switch self {
        case .exact810: return "8 × 10"
        case .fourUp: return "4-up"
        case .fileSize: return "File's size"
        }
    }
    /// Exact size of a single negative in points, short side first. Nil for the other modes.
    var points: (short: Double, long: Double)? {
        switch self {
        case .exact810: return (576, 720)
        case .fourUp, .fileSize: return nil
        }
    }
}

struct NegativePreset: Codable, Identifiable, Equatable {
    var name: String
    var curve = ""
    var exposure = ""
    var chemistry = ""
    var notes = ""
    var id: String { name }

    static let defaults = [NegativePreset(name: "Pt/Pd"), NegativePreset(name: "Cyanotype")]
}

/// Printer settings for negatives, fixed so every negative goes out the same way.
/// They follow the Professional Print & Layout setup the curve was built on, except that the
/// driver file has nothing equivalent to that app's "Hard Tone" strength.
enum NegativeDriver {
    static let mediaCode = "50"          // Photo Paper Plus Glossy II
    static var sheet: SheetSize { SheetSize.all[0] }     // A4

    static let summary = "A4 · Photo Paper Plus Glossy II · manual feed · Super Fine · Black and White Photo (neutral) · clear coat Auto · bordered"

    static func page() throws -> PPDFile.PageSize {
        guard let p = Canon.page(for: sheet, mediaCode: mediaCode, bleed: false) else {
            throw PipelineError.failed("Could not read the A4 page from the Canon driver.")
        }
        return p
    }

    static func options() throws -> [(String, String)] {
        guard let ppd = Canon.ppd else { throw PipelineError.failed("Could not read the Canon driver.") }
        let wanted: [(String, String)] = [
            ("PageSize", try page().name),
            ("CNIJMediaType", mediaCode),
            ("CNIJMediaSupply", "38"),          // Manual Feed
            ("CNIJPrintMode2", "5"),            // Custom, so the quality below is the one used
            ("CNIJPrintQuality", "0"),          // Super Fine
            ("CNIJPQualitySlider", "5"),
            ("CNIJGrayScale", "1"),
            ("CNIJGrayScaleCheckBox", "1"),
            ("CNIJMonochromeType", "2"),        // Black and White
            ("CNIJClearCoatArea", "1"),         // Auto
            ("CNIJIntent2", "5"),               // Perceptual, as Professional Print & Layout showed
            ("ColorModel", "RGB16"),
        ]
        // Refuse to print rather than let the driver fall back to something else without saying so.
        for (k, v) in wanted where k != "PageSize" {
            if ppd.option(k)?.label(for: v) == nil {
                throw PipelineError.failed("The driver no longer offers \(k)=\(v). Nothing was sent.")
            }
        }
        let broken = ppd.conflicts(in: Dictionary(uniqueKeysWithValues: wanted))
        if !broken.isEmpty { throw PipelineError.failed("The driver does not allow these negative settings. Nothing was sent.") }
        return wanted + [("print-scaling", "none")]
    }
}

struct NegativeSlot {
    let url: URL
    let thumbnail: CGImage
    let problem: String?

    init?(url: URL) {
        let opts: [String: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways as String: true,
            kCGImageSourceThumbnailMaxPixelSize as String: 900,
        ]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let full = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let props = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any]) ?? [:]
        let turn = (props[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
        self.url = url
        self.thumbnail = thumb
        if full.colorSpace?.model != .rgb {
            problem = "not an RGB file."
        } else if turn > 1 {
            problem = "has a rotation flag. Save it again from Photoshop."
        } else {
            problem = nil
        }
    }
}

/// Four negatives, 2 × 2, inside one 8 × 10 in area centred on the A4 film, so all four tape windows
/// fit on one coated sheet. A gap between the positions leaves room for the tape.
/// Each picture keeps its own shape. Landscape files are turned to fit.
enum FourUp {
    static let layoutName = "2 × 2 inside 8 × 10 in"

    static func sheetGeometry() -> (canvas: CGSize, area: CGRect) {
        if let p = try? NegativeDriver.page() { return (p.size, p.imageableArea) }
        return (CGSize(width: NegativeDriver.sheet.paperW, height: NegativeDriver.sheet.paperH),
                CGRect(x: 9.64, y: 14.17, width: 576, height: 819.22))
    }

    /// The whole 8 × 10 in area, in page points with the origin at the bottom left.
    static func block() -> CGRect {
        let (canvas, area) = sheetGeometry()
        return CGRect(x: area.midX - 288, y: (canvas.height - 720) / 2, width: 576, height: 720)
    }

    /// Position 0 to 3: top left, top right, bottom left, bottom right. `gap` is in points.
    static func cell(_ i: Int, gap: Double) -> CGRect {
        let all = block()
        let g = CGFloat(gap)
        let w = (all.width - g) / 2
        let h = (all.height - g) / 2
        return CGRect(x: all.minX + CGFloat(i % 2) * (w + g),
                      y: all.minY + (i < 2 ? h + g : 0),
                      width: w, height: h)
    }

    /// The part of a position the picture covers: its own shape, inside the border.
    static func fitted(_ image: CGImage, in cell: CGRect, inset: Double) -> CGRect {
        let box = cell.insetBy(dx: CGFloat(inset), dy: CGFloat(inset))
        let long = CGFloat(max(image.width, image.height))
        let short = CGFloat(min(image.width, image.height))
        let f = min(box.width / short, box.height / long)
        return CGRect(x: box.midX - short * f / 2, y: box.midY - long * f / 2,
                      width: short * f, height: long * f)
    }

    private static func draw(_ image: CGImage, in cell: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.interpolationQuality = .high
        if image.width > image.height {
            ctx.translateBy(x: cell.maxX, y: cell.minY)
            ctx.rotate(by: .pi / 2)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: cell.height, height: cell.width))
        } else {
            ctx.draw(image, in: cell)
        }
        ctx.restoreGState()
    }

    /// The file's pixel values, relabelled without changing any of them.
    static func untouched(_ url: URL) throws -> CGImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let full = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let out = full.copy(colorSpace: srgb) else {
            throw PipelineError.failed("Could not prepare \(url.lastPathComponent).")
        }
        return out
    }

    static func write(_ urls: [URL?], inset: Double, gap: Double, title: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PRO1000Print", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let out = dir.appendingPathComponent("\(safe)-\(Int(Date().timeIntervalSince1970)).pdf")
        var box = CGRect(origin: .zero, size: sheetGeometry().canvas)
        // Read every file before starting the page, so a missing one stops the whole job.
        var images: [(Int, CGImage)] = []
        for (i, u) in urls.enumerated() {
            if let u = u { images.append((i, try untouched(u))) }
        }
        guard let ctx = CGContext(out as CFURL, mediaBox: &box, nil) else {
            throw PipelineError.failed("Could not create the PDF.")
        }
        ctx.beginPDFPage(nil)
        for (i, image) in images { draw(image, in: fitted(image, in: cell(i, gap: gap), inset: inset), ctx: ctx) }
        ctx.endPDFPage()
        ctx.closePDF()
        return out
    }

    /// A picture of the whole sheet for the screen.
    static func preview(_ slots: [NegativeSlot?], inset: Double, gap: Double) -> NSImage? {
        guard slots.contains(where: { $0 != nil }) else { return nil }
        let canvas = sheetGeometry().canvas
        let k: CGFloat = 2
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: Int(canvas.width * k), height: Int(canvas.height * k),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: canvas.width * k, height: canvas.height * k))
        ctx.scaleBy(x: k, y: k)
        for (i, s) in slots.enumerated() {
            let c = cell(i, gap: gap)
            if let s = s {
                let r = fitted(s.thumbnail, in: c, inset: inset)
                draw(s.thumbnail, in: r, ctx: ctx)
                if inset > 0 {
                    // Where the tape goes.
                    ctx.setStrokeColor(CGColor(red: 0.8, green: 0.2, blue: 0.15, alpha: 1))
                    ctx.stroke(r.insetBy(dx: CGFloat(-inset), dy: CGFloat(-inset)), width: 0.7)
                }
            }
            ctx.setStrokeColor(CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))
            ctx.stroke(c, width: 0.5)
        }
        // The 8 × 10 in outline. Screen only, like the other guide lines.
        ctx.setStrokeColor(CGColor(red: 0.3, green: 0.3, blue: 0.3, alpha: 1))
        ctx.stroke(block(), width: 0.8)
        return ctx.makeImage().map { NSImage(cgImage: $0, size: .zero) }
    }
}

final class NegativeState: ObservableObject {
    static let shared = NegativeState()

    @Published var url: URL?
    @Published var preview: NSImage?
    @Published var pixels: CGSize = .zero
    @Published var dpi: Double = 300
    @Published var profileName = ""
    @Published var problem: String?       // why this file cannot be printed
    @Published var size: NegativeSize = .exact810 {
        didSet {
            guard size != oldValue else { return }
            message = ""
            // Carry the open picture across when switching between one and four.
            if size == .fourUp, slots.allSatisfy({ $0 == nil }), let u = url {
                setSlot(0, u)
            } else if oldValue == .fourUp, url == nil, let first = slots.compactMap({ $0 }).first {
                loadSingle(first.url)
            }
        }
    }
    /// Four up: top left, top right, bottom left, bottom right.
    @Published var slots: [NegativeSlot?] = [nil, nil, nil, nil] { didSet { sheetPreview = FourUp.preview(slots, inset: borderPoints, gap: gapPoints) } }
    @Published var sheetPreview: NSImage?
    /// Black border wanted on the finished print, in mm. The picture is made smaller by this much on
    /// each side, leaving clear film for the coating to show through. 0 = no border.
    @Published var border: Double = (UserDefaults.standard.object(forKey: "negativeBorder") as? Double) ?? 3 {
        didSet {
            UserDefaults.standard.set(border, forKey: "negativeBorder")
            sheetPreview = FourUp.preview(slots, inset: borderPoints, gap: gapPoints)
        }
    }
    var borderPoints: Double { border * 72 / 25.4 }
    /// Four up: least space between neighbouring positions, in mm, for the masking tape.
    @Published var tapeGap: Double = (UserDefaults.standard.object(forKey: "negativeTapeGap") as? Double) ?? 12 {
        didSet {
            UserDefaults.standard.set(tapeGap, forKey: "negativeTapeGap")
            sheetPreview = FourUp.preview(slots, inset: borderPoints, gap: gapPoints)
        }
    }
    var gapPoints: Double { tapeGap * 72 / 25.4 }
    /// The border in use: none when printing at the file's own size.
    private var inset: Double { size == .fileSize ? 0 : borderPoints }
    @Published var copies = 1
    @Published var message = ""
    @Published var busy = false
    @Published var presets: [NegativePreset] { didSet { savePresets() } }
    @Published var presetName: String { didSet { UserDefaults.standard.set(presetName, forKey: "negativePreset") } }

    private init() {
        var stored = NegativePreset.defaults
        if let data = UserDefaults.standard.data(forKey: "negativePresets"),
           let p = try? JSONDecoder().decode([NegativePreset].self, from: data), !p.isEmpty {
            stored = p
        }
        presets = stored
        presetName = UserDefaults.standard.string(forKey: "negativePreset") ?? stored[0].name
    }

    private func savePresets() {
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: "negativePresets")
        }
    }

    var presetIndex: Int { presets.firstIndex { $0.name == presetName } ?? 0 }
    var preset: NegativePreset { presets[presetIndex] }

    func openPanel() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.tiff, .png, .jpeg]
        p.allowsMultipleSelection = size == .fourUp
        if p.runModal() == .OK { p.urls.forEach { load($0) } }
    }

    /// Opens a file: into the next empty position when printing four up.
    func load(_ u: URL) {
        guard size == .fourUp else { loadSingle(u); return }
        if let i = slots.firstIndex(where: { $0 == nil }) {
            setSlot(i, u)
        } else {
            message = "All four positions are full. Remove one first."
        }
    }

    func setSlot(_ i: Int, _ u: URL) {
        guard let s = NegativeSlot(url: u) else {
            message = "Could not open \(u.lastPathComponent)."
            return
        }
        message = ""
        slots[i] = s
    }

    func chooseSlot(_ i: Int) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.tiff, .png, .jpeg]
        p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { setSlot(i, u) }
    }

    /// Fills every position with the first picture, for testing exposure or coating.
    func repeatFirst() {
        guard let first = slots.compactMap({ $0 }).first else { return }
        slots = [first, first, first, first]
    }

    private func loadSingle(_ u: URL) {
        url = nil
        preview = nil
        pixels = .zero
        problem = nil
        message = ""
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil),
              let full = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            message = "Could not open \(u.lastPathComponent)."
            return
        }
        let props = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any]) ?? [:]
        let d = (props[kCGImagePropertyDPIWidth as String] as? NSNumber)?.doubleValue ?? 0
        let turn = (props[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
        dpi = d > 1 ? d : 300
        profileName = (props[kCGImagePropertyProfileName as String] as? String) ?? "no profile"
        pixels = CGSize(width: full.width, height: full.height)
        url = u
        preview = NSImage(cgImage: full, size: .zero)
        if full.colorSpace?.model != .rgb {
            problem = "This file is not RGB. Convert it in Photoshop as you do for Professional Print & Layout."
        } else if turn > 1 {
            problem = "This file carries a rotation flag. Flatten and save it again from Photoshop."
        }
    }

    /// Image size on the sheet in points, short side first.
    private var printSize: (short: Double, long: Double) {
        if let target = size.points {
            let a = Double(max(pixels.width, pixels.height)) / max(Double(min(pixels.width, pixels.height)), 1)
            if inset > 0 {
                // Any shape: fit it inside the chosen size, less the border all round.
                let s = target.short - 2 * inset
                let l = target.long - 2 * inset
                return a >= l / s ? (l / a, l) : (s, s * a)
            }
            if abs(a - 1.25) <= 0.004 { return target }
            // Wrong shape (printing is off): show the whole picture inside the chosen size, never squashed.
            return a > 1.25 ? (target.long / a, target.long) : (target.short, target.short * a)
        }
        let w = Double(pixels.width) / dpi * 72
        let h = Double(pixels.height) / dpi * 72
        return (min(w, h), max(w, h))
    }

    var shownImage: NSImage? { size == .fourUp ? sheetPreview : preview }

    var layout: LayoutResult? {
        let sheet = NegativeDriver.sheet
        if size == .fourUp {
            guard slots.contains(where: { $0 != nil }) else { return nil }
            let (canvas, area) = FourUp.sheetGeometry()
            let all = CGRect(origin: .zero, size: canvas)
            return LayoutResult(canvasW: Double(canvas.width), canvasH: Double(canvas.height),
                                pageW: Double(canvas.width), pageH: Double(canvas.height),
                                landscape: false, bleed: false, margin: Double(area.minX),
                                rect: all, trim: all, otherCell: nil, cropMarks: false, markScale: sheet.markScale)
        }
        guard pixels.width > 0, pixels.height > 0 else { return nil }
        let page = try? NegativeDriver.page()
        let canvasW = page.map { Double($0.size.width) } ?? sheet.paperW
        let canvasH = page.map { Double($0.size.height) } ?? sheet.paperH
        let area = page?.imageableArea ?? CGRect(x: 9.64, y: 14.17, width: 576, height: 819.22)
        let landscape = pixels.width > pixels.height
        let (short, long) = printSize
        // Where it sits on the sheet as fed (portrait): centred across the printable width.
        let x = Double(area.midX) - short / 2
        let y = min(max((canvasH - long) / 2, Double(area.minY)), Double(area.maxY) - long)
        let rect = landscape
            ? CGRect(x: y, y: canvasW - x - short, width: long, height: short)
            : CGRect(x: x, y: y, width: short, height: long)
        return LayoutResult(canvasW: canvasW, canvasH: canvasH,
                            pageW: landscape ? canvasH : canvasW, pageH: landscape ? canvasW : canvasH,
                            landscape: landscape, bleed: false, margin: Double(area.minX),
                            rect: rect, trim: rect, otherCell: nil, cropMarks: false, markScale: sheet.markScale)
    }

    /// Why the Print button is off, if it is.
    var blocker: String? {
        if size == .fourUp {
            if slots.allSatisfy({ $0 == nil }) { return "Add up to four negatives. Drop them here or press ⌘O." }
            for (i, s) in slots.enumerated() {
                if let p = s?.problem { return "Position \(i + 1): \(p)" }
            }
            return nil
        }
        if url == nil { return "Drop a negative here, or press ⌘O." }
        if let p = problem { return p }
        let short = Double(min(pixels.width, pixels.height))
        let long = Double(max(pixels.width, pixels.height))
        if size.points != nil && inset == 0 && abs(long / short - 1.25) > 0.004 {
            return String(format: "The film is A4, but this picture is not 4 : 5 in shape (it is 1 : %.3f, 4 : 5 is 1 : 1.250). Add a border below, or crop it to 4 : 5 in Photoshop.", long / short)
        }
        let area = (try? NegativeDriver.page())?.imageableArea ?? CGRect(x: 9.64, y: 14.17, width: 576, height: 819.22)
        if printSize.short > Double(area.width) + 0.5 || printSize.long > Double(area.height) + 0.5 {
            return "At its own size this file is bigger than the printable part of A4."
        }
        return nil
    }

    var sizeText: String {
        if size == .fourUp {
            let n = slots.compactMap { $0 }.count
            return n == 0 ? "" : "A4 film, 4-up \(FourUp.layoutName), \(n) of 4 filled"
        }
        guard url != nil else { return "" }
        if blocker != nil { return "On an A4 sheet. Not ready to print, see the note on the right." }
        let (short, long) = printSize
        let ppi = Double(max(pixels.width, pixels.height)) / (long / 72)
        var text = String(format: "Prints %.1f × %.1f mm, %.0f ppi, %@", short / 72 * 25.4, long / 72 * 25.4, ppi, profileName)
        if inset > 0 {
            let w = pixels.width > pixels.height ? long : short
            let h = pixels.width > pixels.height ? short : long
            text += "\n" + tapeText(w, h)
        }
        return text
    }

    /// The opening to tape on the paper: the picture plus the border on every side.
    private func tapeText(_ w: Double, _ h: Double) -> String {
        String(format: "Tape window %.0f × %.0f mm", w / 72 * 25.4 + 2 * border, h / 72 * 25.4 + 2 * border)
    }

    /// Tape window for one position when printing four up, as the picture sits on the sheet.
    func slotTapeText(_ i: Int) -> String? {
        guard inset > 0, let s = slots[i] else { return nil }
        let r = FourUp.fitted(s.thumbnail, in: FourUp.cell(i, gap: gapPoints), inset: inset)
        return tapeText(Double(r.width), Double(r.height))
    }

    /// Where the tape goes, drawn on the preview of a single negative.
    var tapeWindow: CGRect? {
        guard size != .fourUp, inset > 0, blocker == nil, let r = layout?.rect else { return nil }
        return r.insetBy(dx: CGFloat(-inset), dy: CGFloat(-inset))
    }

    func print(dryRun: Bool) {
        let four: [URL?] = self.size == .fourUp ? slots.map { $0?.url } : []
        let chosen = self.size == .fourUp ? four.compactMap { $0 }.first : url
        guard !busy, blocker == nil, let source = chosen, let lay = layout else { return }
        let title = four.isEmpty ? source.displayName : "Four up " + source.displayName
        let preferred = AppState.shared.queue
        let copies = self.copies
        let preset = self.preset
        let size = self.size
        let thumb = shownImage
        let usedBorder = self.size == .fileSize ? 0 : border
        let inset = usedBorder * 72 / 25.4
        let usedGap = tapeGap
        let gap = gapPoints
        let tape = sizeText
        let extra: [String: String] = [:]
        let slotTapes = (0..<4).compactMap { i in slotTapeText(i).map { "Position \(i + 1): \($0)" } }
        busy = true
        message = dryRun ? "Rendering PDF…" : "Preparing negative…"
        DispatchQueue.global(qos: .userInitiated).async {
            var text: String
            var sent: (queue: String, result: String)?
            do {
                let pdf: URL
                if four.isEmpty {
                    pdf = try PDFWriter.write(image: try FourUp.untouched(source), layout: lay, title: title)
                } else {
                    pdf = try FourUp.write(four, inset: inset, gap: gap, title: title)
                }
                if dryRun {
                    DispatchQueue.main.async { NSWorkspace.shared.open(pdf) }
                    text = "PDF opened in Preview. Nothing was sent to the printer."
                } else {
                    guard let queue = Spooler.resolveQueue(preferred) else {
                        throw PipelineError.failed("No PRO-1000 print queue found.")
                    }
                    switch Spooler.preflight(queue: queue) {
                    case .ok: break
                    case .offline(let msg): throw PipelineError.failed(msg)
                    case .queued: throw PipelineError.failed("A job is already in the print queue, so nothing was sent. Wait for it to finish, then press Print again.")
                    }
                    let result = try Spooler.lp(pdf: pdf, queue: queue, options: try NegativeDriver.options(),
                                                copies: copies, title: title)
                    sent = (queue, result)
                    text = "Sent. Load the film in the manual feed tray."
                    DispatchQueue.main.async { AppState.shared.logLine(result) }
                }
            } catch {
                text = error.localizedDescription
            }
            DispatchQueue.main.async {
                self.busy = false
                self.message = text
                if let s = sent {
                    PrintStats.shared.recordNegative(source: source, four: four, title: title,
                                                     layout: lay, preset: preset, size: size,
                                                     border: usedBorder, tapeGap: usedGap,
                                                     tape: four.isEmpty ? tape : slotTapes.joined(separator: "\n"),
                                                     extra: extra,
                                                     copies: copies, resultText: s.result, thumbnail: thumb)
                    PrintStats.shared.refreshAfterPrint(queue: s.queue)
                }
            }
        }
    }

    /// Reopens a negative from the history with the notes it was printed with.
    func restore(_ r: PrintRecord) {
        guard let folder = r.folder, let name = r.sourceName else { return }
        let d = r.settings ?? [:]
        let oldTest = d["negativeSize"] == "test45"      // the single 4 × 5 size, since removed
        let wantedSize: NegativeSize = oldTest ? .fourUp : (d["negativeSize"].flatMap { NegativeSize(rawValue: $0) } ?? .exact810)
        let oldLayout = oldTest || (wantedSize == .fourUp && d["fourUpLayout"] == nil)
        let base = URL(fileURLWithPath: folder)
        // Start empty, so nothing from the current job carries into the old one.
        url = nil
        preview = nil
        pixels = .zero
        problem = nil
        slots = [nil, nil, nil, nil]
        size = wantedSize
        if wantedSize != .fileSize { border = d["border"].flatMap { Double($0) } ?? 0 }
        if let g = d["tapeGap"].flatMap({ Double($0) }) { tapeGap = g }
        var missing = false
        if oldTest {
            // Never turn a small test into a full 8 × 10 by accident.
            setSlot(0, base.appendingPathComponent(name))
            if slots[0] == nil { missing = true }
        } else if wantedSize == .fourUp {
            for i in 0..<4 {
                guard let file = d["slot\(i + 1)"] else { continue }
                setSlot(i, base.appendingPathComponent(file))
                if slots[i] == nil { missing = true }
            }
        } else {
            loadSingle(base.appendingPathComponent(name))
        }
        copies = r.copies
        if let wanted = d["preset"], presets.contains(where: { $0.name == wanted }) { presetName = wanted }
        // Shown, not written over the preset, which may hold newer figures.
        var note = ""
        if missing { note += "WARNING: a saved file is missing, so check all positions. " }
        if d["negativeSize"] == "card" { note += "This was a Card, which has been removed from the app. It is now set to 8 × 10. " }
        if oldLayout { note += "This was printed with the earlier 4 × 5 layout. It will now print in the new 2 × 2 layout, at a different size. " }
        note += "From history: curve \(d["curve"] ?? "-"), exposure \(d["exposure"] ?? "-"), chemistry \(d["chemistry"] ?? "-"). \(d["notes"] ?? "")"
        message = note
    }
}

extension PrintStats {
    /// Saves a negative to the same history as positive prints.
    func recordNegative(source: URL, four: [URL?], title: String,
                        layout: LayoutResult, preset: NegativePreset, size: NegativeSize,
                        border: Double, tapeGap: Double, tape: String, extra: [String: String],
                        copies: Int, resultText: String, thumbnail: NSImage?) {
        var jobID = ""
        if let r = resultText.range(of: "request id is ") {
            jobID = String(resultText[r.upperBound...].prefix { !$0.isWhitespace })
        }
        var rec = PrintRecord(date: Date(), title: title,
                              paper: "Negative: \(preset.name) (DCFilm)", mediaCode: NegativeDriver.mediaCode,
                              sheetID: NegativeDriver.sheet.id, mode: "negative", copies: max(1, copies),
                              areaSqIn: four.isEmpty ? Double(layout.rect.width * layout.rect.height) / 5184.0
                                                 : Double(four.compactMap { $0 }.count) * 20,
                              coverage: Coverage.estimate(thumbnail), jobID: jobID, blackInk: "Photo Black")
        rec.settings = ["preset": preset.name, "negativeSize": size.rawValue, "curve": preset.curve,
                        "exposure": preset.exposure, "chemistry": preset.chemistry, "notes": preset.notes,
                        "border": String(border)]
        for (k, v) in extra { rec.settings?[k] = v }
        // Each different file is copied once; every position remembers which copy it used.
        var copiesToMake: [(URL, String)] = []
        var positions: [String] = []
        let places = ["top left", "top right", "bottom left", "bottom right"]
        for (i, u) in four.enumerated() {
            guard let u = u else { continue }
            let saved: String
            if let done = copiesToMake.first(where: { $0.0 == u }) {
                saved = done.1
            } else {
                saved = "slot\(i + 1)-\(u.lastPathComponent)"
                copiesToMake.append((u, saved))
            }
            rec.settings?["slot\(i + 1)"] = saved
            positions.append("Position \(i + 1), \(places[i]): \(u.lastPathComponent)")
        }
        if four.isEmpty {
            copiesToMake = [(source, source.lastPathComponent)]
        } else {
            rec.settings?["fourUpLayout"] = FourUp.layoutName
            rec.settings?["tapeGap"] = String(tapeGap)
        }
        if !positions.isEmpty { rec.settings?["positions"] = positions.joined(separator: "\n") }
        let toCopy = copiesToMake
        var layoutLines: [String] = []
        if !four.isEmpty {
            let gapText = String(format: "%.0f", tapeGap)
            layoutLines.append("Layout: 4-up, \(FourUp.layoutName), gap for tape \(gapText) mm")
            layoutLines.append(contentsOf: positions)
        }
        let layoutNotes: String = layoutLines.joined(separator: "\n")
        let notes = """
        Process: \(preset.name)
        Curve: \(preset.curve)
        Exposure: \(preset.exposure)
        Chemistry: \(preset.chemistry)
        Notes: \(preset.notes)
        Size: \(size.label)
        Black border: \(String(format: "%.1f", border)) mm
        \(tape.replacingOccurrences(of: "\n", with: ", "))
        Film: DCFilm, A4
        Printer: \(NegativeDriver.summary)

        \(layoutNotes)

        \(resultText)
        """
        let base = rec
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var finished = base
            let fm = FileManager.default
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HHmmss"
            let safe = base.title.replacingOccurrences(of: "/", with: "-")
            let folder = Self.historyRoot.appendingPathComponent("\(f.string(from: base.date)) \(safe) negative",
                                                                 isDirectory: true)
            if (try? fm.createDirectory(at: folder, withIntermediateDirectories: true)) != nil {
                finished.folder = folder.path
                for (original, saved) in toCopy {
                    if (try? fm.copyItem(at: original, to: folder.appendingPathComponent(saved))) != nil,
                       finished.sourceName == nil {
                        finished.sourceName = saved
                    }
                }
                try? notes.write(to: folder.appendingPathComponent("negative-notes.txt"), atomically: true, encoding: .utf8)
                if let t = thumbnail, let data = Self.jpeg(t, maxSide: 600) {
                    try? data.write(to: folder.appendingPathComponent("thumb.jpg"))
                }
            }
            DispatchQueue.main.async {
                self?.add(finished)
            }
        }
    }
}

struct NegativeView: View {
    @EnvironmentObject var s: AppState
    @ObservedObject private var n = NegativeState.shared
    @ViewState private var showLog = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 8) {
                GeometryReader { geo in
                    ZStack {
                        if let l = n.layout, let img = n.shownImage {
                            PagePreview(layout: l, image: img, size: geo.size, window: n.tapeWindow)
                        } else {
                            Text("Drop a negative here, or press ⌘O")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                Text(n.sizeText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 10)
            }
            .frame(minWidth: 440)
            .background(s.palette.pane)
            Divider()
            controls.frame(width: 380)
        }
    }

    private var controls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("DIGITAL NEGATIVE").font(.headline)
                Text("The file prints as it is: invert, flip and curve it in Photoshop first.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Open negative…") { n.openPanel() }
                    Button("Negative log…") { showLog = true }
                }

                Picker("", selection: $n.presetName) {
                    ForEach(n.presets) { p in Text(p.name).tag(p.name) }
                }
                .pickerStyle(.segmented).labelsHidden()
                field("Curve", \.curve)
                field("Exposure", \.exposure)
                field("Chemistry", \.chemistry)
                field("Notes", \.notes)

                Divider()
                Picker("", selection: $n.size) {
                    ForEach(NegativeSize.allCases) { x in Text(x.label).tag(x) }
                }
                .pickerStyle(.segmented).labelsHidden()
                if n.size != .fileSize {
                    HStack {
                        Text("Black border")
                        Slider(value: $n.border, in: 0...10, step: 0.5)
                        Text(n.border == 0 ? "off" : String(format: "%.1f mm", n.border))
                            .frame(width: 64, alignment: .trailing)
                    }
                    Text("The picture shrinks to leave clear film, which prints black where you've coated. Tape each window to the size shown.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if n.size == .fourUp {
                    HStack {
                        Text("Gap for tape")
                        Slider(value: $n.tapeGap, in: 6...25, step: 1)
                        Text(String(format: "%.0f mm", n.tapeGap))
                            .frame(width: 64, alignment: .trailing)
                    }
                    positionList
                }
                Text(NegativeDriver.summary)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Compare a step wedge with Professional Print & Layout before relying on this.")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)

                Stepper("Copies: \(n.copies)", value: $n.copies, in: 1...5)
                Button { n.print(dryRun: false) } label: {
                    Text(n.busy ? "Working…" : "Print negative")
                        .font(.title3.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .disabled(n.busy || n.blocker != nil)
                Button { n.print(dryRun: true) } label: {
                    Text("Preview PDF").frame(maxWidth: .infinity)
                }
                .disabled(n.busy || n.blocker != nil)

                if let b = n.blocker, n.url != nil || n.size == .fourUp {
                    Text(b).font(.callout).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !n.message.isEmpty {
                    Text(n.message).font(.caption).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
        }
        .background(s.palette.panel)
        .sheet(isPresented: $showLog) { NegativeLogView() }
    }

    private var positionList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(0..<4, id: \.self) { i in
                HStack {
                    Text("\(i + 1)").frame(width: 16)
                    Text(n.slots[i]?.url.lastPathComponent ?? "empty")
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(n.slots[i] == nil ? Color.secondary : Color.primary)
                    Spacer()
                    Button("Choose…") { n.chooseSlot(i) }
                    Button { n.slots[i] = nil } label: { Image(systemName: "xmark") }
                        .disabled(n.slots[i] == nil)
                }
                .controlSize(.small)
                if let tape = n.slotTapeText(i) {
                    Text(tape).font(.caption).foregroundStyle(.secondary).padding(.leading, 24)
                }
            }
            Button("Repeat first in all four") { n.repeatFirst() }
                .controlSize(.small)
                .disabled(n.slots.allSatisfy { $0 == nil })
            Text("1 and 2 are the top row, 3 and 4 the bottom. Coat one sheet and tape four windows on it, all within 8 × 10 in. Nothing to cut.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func field(_ title: String, _ key: WritableKeyPath<NegativePreset, String>) -> some View {
        HStack {
            Text(title).frame(width: 90, alignment: .leading)
            TextField("", text: Binding(get: { n.preset[keyPath: key] },
                                        set: { n.presets[n.presetIndex][keyPath: key] = $0 }))
                .textFieldStyle(.roundedBorder)
        }
    }
}
