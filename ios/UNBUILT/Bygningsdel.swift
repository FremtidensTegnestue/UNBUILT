import SwiftUI
import UIKit

private struct PhotoSelection: Identifiable {
    let name: String
    let caption: String
    var id: String { name }
}

struct PartView: View {
    let pid: UUID
    let room: Room
    let part: Part
    @Environment(FieldBook.self) private var book
    @Environment(Navigation.self) private var navigation
    @State private var edit = false
    @State private var photo: PhotoSelection?
    var body: some View {
        Page {
            BackBar {
                MoreMenu {
                    Button("Tag nærfoto") { navigation.push(.closeup(pid, room.id, part.id)) }
                    if let image = part.photo {
                        Button("Vis vægfoto") { photo = PhotoSelection(name: image, caption: part.shortLocation) }
                    }
                    Button("Ret note") { edit = true }
                }
            }
        } content: {
            PageTitle(title: part.name, subtitle: room.name + " · " + part.shortLocation)
            Button {
                if let image = part.photo { photo = PhotoSelection(name: image, caption: part.shortLocation) }
            } label: {
                Color.clear.aspectRatio(1.25, contentMode: .fit)
                    .overlay { DocPhoto(name: part.detailPhoto).aspectRatio(contentMode: .fill) }
                    .clipShape(RoundedRectangle(cornerRadius: 9))
            }.disabled(part.photo == nil).accessibilityLabel("Åbn vægfoto")
                .padding(.top, 12).padding(.bottom, 16)
            VStack(spacing: 0) {
                LineRow(title: "Bredde", value: part.widthText, bold: true,
                        source: part.width == nil ? "Ikke målt" : part.widthSource, height: 71) { edit = true }
                LineRow(title: "Type", value: part.kind, bold: true, source: part.typeSource, height: 71) { edit = true }
                LineRow(title: "Tilstand", value: part.condition, bold: true, height: 50) { edit = true }
                if !part.note.isEmpty { LineRow(title: "Note", value: part.note, bold: true) { edit = true } }
                if part.platePhoto {
                    LineRow(title: "Nærfoto", value: "Mærkeplade", bold: true) {
                        photo = PhotoSelection(name: "plate", caption: "Mærkeplade · " + part.id)
                    }
                }
                if let answer = part.plateAnswer {
                    LineRow(title: "Mærkeplade", value: answer, bold: true) { edit = true }
                }
            }.padding(.horizontal, 6)
        } footer: { ActionButton("Ret") { edit = true } }
        .sheet(isPresented: $edit) {
            PartEditor(room: room.name, part: part, creating: false) { updated in
                book.updateRoom(pid, room.id) { stored in
                    guard let index = stored.parts.firstIndex(where: { $0.id == updated.id }) else { return }
                    if stored.parts[index].kind != updated.kind { stored.previousTypes.removeValue(forKey: updated.id) }
                    stored.parts[index] = updated
                }
            }
        }
        .fullScreenCover(item: $photo) { selection in PhotoView(name: selection.name, caption: selection.caption) }
    }
}

struct ManualPartSheet: View {
    let pid: UUID
    let room: Room
    @Environment(FieldBook.self) private var book
    var body: some View {
        let part = Part(id: book.nextPartID(prefix: "M"), name: "", wall: "", position: "", kind: "Ukendt",
                        typeSource: "Angivet af registrant", width: nil, condition: "Ikke vurderet", photo: nil)
        PartEditor(room: room.name, part: part, creating: true) { updated in
            book.updateRoom(pid, room.id) { $0.parts.append(updated) }
        }
    }
}

struct PartEditor: View {
    let room: String
    let creating: Bool
    let save: (Part) -> Void
    @State private var draft: Part
    @State private var width: String
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: String?
    init(room: String, part: Part, creating: Bool, save: @escaping (Part) -> Void) {
        self.room = room
        self.creating = creating
        self.save = save
        _draft = State(initialValue: part)
        _width = State(initialValue: part.width.map { $0.formatted(.number.locale(Locale(identifier: "da_DK")).grouping(.never)) } ?? "")
    }
    var body: some View {
        Page { EmptyView() } content: {
            PageTitle(title: creating ? "Tilføj del" : "Ret bygningsdel", subtitle: room + " · " + draft.id).padding(.top, 18)
            VStack(alignment: .leading, spacing: 14) {
                field("Navn", $draft.name)
                field("Væg", $draft.wall)
                field("Placering", $draft.position)
                if creating {
                    Toggle("Brug vægfoto fra scanningen", isOn: Binding(
                        get: { draft.photo != nil },
                        set: { draft.photo = $0 ? "music-room" : nil }
                    )).frame(minHeight: 44)
                }
                field("Bredde i cm", $width).keyboardType(.decimalPad)
                if !width.isEmpty {
                    Picker("Målemetode", selection: $draft.widthSource) {
                        ForEach(["Målt med målebånd", "Målt med laser", "Anslået af registrant"], id: \.self) { Text($0) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                field("Type", $draft.kind)
                field("Tilstand", $draft.condition)
                field("Note", $draft.note, axis: .vertical)
                if draft.needsPlate || draft.plateAnswer != nil {
                    field("Mærkeplade", Binding(get: { draft.plateAnswer ?? "" }, set: { draft.plateAnswer = $0.isEmpty ? nil : $0 }))
                    Button("Kan ikke aflæses") { draft.plateAnswer = "Kan ikke aflæses" }
                        .foregroundStyle(Palette.brown).frame(minHeight: 44)
                }
            }
        } footer: {
            ActionGroup {
                ActionButton("Annuller", .outline) { dismiss() }
                ActionButton("Gem") {
                    draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    draft.width = parsedWidth
                    save(draft)
                    dismiss()
                }.disabled(!valid)
            }
        }
        .presentationBackground(Palette.paper)
        .onChange(of: draft.kind) { _, _ in draft.typeSource = "Bekræftet af registrant" }
    }

    private func field(_ label: String, _ value: Binding<String>, axis: Axis = .horizontal) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.subheadline.weight(.semibold))
            TextField(label, text: value, axis: axis).focused($focused, equals: label)
                .textInputAutocapitalization(.sentences).padding(10)
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.secondary.opacity(0.7), lineWidth: 0.8) }
                .accessibilityLabel(label)
        }
    }
    private var parsedWidth: Double? {
        Double(width.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }
    private var valid: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (width.isEmpty || parsedWidth.map { $0 > 0 && $0.isFinite } == true)
    }
}

struct CloseupView: View {
    let pid: UUID
    let rid: UUID
    let part: Part
    @Environment(FieldBook.self) private var book
    @Environment(\.dismiss) private var dismiss
    @State private var captured = true
    var body: some View {
        VStack(spacing: 0) {
            BackBar(light: true).overlay {
                Text("Nærfoto").font(.headline).padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            }
            Text("Mærkeplade · " + part.id).font(.body).padding(.vertical, 11)
            GeometryReader { geo in
                DocPhoto(name: "plate").aspectRatio(contentMode: .fill)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .accessibilityLabel("Nærfoto af mærkepladen på " + part.name)
            }
            VStack(spacing: 10) {
                if captured {
                    ActionButton("Brug foto", .camera) { finish(photo: true, unreadable: false) }
                    ActionGroup {
                        ActionButton("Tag om", .cameraOutline) { captured = false }
                        ActionButton("Kan ikke aflæses", .cameraOutline) { finish(photo: false, unreadable: true) }
                    }
                } else {
                    ActionButton("Tag foto", .camera) { captured = true }
                }
            }.padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 12)
        }.foregroundStyle(.white).background(Palette.tray.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar).toolbarColorScheme(.dark, for: .navigationBar)
    }
    private func finish(photo: Bool, unreadable: Bool) {
        book.updateRoom(pid, rid) { room in
            guard let index = room.parts.firstIndex(where: { $0.id == part.id }) else { return }
            if photo { room.parts[index].platePhoto = true }
            if unreadable { room.parts[index].plateAnswer = "Kan ikke aflæses" }
        }
        dismiss()
    }
}

struct PhotoView: View {
    let name: String
    let caption: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button("Luk") { dismiss() }.frame(minWidth: 44, minHeight: 44).padding(.leading, 14)
            ZoomPhoto(name: name).padding(.horizontal, 12).accessibilityLabel(caption)
            Text(caption).font(.body).frame(maxWidth: .infinity).padding(.vertical, 40)
        }.foregroundStyle(.white).background(.black).preferredColorScheme(.dark)
    }
}

private struct ZoomPhoto: UIViewRepresentable {
    let name: String
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.backgroundColor = .black
        let image = context.coordinator.image
        image.image = UIImage(named: name + ".jpg")
        image.contentMode = .scaleAspectFit
        image.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(image)
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            image.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            image.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            image.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            image.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            image.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        tap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(tap)
        return scroll
    }
    func updateUIView(_ uiView: UIScrollView, context: Context) {}
    final class Coordinator: NSObject, UIScrollViewDelegate {
        let image = UIImageView()
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { image }
        @objc func doubleTap(_ tap: UITapGestureRecognizer) {
            guard let scroll = tap.view as? UIScrollView else { return }
            if scroll.zoomScale > 1 {
                scroll.setZoomScale(1, animated: true)
            } else {
                let point = tap.location(in: image)
                let size = CGSize(width: scroll.bounds.width / 2.5, height: scroll.bounds.height / 2.5)
                scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                       width: size.width, height: size.height), animated: true)
            }
        }
    }
}
