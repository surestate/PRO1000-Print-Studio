import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

// What happened when a negative was contact printed. One negative can have several results.
// They are kept in that negative's history folder, so they travel with the file.

struct NegativeResult: Codable, Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    var exposure = ""
    var chemistry = ""
    var comments = ""
    var photo: String?       // file name inside the history folder
}

enum NegativeResults {
    private static func file(_ folder: String) -> URL {
        URL(fileURLWithPath: folder).appendingPathComponent("results.json")
    }

    /// Nil means a results file exists but cannot be read, so it must not be overwritten.
    static func load(_ folder: String) -> [NegativeResult]? {
        let url = file(folder)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([NegativeResult].self, from: data)
    }

    static func save(_ results: [NegativeResult], to folder: String) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        try enc.encode(results).write(to: file(folder), options: .atomic)
        // A plain copy for reading in Finder.
        let f = DateFormatter()
        f.dateStyle = .medium
        let text = results.map {
            "\(f.string(from: $0.date))\nExposure: \($0.exposure)\nChemistry: \($0.chemistry)\nResult: \($0.comments)\nPhoto: \($0.photo ?? "-")\n"
        }.joined(separator: "\n")
        try text.write(to: URL(fileURLWithPath: folder).appendingPathComponent("results.txt"),
                       atomically: true, encoding: .utf8)
    }

    static func thumbnail(_ url: URL) -> NSImage? {
        let opts: [String: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways as String: true,
            kCGImageSourceCreateThumbnailWithTransform as String: true,
            kCGImageSourceThumbnailMaxPixelSize as String: 300,
        ]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: .zero)
    }
}

struct NegativeLogView: View {
    @ObservedObject private var stats = PrintStats.shared
    @Environment(\.dismiss) private var dismiss

    private var negatives: [PrintRecord] {
        stats.records.filter { $0.mode == "negative" && $0.folder != nil }
            .sorted { $0.date > $1.date }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("NEGATIVE LOG").font(.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
            Divider()
            if negatives.isEmpty {
                Text("Negatives appear here once you have printed one.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(negatives) { r in
                            NegativeLogRow(record: r, close: { dismiss() })
                            Divider()
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(width: 720, height: 640)
    }
}

struct NegativeLogRow: View {
    let record: PrintRecord
    let close: () -> Void

    @ViewState private var results: [NegativeResult] = []
    @ViewState private var loaded = false
    @ViewState private var error = ""
    @ViewState private var removing: UUID?

    private var folder: URL { URL(fileURLWithPath: record.folder ?? "") }

    private var heading: String {
        let when = record.date.formatted(date: .abbreviated, time: .shortened)
        let preset: String = record.settings?["preset"] ?? ""
        let raw: String = record.settings?["negativeSize"] ?? ""
        var size: String = NegativeSize(rawValue: raw)?.label ?? ""
        if raw == "test45" { size = "4 × 5 (earlier layout)" }
        if raw == "card" { size = "Card (removed)" }
        if raw == "fourUp" { size = "4-up, " + (record.settings?["fourUpLayout"] ?? "earlier 4 × 5 layout") }
        return "\(when) · \(preset) · \(size)"
    }

    private var planned: String {
        let d = record.settings ?? [:]
        let parts = [("Curve", "curve"), ("Exposure", "exposure"), ("Chemistry", "chemistry"), ("Notes", "notes")]
            .compactMap { pair -> String? in
                guard let v = d[pair.1], !v.isEmpty else { return nil }
                return "\(pair.0): \(v)"
            }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                picture(folder.appendingPathComponent("thumb.jpg"))
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.title).font(.headline)
                    Text(heading)
                        .font(.caption).foregroundStyle(.secondary)
                    if let positions = record.settings?["positions"] {
                        Text(positions)
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !planned.isEmpty {
                        Text("Planned. \(planned)")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Button("Add result") { add() }.disabled(!loaded)
                        Button("Print this negative again") {
                            NegativeState.shared.restore(record)
                            close()
                        }
                        Button("Show folder") { NSWorkspace.shared.open(folder) }
                    }
                    .controlSize(.small)
                    if !error.isEmpty {
                        Text(error).font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            ForEach($results) { $x in
                HStack(alignment: .top, spacing: 12) {
                    if let name = x.photo {
                        picture(folder.appendingPathComponent(name))
                            .onTapGesture { NSWorkspace.shared.open(folder.appendingPathComponent(name)) }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(x.date.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption).foregroundStyle(.secondary)
                        field("Exposure", $x.exposure)
                        field("Chemistry", $x.chemistry)
                        field("Result", $x.comments)
                        HStack {
                            Button(x.photo == nil ? "Add photo or scan…" : "Change photo…") { choosePhoto(x.id) }
                            Button("Remove", role: .destructive) { removing = x.id }
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.leading, 24)
            }
        }
        .onAppear {
            if let r = NegativeResults.load(folder.path) {
                results = r
                loaded = true
            } else {
                error = "results.json in this folder cannot be read, so it has been left alone."
            }
        }
        .onChange(of: results) { new in
            guard loaded else { return }
            do { try NegativeResults.save(new, to: folder.path) }
            catch { self.error = "Not saved: \(error.localizedDescription)" }
        }
        .confirmationDialog("Remove this result?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) {
                results.removeAll { $0.id == removing }
                removing = nil
            }
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        HStack(alignment: .top) {
            Text(title).font(.caption).frame(width: 80, alignment: .leading)
            TextField("", text: text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
        }
    }

    @ViewBuilder
    private func picture(_ url: URL) -> some View {
        if let img = NegativeResults.thumbnail(url) {
            Image(nsImage: img).resizable().scaledToFit().frame(width: 90, height: 90)
        } else {
            Color.gray.opacity(0.2).frame(width: 90, height: 90)
        }
    }

    /// Starts from what was planned, ready to be corrected to what was really done.
    private func add() {
        let d = record.settings ?? [:]
        var x = NegativeResult()
        x.exposure = results.last?.exposure ?? d["exposure"] ?? ""
        x.chemistry = results.last?.chemistry ?? d["chemistry"] ?? ""
        results.append(x)
    }

    private func choosePhoto(_ id: UUID) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.allowsMultipleSelection = false
        guard p.runModal() == .OK, let source = p.url,
              let i = results.firstIndex(where: { $0.id == id }) else { return }
        // A new name each time, so an earlier photo is never overwritten.
        let name = "result-\(UUID().uuidString.prefix(8)).\(source.pathExtension)"
        do {
            try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))
            results[i].photo = name
        } catch {
            self.error = "Could not copy the photo: \(error.localizedDescription)"
        }
    }
}
