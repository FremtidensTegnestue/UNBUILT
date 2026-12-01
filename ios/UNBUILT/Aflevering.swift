import SwiftUI
import UIKit

private final class ShareFile: Identifiable {
    let url: URL
    init(_ url: URL) { self.url = url }
    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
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
    @Environment(FieldBook.self) private var book
    @State private var registrant = ""
    @State private var share: ShareFile?
    @State private var prepared: ShareFile?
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
            TextField("Registreret af (valgfrit)", text: $registrant)
                .textContentType(.name).submitLabel(.done).padding(.vertical, 12)
                .disabled(preparing || prepared != nil)
            if let error { Text(error).font(.subheadline).padding(.top, 14).accessibilityLabel("Fejl: " + error) }
        } footer: {
            if let prepared { ActionButton("Del fil") {
                sharingChanged(true)
                share = prepared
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
                guard let motor = book.motor else { throw MotorError("Feltbogen kunne ikke åbnes.") }
                let projectID = project.id, selectedRoom = roomID, author = registrant
                let url = try await Task.detached(priority: .userInitiated) {
                    try ExportPackage.create(motor: motor, projectID: projectID, roomID: selectedRoom, registeredBy: author)
                }.value
                prepared = ShareFile(url)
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
