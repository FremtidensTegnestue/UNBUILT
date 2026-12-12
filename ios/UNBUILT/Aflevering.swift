import SwiftUI
import UIKit

extension DeliveryVersion {
    init(book: FieldBook, projectID: UUID, roomID: UUID?) {
        let ids = (book.project(projectID)?.rooms ?? []).map(\.id).filter { roomID == nil || $0 == roomID }
        let jobs = ids.flatMap { book.photoJobs[$0] ?? [] }
        self.init(revision: book.revision, jobs: jobs, unreadableResults: book.unreadableResults(in: jobs),
                  hasPendingCaptures: book.pendingCaptures.contains { ids.contains($0.roomID) })
    }
}

final class ShareFile: Identifiable, Sendable {
    let url: URL
    let version: DeliveryVersion
    init(_ url: URL, version: DeliveryVersion) {
        self.url = url
        self.version = version
    }
    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}

struct DeliveryDraft {
    var registrant = ""
    var error: String?
    private(set) var prepared: ShareFile?

    mutating func receive(_ file: ShareFile, current: DeliveryVersion) {
        prepared = file
        error = nil
        validate(current)
    }

    @discardableResult
    mutating func validate(_ current: DeliveryVersion) -> ShareFile? {
        if let file = prepared, file.version != current || current.hasPendingCaptures {
            prepared = nil
            error = DeliveryVersion.changed
        }
        return prepared
    }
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
    @Environment(\.dismiss) private var dismiss
    @Environment(FieldBook.self) private var book
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var height
    @State private var draft = DeliveryDraft()
    @State private var share: ShareFile?
    @State private var preparing: DeliveryVersion?
    @State private var expanded: String?
    private var rooms: [Room] { book.project(project.id)?.rooms.filter { roomID == nil || $0.id == roomID } ?? [] }
    private var version: DeliveryVersion { DeliveryVersion(book: book, projectID: project.id, roomID: roomID) }
    var body: some View {
        let current = version
        let count = rooms.reduce(0) { $0 + $1.parts.count }
        let questions = rooms.flatMap(\.openQuestions)
        let scrollNotices = typeSize.isAccessibilitySize || height == .compact
        Page { EmptyView() } content: {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                ReviewHeading(title: roomID == nil ? "Del projektoversigt" : "Del rumoversigt")
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.body).foregroundStyle(Palette.secondary)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("Luk").accessibilityIdentifier("close-delivery")
            }.padding(.top, 24).padding(.bottom, 10)
            Text("Alle originalfotos og metadata følger med, også ved afviste forslag og fotos uden fund.")
                .font(.subheadline).foregroundStyle(Palette.secondary).padding(.bottom, 8)
                .accessibilityIdentifier("delivery-scope")
            if scrollNotices { notices(current).padding(.vertical, 6) }
            ForEach(rooms) { room in
                expansion(room.name, key: room.id.uuidString, details: room.countText, bold: true)
                ForEach(current.analysis.unreadableResults?.filter { $0.roomID == room.id } ?? []) { issue in
                    Label(issue.message, systemImage: "exclamationmark.triangle")
                        .font(.subheadline).foregroundStyle(Palette.brown).padding(.vertical, 4)
                }
            }
            expansion(count == 1 ? "1 del" : "\(count) dele", key: "parts",
                      details: rooms.flatMap { room in
                          let index = RoomSourceIndex(room)
                          return room.parts.map { index.title(for: $0.id) }
                      }.joined(separator: "\n"))
            expansion(questions.count == 1 ? "1 åbent spørgsmål" : "\(questions.count) åbne spørgsmål",
                      key: "questions", details: questions.isEmpty ? "Ingen åbne spørgsmål" : questions.joined(separator: "\n"))
            expansion("Oversigt, CSV, JSON og originalfotos", key: "files",
                      details: "Åbn oversigt.html for at se rum, del-ID’er, fotos og registrantens rettelser.")
            Text("Registreret af (valgfrit)").font(.subheadline.weight(.semibold))
                .padding(.top, 20).padding(.bottom, 8)
            TextField("Navn", text: $draft.registrant)
                .accessibilityLabel("Registreret af (valgfrit)")
                .textContentType(.name).submitLabel(.done).padding(12)
                .background(Palette.search, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.secondary, lineWidth: 0.8) }
                .disabled(preparing != nil || draft.prepared != nil)
        } footer: {
            if !scrollNotices { notices(current) }
            if draft.prepared != nil && !current.hasPendingCaptures {
                ActionButton(current.analysis.warning == nil ? "Del fil" : "Del fil med forbehold") {
                    guard let file = draft.validate(version) else { return }
                    share = file
                }
            } else {
                ActionButton(preparing != nil ? "Samler oversigt …" : (draft.error == nil ? "Klargør ZIP" : "Klargør ZIP igen")) {
                    draft.error = nil
                    preparing = version
                }.disabled(preparing != nil || current.hasPendingCaptures)
            }
        }
        .presentationDetents([.fraction(0.96), .large]).presentationDragIndicator(.visible)
        .presentationBackground(Palette.paper).presentationCornerRadius(16)
        .onChange(of: current) { _, latest in
            if share == nil { draft.validate(latest) }
        }
        .task(id: preparing) {
            guard let requested = preparing else { return }
            do {
                guard let motor = book.motor else { throw MotorError("Feltbogen kunne ikke åbnes.") }
                let projectID = project.id, selectedRoom = roomID, author = draft.registrant
                let file = try await Task.detached(priority: .userInitiated) {
                    let url = try ExportPackage.create(motor: motor, projectID: projectID, roomID: selectedRoom,
                                                       registeredBy: author, matching: requested)
                    return ShareFile(url, version: requested)
                }.value
                guard !Task.isCancelled else { return }
                draft.receive(file, current: version)
            } catch { draft.error = "Oversigten kunne ikke samles. " + error.localizedDescription }
            preparing = nil
        }
        .sheet(item: $share, onDismiss: { dismiss() }) { file in
            ActivitySheet(url: file.url).presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder private func notices(_ current: DeliveryVersion) -> some View {
        if current.hasPendingCaptures {
            Text("Et foto mangler at blive gemt. Prøv at gemme det igen i rummet før aflevering.")
                .font(.subheadline)
        } else {
            if let error = draft.error { Text(error).font(.subheadline).accessibilityLabel("Fejl: " + error) }
            if let warning = current.analysis.warning {
                let waiting = current.analysis.pending + current.analysis.running > 0
                Text(warning + (waiting ? " Vent, eller del med forbehold." : ""))
                    .font(.subheadline).foregroundStyle(Palette.secondary)
            }
        }
    }

    private func expansion(_ title: String, key: String, details: @autoclosure () -> String, bold: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            LineRow(title: title, bold: bold, height: 57) { expanded = expanded == key ? nil : key }
            if expanded == key {
                let text = details()
                Text(text.isEmpty ? "Ingen dele registreret" : text)
                    .font(.subheadline).foregroundStyle(Palette.secondary).padding(.vertical, 10)
            }
        }
    }
}
