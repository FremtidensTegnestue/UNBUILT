import SwiftUI

struct PhotoPartReviewSheet: View {
    let target: PhotoReviewTarget
    @Environment(FieldBook.self) private var book
    @State private var working = true
    @State private var error: String?
    @State private var confirmed: String?
    @State private var attempt = 0
    @State private var manual = false

    var body: some View {
        let photo = book.original(for: target)
        let room = book.room(target.projectID, target.roomID)
        Page {
            SheetHeading(title: "Find flere dele")
        } content: {
            if let photo, let room {
                DocPhoto(name: photo.assetPath).scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 220).accessibilityLabel("Originalt rumfoto")
                VStack(alignment: .leading, spacing: 12) {
                    if working {
                        ProgressView("Gennemgår foto på denne iPhone …")
                    } else if let error {
                        Text(error)
                        if LocalPhotoPartModel().unavailableReason == nil {
                            Button("Prøv igen") { attempt += 1 }
                        }
                    } else if let pending = room.remainingPhotoSuggestions(for: photo) {
                        if let confirmed { Text(confirmed).font(.subheadline) }
                        if pending.isEmpty {
                            Text("Ingen flere forslag til dette foto.")
                        } else {
                            Text("Billedforslag fra Apple Intelligence").font(.headline)
                            if book.waitingForDetections(on: target) {
                                Text("Du kan bekræfte forslag, når fotoets første billedanalyse er færdig.")
                                    .font(.subheadline)
                            }
                            ForEach(pending, id: \.name) { item in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(item.name).font(.headline)
                                        Text(item.location).foregroundStyle(Palette.secondary)
                                    }
                                    Spacer()
                                    Button("Bekræft") { accept(item) }
                                        .frame(minHeight: 44).accessibilityLabel("Bekræft " + item.name)
                                        .disabled(book.waitingForDetections(on: target))
                                }
                                Divider()
                            }
                        }
                    }
                }.padding(.vertical, 16)
            } else {
                Text("Originalfotoet findes ikke længere.")
            }
        } footer: {
            if photo != nil {
                ActionButton("Tilføj del manuelt", .outline) { manual = true }
            }
        }
        .task(id: attempt) {
            working = true
            error = nil
            defer { working = false }
            do { try await book.reviewPhoto(target) }
            catch is CancellationError { }
            catch let reason as MotorError { self.error = reason.localizedDescription }
            catch { self.error = "Apple Intelligence kunne ikke gennemgå dette foto." }
        }
        .sheet(isPresented: $manual) {
            if let room { ManualPartSheet(pid: target.projectID, room: room, original: target) }
        }
    }

    private func accept(_ item: PhotoPartSuggestion) {
        do {
            let id = try book.confirmPhotoSuggestion(item, for: target)
            confirmed = item.name + " er registreret som " + id + "."
        } catch { self.error = error.localizedDescription }
    }
}
