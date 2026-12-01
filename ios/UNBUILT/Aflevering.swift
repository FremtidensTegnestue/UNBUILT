import SwiftUI
import UIKit

private struct ShareFile: Identifiable {
    let url: URL
    var id: URL { url }
}
private struct ActivitySheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct DeliveryView: View {
    let project: Project
    let roomID: UUID?
    var sharingChanged: (Bool) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var share: ShareFile?
    @State private var url: URL?
    @State private var preparing = false
    @State private var error: String?
    @State private var expanded: String?
    private var rooms: [Room] { project.rooms.filter { roomID == nil || $0.id == roomID } }
    private var count: Int { rooms.reduce(0) { $0 + $1.parts.count } }
    private var questions: [String] { rooms.flatMap(\.openQuestions) }
    var body: some View {
        Page { EmptyView() } content: {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                PageTitle(title: roomID == nil ? "Del projektoversigt" : "Del rumoversigt")
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.body).foregroundStyle(Palette.secondary)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("Luk").accessibilityIdentifier("close-delivery")
            }.padding(.top, 44)
            ForEach(rooms) { room in
                expansion(room.name, key: room.id.uuidString, details: room.countText, bold: true)
            }
            expansion(count == 1 ? "1 del" : "\(count) dele", key: "parts",
                      details: rooms.flatMap { $0.parts.map { $0.name + " · " + $0.id } }.joined(separator: "\n"))
            expansion(questions.count == 1 ? "1 åbent spørgsmål" : "\(questions.count) åbne spørgsmål",
                      key: "questions", details: questions.isEmpty ? "Ingen åbne spørgsmål" : questions.joined(separator: "\n"))
            expansion("Oversigt, CSV, JSON og originalfotos", key: "files",
                      details: "Åbn oversigt.html for at se rum, del-ID’er, fotos og registrantens rettelser.")
            if let error { Text(error).font(.subheadline).padding(.top, 14).accessibilityLabel("Fejl: " + error) }
        } footer: {
            if let url { ActionButton("Del fil") {
                sharingChanged(true)
                share = ShareFile(url: url)
            } }
            else {
                ActionButton(preparing ? "Samler rumoversigt …" : (error == nil ? "Klargør ZIP" : "Prøv igen")) {
                    preparing = true
                }.disabled(preparing)
            }
        }
        .presentationDetents([.fraction(0.96), .large]).presentationDragIndicator(.visible)
        .presentationBackground(Palette.paper).presentationCornerRadius(16)
        .task(id: preparing) {
            guard preparing else { return }
            do {
                let snapshot = rooms
                let name = roomID == nil ? project.name : (snapshot.first?.name ?? project.name)
                let projectName = project.name
                url = try await Task.detached(priority: .userInitiated) {
                    try ExportPackage.create(name: name, project: projectName, rooms: snapshot)
                }.value
                error = nil
            } catch { self.error = "Oversigten kunne ikke samles. " + error.localizedDescription }
            preparing = false
        }
        .sheet(item: $share, onDismiss: { dismiss() }) { file in
            ActivitySheet(url: file.url).presentationDetents([.medium, .large])
        }
    }

    private func expansion(_ title: String, key: String, details: String, bold: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            LineRow(title: title, bold: bold, height: 57) { expanded = expanded == key ? nil : key }
            if expanded == key {
                Text(details.isEmpty ? "Ingen dele registreret" : details)
                    .font(.subheadline).foregroundStyle(Palette.secondary).padding(.vertical, 10)
            }
        }
    }
}

enum ExportPackage {
    struct Photo: Codable {
        let observationID: String
        let path: String
        let caption: String
    }
    struct Record: Codable {
        let part: Part
        let mergedObservation: Part?
        let photos: [Photo]
    }
    struct ExportRoom: Codable {
        let name: String
        let id: UUID
        let parts: [Record]
        let openQuestions: [String]
        let duplicateAnswer: DuplicateAnswer?
        let duplicateIDs: [String]
        var duplicateSummary: String {
            guard let duplicateAnswer else { return "" }
            let answer: String = switch duplicateAnswer {
            case .same: "Samme del"
            case .different: "To forskellige dele"
            case .unknown: "Ved ikke"
            }
            return duplicateIDs.joined(separator: " / ") + " · " + answer
        }
    }
    struct Manifest: Codable {
        let title: String
        let project: String
        let registeredBy: String
        let rooms: [ExportRoom]
    }

    static func create(name: String, project: String, rooms: [Room]) throws -> URL {
        var entries: [(String, Data)] = []
        let exportedRooms = try rooms.map { room in
            let records = try room.parts.map { part in
                let merged = room.pair.first == part.id ? room.mergedPart : nil
                let observations = [part, merged].compactMap { $0 }
                var photos: [Photo] = []
                for observation in observations {
                    let sources = [(observation.photo, "vaeg", observation.shortLocation),
                                   (observation.platePhoto ? "plate" : nil, "maerkeplade", "Mærkeplade · " + observation.id)]
                    for (asset, suffix, caption) in sources {
                        guard let asset else { continue }
                        guard let url = Bundle.main.url(forResource: asset, withExtension: "jpg") else {
                            throw CocoaError(.fileNoSuchFile)
                        }
                        let path = "fotos/" + observation.id + "-" + suffix + ".jpg"
                        entries.append((path, try Data(contentsOf: url)))
                        photos.append(Photo(observationID: observation.id, path: path, caption: caption))
                    }
                }
                return Record(part: part, mergedObservation: merged, photos: photos)
            }
            return ExportRoom(name: room.name, id: room.id, parts: records,
                              openQuestions: room.openQuestions, duplicateAnswer: room.duplicateAnswer, duplicateIDs: room.pair)
        }
        let manifest = Manifest(title: "UNBUILT by Fremtidens Tegnestue", project: project,
                                registeredBy: "Eksempelregistrant", rooms: exportedRooms)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        entries.append(("dele.json", try encoder.encode(manifest)))
        entries.append(("dele.csv", Data(csv(manifest).utf8)))
        entries.append(("oversigt.html", Data(html(manifest).utf8)))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stem = String(name.components(separatedBy: CharacterSet.alphanumerics.union(.init(charactersIn: "-_ ")).inverted)
            .joined(separator: "-").prefix(80)).trimmingCharacters(in: .whitespaces)
        let url = folder.appendingPathComponent(stem.isEmpty ? "Oversigt" : stem).appendingPathExtension("zip")
        try StoredZip.pack(entries).write(to: url, options: .atomic)
        return url
    }

    private static func csv(_ manifest: Manifest) -> String {
        var rows = [["Projekt", "Rum", "Del-ID", "Navn", "Væg", "Placering", "Type", "Typekilde", "Bredde (cm)",
                     "Målemetode", "Tilstand", "Note", "Mærkeplade", "Originalfotos", "Samlet med", "Dubletvurdering", "Åbne spørgsmål"]]
        for room in manifest.rooms {
            for record in room.parts {
                let p = record.part
                rows.append([manifest.project, room.name, p.id, p.name, p.wall, p.position, p.kind, p.typeSource,
                             p.width.map { String($0) } ?? "", p.width == nil ? "" : p.widthSource,
                             p.condition, p.note, p.plateAnswer ?? "", record.photos.map(\.path).joined(separator: " | "),
                             record.mergedObservation?.id ?? "", room.duplicateIDs.contains(p.id) ? room.duplicateSummary : "",
                             room.openQuestions.filter { $0.contains(p.id) }.joined(separator: " | ")])
            }
        }
        return "\u{feff}" + rows.map { row in row.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ",") }
            .joined(separator: "\r\n")
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    private static func html(_ manifest: Manifest) -> String {
        var document = """
        <!doctype html><html lang="da"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(manifest.project)) · UNBUILT</title>
        <style>body{font:17px/1.5 system-ui;color:#20211e;background:#fafbf9;max-width:52rem;margin:auto;padding:2rem 1rem}
        article{border-top:1px solid #ccc;padding:1rem 0}figure{display:inline-block;margin:.5rem}img{max-width:100%;height:13rem;object-fit:contain}
        figcaption,small{color:#555950}a{color:#806747}dd{margin:0 0 .4rem}dt{font-weight:bold}</style>
        <h1>\(escape(manifest.project))</h1><p>UNBUILT by Fremtidens Tegnestue<br>Registreret af: \(escape(manifest.registeredBy))</p>
        """
        for room in manifest.rooms {
            document += "<h2>\(escape(room.name))</h2><p>\(room.parts.count) \(room.parts.count == 1 ? "del" : "dele")</p>"
            if !room.duplicateSummary.isEmpty {
                document += "<p>Dubletvurdering: " + escape(room.duplicateSummary) + "</p>"
            }
            if !room.openQuestions.isEmpty {
                document += "<h3>Åbne spørgsmål</h3><ul>" + room.openQuestions.map { "<li>\(escape($0))</li>" }.joined() + "</ul>"
            }
            for record in room.parts {
                let p = record.part
                document += "<article><h3>\(escape(p.name))</h3><p>\(escape(p.shortLocation))</p><dl>"
                let fields = [("Placering", p.position), ("Type", p.kind + " · " + p.typeSource),
                              ("Bredde", p.widthText + (p.width == nil ? "" : " · " + p.widthSource)),
                              ("Tilstand", p.condition), ("Note", p.note), ("Mærkeplade", p.plateAnswer ?? ""),
                              ("Samlet med", record.mergedObservation?.id ?? "")]
                for (title, value) in fields where !value.isEmpty {
                    document += "<dt>\(title)</dt><dd>\(escape(value))</dd>"
                }
                document += "</dl>"
                for photo in record.photos {
                    document += "<figure><a href=\"\(photo.path)\"><img src=\"\(photo.path)\" alt=\"\(escape(photo.caption))\"></a><figcaption>\(escape(photo.caption))</figcaption></figure>"
                }
                document += "</article>"
            }
        }
        return document + "</html>"
    }
}

// The demo writes a standard ZIP with stored entries. JPEG files are already compressed.
private enum StoredZip {
    private static let table: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 0 ? 0 : 0xEDB88320) }
        return crc
    }
    static func pack(_ files: [(String, Data)]) -> Data {
        var archive = Data()
        var directory = Data()
        for (name, data) in files {
            let filename = Data(name.utf8)
            let size = UInt32(data.count)
            let offset = UInt32(archive.count)
            let crc = ~data.reduce(UInt32.max) { (value, byte) in table[Int((value ^ UInt32(byte)) & 255)] ^ (value >> 8) }
            var fields = Data()
            fields.u16(20)      // Version needed
            fields.u16(0x0800)  // UTF-8 filenames
            fields.u16(0)       // Stored, no compression
            fields.u16(0)
            fields.u16(0x21)    // DOS date, 1980-01-01
            fields.u32(crc)
            fields.u32(size)
            fields.u32(size)
            fields.u16(UInt16(filename.count))
            fields.u16(0)
            archive.u32(0x04034b50)
            archive.append(fields)
            archive.append(filename)
            archive.append(data)
            directory.u32(0x02014b50)
            directory.u16(20)
            directory.append(fields)
            directory.u16(0)
            directory.u16(0)
            directory.u16(0)
            directory.u32(0)
            directory.u32(offset)
            directory.append(filename)
        }
        let start = UInt32(archive.count)
        archive.append(directory)
        archive.u32(0x06054b50)
        archive.u16(0)
        archive.u16(0)
        archive.u16(UInt16(files.count))
        archive.u16(UInt16(files.count))
        archive.u32(UInt32(directory.count))
        archive.u32(start)
        archive.u16(0)
        return archive
    }
}
private extension Data {
    mutating func u16(_ value: UInt16) { append(UInt8(truncatingIfNeeded: value)); append(UInt8(value >> 8)) }
    mutating func u32(_ value: UInt32) { u16(UInt16(truncatingIfNeeded: value)); u16(UInt16(value >> 16)) }
}
