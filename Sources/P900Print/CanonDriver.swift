import Foundation
import CoreGraphics

/// Canon PRO-1000 settings, read from the PPD of the installed Canon IJ driver.
/// Option names and margin handling follow Print Lab by Yannick Pulver (MIT, see LICENSE-PrintLab.txt).
enum Canon {
    /// The first print queue that uses Canon's IJ driver, preferring one named like a PRO-1000.
    static func findQueue(preferred: String = "") -> String? {
        let dir = "/etc/cups/ppd"
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        let queues = files.filter { $0.hasSuffix(".ppd") }.map { String($0.dropLast(4)) }.filter { name in
            guard let text = try? String(contentsOfFile: "\(dir)/\(name).ppd", encoding: .utf8) else { return false }
            return text.contains("*OpenUI *CNIJMediaType")
        }.sorted()
        if queues.contains(preferred) { return preferred }
        return queues.first { $0.lowercased().filter { $0.isLetter || $0.isNumber }.contains("pro1000") }
    }

    static let ppd: PPDFile? = {
        guard let q = findQueue() else { return nil }
        return try? PPDFile(contentsOf: URL(fileURLWithPath: "/etc/cups/ppd/\(q).ppd"))
    }()

    static var mediaTypes: [MediaType] {
        (ppd?.option("CNIJMediaType")?.choices ?? []).map { MediaType(code: $0.key, name: $0.label) }
    }

    static func mediaName(_ code: String) -> String {
        mediaTypes.first { $0.code == code }?.name ?? "Media \(code)"
    }

    static func isFineArt(_ code: String) -> Bool {
        let n = mediaName(code).lowercased()
        return n.contains("fine art") || n.contains("canvas") || n.contains("washi")
    }

    static func mediaCode(named fragment: String) -> String? {
        let want = normalized(fragment)
        return mediaTypes.first { normalized($0.name) == want }?.code
            ?? mediaTypes.first { normalized($0.name).contains(want) }?.code
    }

    static func normalized(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// The driver's page entry for a sheet: matched by dimensions, then by borderless / fine art margin variant.
    static func page(for sheet: SheetSize, mediaCode: String, bleed: Bool) -> PPDFile.PageSize? {
        let same = (ppd?.pageSizes ?? []).filter {
            abs(Double($0.size.width) - sheet.paperW) < 2 && abs(Double($0.size.height) - sheet.paperH) < 2
        }
        func isBorderless(_ p: PPDFile.PageSize) -> Bool { p.name.hasSuffix(".FullBleed") }
        func isArt(_ p: PPDFile.PageSize) -> Bool { p.name.contains("ArtPaper25") || p.name.contains("MARGIN_25") }
        if bleed { return same.first(where: isBorderless) }
        if isFineArt(mediaCode), let art = same.first(where: isArt) { return art }
        return same.first { !isBorderless($0) && !isArt($0) }
    }

    /// Largest unprintable edge of that page, in points, so a centred print is safe on all four sides.
    static func margin(for sheet: SheetSize, mediaCode: String) -> Double {
        guard let p = page(for: sheet, mediaCode: mediaCode, bleed: false) else {
            return isFineArt(mediaCode) ? 99 : 14.2      // 35 mm or 5 mm until the driver can be read
        }
        let a = p.imageableArea
        return Double(max(a.minX, a.minY, p.size.width - a.maxX, p.size.height - a.maxY))
    }

    /// CUPS options for one job. Driver colour correction is off: the app converts colours itself.
    static func options(sheet: SheetSize, bleed: Bool, mediaCode: String,
                        quality: PrintQuality) throws -> [(String, String)] {
        guard let ppd = ppd else { throw PipelineError.failed("Could not read the Canon driver. Is the PRO-1000 added with Canon's IJ driver?") }
        guard let page = page(for: sheet, mediaCode: mediaCode, bleed: bleed) else {
            throw PipelineError.failed("The driver has no \(bleed ? "borderless " : "")\(sheet.label) page.")
        }
        var o: [String: String] = [
            "PageSize": page.name,
            "CNIJMediaType": mediaCode,
            "CNIJIntent2": "1001",          // No Color Correction
            "ColorModel": "RGB16",
            "print-scaling": "none",
        ]
        // These are the driver's own names for CNIJPrintQuality.
        let wanted = quality == .max ? ["super fine", "fine"] : ["fine", "normal(fine)"]
        let choices = ppd.option("CNIJPrintQuality")?.choices ?? []
        for word in wanted {
            if let c = choices.first(where: { c in
                c.label.lowercased() == word && ppd.conflicts(in: ["CNIJMediaType": mediaCode, "CNIJPrintQuality": c.key]).isEmpty
            }) {
                o["CNIJPrintQuality"] = c.key
                if let s = ppd.option("CNIJPQualitySlider")?.choices.first(where: { $0.label == c.label }) {
                    o["CNIJPQualitySlider"] = s.key
                }
                break
            }
        }
        if o["CNIJPrintQuality"] == nil {
            throw PipelineError.failed("Could not set the print quality in this driver. Nothing was sent.")
        }
        if let name = ppd.option("CNIJMediaType")?.label(for: mediaCode),
           let path = ppd.iccProfiles.first(where: { normalized($0.key).contains(normalized(name)) })?.key,
           let id = ppd.option("CNIJProfileID")?.choices.first(where: { $0.label == path })?.key {
            o["CNIJProfileID"] = id
        }
        if ppd.option("CNIJPrintMode2")?.label(for: "5") != nil { o["CNIJPrintMode2"] = "5" }
        // These media can only be fed from the manual feed tray at the back.
        let media = normalized(mediaName(mediaCode))
        if isFineArt(mediaCode) || ["heavyweightphoto", "baryta", "premiummatte"].contains(where: { media.contains($0) }) {
            guard let manual = ppd.option("CNIJMediaSupply")?.choices.first(where: { $0.label.lowercased().contains("manual") }) else {
                throw PipelineError.failed("This paper needs the manual feed tray, but the driver lists no such source. Nothing was sent.")
            }
            o["CNIJMediaSupply"] = manual.key
        }
        let broken = ppd.conflicts(in: o)
        if !broken.isEmpty {
            throw PipelineError.failed("The driver does not allow this combination: " +
                broken.map { "\($0.key1) \($0.choice1 ?? "") with \($0.key2) \($0.choice2 ?? "")" }.joined(separator: "; "))
        }
        return o.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
}
