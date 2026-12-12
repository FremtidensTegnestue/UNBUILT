import SwiftUI
import UIKit

private func inkColor(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(uiColor: UIColor { traits in
        let value = traits.userInterfaceStyle == .dark ? dark : light
        return UIColor(red: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 255) / 255,
                       blue: CGFloat(value & 255) / 255, alpha: 1)
    })
}
enum Palette {
    static let paper = inkColor(0xF8F6F0, 0x1B1A17)
    static let ink = inkColor(0x27261F, 0xF8F6F0)
    static let secondary = inkColor(0x635E53, 0xC8C3B9)
    static let brown = inkColor(0x82451E, 0xEDB38A)
    static let buttonText = inkColor(0xFFFCF7, 0x241F19)
    static let search = inkColor(0xECE8DE, 0x302E29)
    static let tray = Color(red: 0.15, green: 0.146, blue: 0.133)
}

struct ActionButton: View {
    enum Style { case primary, outline, camera, cameraOutline }
    let title: String
    var style: Style = .primary
    let systemImage: String?
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @ScaledMetric(relativeTo: .headline) private var buttonSize: CGFloat = 19
    init(_ title: String, _ style: Style = .primary, systemImage: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.style = style
        self.systemImage = systemImage
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if let systemImage { Image(systemName: systemImage).accessibilityHidden(true) }
                Text(title)
            }.font(.system(size: buttonSize, weight: .semibold)).multilineTextAlignment(.center)
                .foregroundStyle(foreground)
                .frame(maxWidth: .infinity, minHeight: 52)
                .padding(.horizontal, 4)
                .background(background, in: RoundedRectangle(cornerRadius: 9))
                .overlay {
                    if style == .outline || style == .cameraOutline {
                        RoundedRectangle(cornerRadius: 9).strokeBorder(foreground.opacity(0.85), lineWidth: 0.8)
                    }
                }
        }
        .buttonStyle(.plain)
        .opacity(enabled || style == .primary ? 1 : 0.45)
    }
    private var foreground: Color {
        switch style {
        case .primary: enabled ? Palette.buttonText : Palette.ink
        case .outline: Palette.ink
        case .camera: .black
        case .cameraOutline: .white
        }
    }
    private var background: Color {
        switch style {
        case .primary: enabled ? Palette.brown : Palette.search
        case .camera: Color(white: 0.97)
        default: .clear
        }
    }
}

struct ActionGroup<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    @ViewBuilder var content: Content
    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout { content }
    }
}

struct BackBar<Trailing: View>: View {
    @Environment(\.dismiss) private var dismiss
    var label: String
    var light: Bool
    var trailing: Trailing
    init(_ label: String = "Tilbage", light: Bool = false, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.label = label
        self.light = light
        self.trailing = trailing()
    }
    var body: some View {
        HStack {
            Button { dismiss() } label: {
                HStack(spacing: 8) { Image(systemName: "chevron.left").font(.body.weight(.medium)); Text(label) }
                    .frame(minHeight: 44)
            }.accessibilityIdentifier("back")
            Spacer()
            trailing
        }
        .foregroundStyle(light ? Color.white : Palette.ink)
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
    }
}

struct MoreMenu<Items: View>: View {
    @ViewBuilder var items: Items
    var body: some View {
        Menu { items } label: {
            Image(systemName: "ellipsis").font(.body.weight(.semibold))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Flere handlinger").accessibilityIdentifier("more")
    }
}

struct TrashButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) {
            Image(systemName: "trash").frame(width: 44, height: 44)
        }.accessibilityLabel(label)
    }
}

struct DeletionRequest {
    let item: FieldBookItem
    let action: String
    let name: String
    let consequence: String

    static func project(_ project: Project) -> Self {
        Self(item: .project(project.id), action: "Slet projekt", name: project.name,
             consequence: "Alle projektets rum, registreringer og fotos slettes permanent fra feltbogen.")
    }

    static func room(_ room: Room, in pid: UUID) -> Self {
        Self(item: .room(pid, room.id), action: "Slet rum", name: room.name,
             consequence: "Alle registreringer, fotos og scanninger i rummet slettes permanent.")
    }

    static func registration(_ part: Part, room: Room, pid: UUID) -> Self {
        let sources = room.sources(for: part.id)
        let count = sources.count
        let contents = count > 1 ? "Delens \(count) observationer og deres nærfotos" : "Registreringen og dens nærfotos"
        return Self(item: .registration(pid, room.id, part.id), action: "Slet del", name: PartFacets(sources: sources).name + " · " + part.id,
                    consequence: contents + " slettes permanent. Rummets vægfotos bevares.")
    }

    static func observation(_ part: Part, room: Room, pid: UUID) -> Self {
        Self(item: .observation(pid, room.id, part.id), action: "Slet observation", name: part.name + " · " + part.id,
             consequence: "Denne observation og dens nærfotos slettes permanent. De øvrige observationer og rummets vægfotos bevares.")
    }
}

private struct DeletionConfirmation: ViewModifier {
    @Binding var request: DeletionRequest?
    let didDelete: () -> Void
    @Environment(FieldBook.self) private var book
    @Environment(Navigation.self) private var navigation
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .alert(request.map { "Slet »" + $0.name + "«?" } ?? "", isPresented: Binding(
                get: { request != nil }, set: { if !$0 { request = nil } }
            ), presenting: request) { selection in
                Button("Annuller", role: .cancel) {}
                Button(selection.action, role: .destructive) {
                    do {
                        try navigation.delete(selection.item, from: book)
                        didDelete()
                    } catch { self.error = error.localizedDescription }
                }
            } message: { Text($0.consequence) }
            .alert("Kunne ikke slette", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) { Button("OK") {} } message: { Text(error ?? "") }
    }
}

extension View {
    func confirmingDeletion(_ request: Binding<DeletionRequest?>, didDelete: @escaping () -> Void = {}) -> some View {
        modifier(DeletionConfirmation(request: request, didDelete: didDelete))
    }
}

struct Page<Header: View, Content: View, Footer: View>: View {
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
            }.scrollDismissesKeyboard(.interactively)
            VStack(spacing: 10) { footer }.padding(.horizontal, 18).padding(.bottom, 20)
        }
        .background(Palette.paper.ignoresSafeArea())
        .foregroundStyle(Palette.ink)
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct ReviewHeading: View {
    let title: String
    var body: some View {
        Text(title).font(.custom("Georgia", size: 33, relativeTo: .largeTitle))
            .multilineTextAlignment(.leading).accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.top, 6).padding(.bottom, 4)
    }
}

struct PageTitle: View {
    let title: String
    var subtitle: String?
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 31
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: titleSize, weight: .bold)).accessibilityAddTraits(.isHeader)
            if let subtitle { Text(subtitle).font(.body).foregroundStyle(Palette.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12).padding(.leading, 3)
    }
}

struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.subheadline.weight(.medium))
            .foregroundStyle(Palette.secondary).accessibilityHidden(true)
    }
}

struct LineRow: View {
    let title: String
    var value = ""
    var bold = false
    var source: String? = nil
    var height: CGFloat = 54
    var action: () -> Void
    @ScaledMetric(relativeTo: .body) private var rowSize: CGFloat = 18.5
    @ScaledMetric(relativeTo: .subheadline) private var valueSize: CGFloat = 16.5
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let stack = size.isAccessibilitySize
        let layout = stack ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    layout {
                        Text(title).font(.system(size: rowSize, weight: bold ? .semibold : .regular))
                            .multilineTextAlignment(.leading).layoutPriority(1)
                        if !stack { Spacer(minLength: 0) }
                        if !value.isEmpty {
                            Text(value).font(.system(size: valueSize)).foregroundStyle(Palette.secondary)
                                .multilineTextAlignment(stack ? .leading : .trailing)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Chevron()
                }
                if let source { Text(source).font(.subheadline).foregroundStyle(Palette.secondary).multilineTextAlignment(.leading) }
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        Divider()
    }
}

struct DocPhoto: View {
    let name: String?
    var box: CGRect? = nil
    @Environment(FieldBook.self) private var book
    @State private var thumbnail: UIImage?
    var body: some View {
        let local = name?.hasPrefix("originals/") == true
        let image = local ? thumbnail : name.flatMap { UIImage(named: $0 + ".jpg") }
        Group {
            if let image {
                Image(uiImage: image).resizable()
            } else {
                ZStack {
                    Palette.search
                    VStack(spacing: 5) { Image(systemName: "photo"); Text("Intet foto").font(.caption) }
                        .foregroundStyle(Palette.secondary)
                }
            }
        }
        .task(id: PhotoKey(path: name, box: box)) {
            thumbnail = nil
            guard local, let name, let url = try? book.motor?.assetURL(for: name) else { return }
            let box = self.box
            let image = await Task.detached { Self.thumbnail(url, box: box) }.value
            if !Task.isCancelled { thumbnail = image }
        }
    }

    nonisolated static func thumbnail(_ url: URL, box: CGRect?) -> UIImage? {
        guard let image = try? OriginalImage.thumbnail(url, maxSize: 1024) else { return nil }
        if let box {
            let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            let boxPixels = box.applying(CGAffineTransform(scaleX: bounds.width, y: bounds.height))
            let rect = boxPixels.integral.intersection(bounds)
            if !rect.isEmpty,
               let crop = OriginalImage.render(image, rect: rect, width: Int(rect.width), height: Int(rect.height))?.makeImage() {
                return UIImage(cgImage: crop)
            }
        }
        return UIImage(cgImage: image)
    }

    private struct PhotoKey: Equatable { let path: String?; let box: CGRect? }
}

extension FieldBook {
    func coverPhoto(for room: Room) -> String? {
        let photos = PhotoJob.documentationPhotos(in: photoJobs[room.id] ?? [])
        return photos.last(where: { $0.partID == nil })?.assetPath
            ?? photos.last?.assetPath
            ?? room.parts.lazy.compactMap(\.photo).first
    }
}

struct FieldPhoto: View {
    let name: String
    var body: some View {
        Palette.search
            .overlay { DocPhoto(name: name).scaledToFill() }
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct PartRow: View {
    let part: Part
    let displayName: String
    var roomName: String? = nil
    var photoSource: Part? = nil
    var documentationStatus: PartDocumentationStatus? = nil
    var width: ResolvedWidth? = nil
    var searchDetails: [String] = []
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var size

    // Leave room around the detected part when the list crops a wide or tall photo to a square.
    private func previewBox(for source: Part) -> CGRect? {
        guard let box = source.detection?.detection.box, !box.isEmpty else { return nil }
        let margin = 0.25 * max(box.width, box.height)
        return box.insetBy(dx: -margin, dy: -margin)
    }

    private var details: String {
        guard let width else { return "" }
        let measure: String? = switch width.status {
        case .measured, .invalid: width.label
        case .estimated: "Ca. " + width.label
        case .methodUnverified: width.label + " (ukontrolleret)"
        case .conflicting: documentationStatus == .conflictingControlWidth ? nil : width.label
        case .unknown: nil
        }
        let condition = part.condition == "Ikke vurderet" || part.condition.isEmpty ? nil : part.condition
        return [measure, condition].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        Button(action: action) {
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                                 : AnyLayout(HStackLayout(spacing: 12))
            layout {
                let source = photoSource ?? part
                if source.listPhoto != nil || !size.isAccessibilitySize {
                    Palette.search.frame(width: 100, height: 98)
                        .overlay {
                            if let photo = source.listPhoto {
                                DocPhoto(name: photo, box: previewBox(for: source)).scaledToFill()
                            } else {
                                Image(systemName: "photo").font(.title2).foregroundStyle(Palette.secondary)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(displayName).font(.headline)
                    Text([roomName, part.shortLocation].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(Palette.secondary)
                    if !details.isEmpty {
                        Text(details).font(.subheadline.monospacedDigit())
                    }
                    if !searchDetails.isEmpty {
                        Text(searchDetails.joined(separator: "\n")).font(.subheadline.monospacedDigit()).lineSpacing(4)
                    }
                    if let documentationStatus {
                        Text(documentationStatus.label).font(.subheadline.weight(.semibold))
                            .foregroundStyle(documentationStatus == .documented ? Palette.ink : Palette.brown)
                            .accessibilityLabel(documentationStatus.accessibilityLabel)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !size.isAccessibilitySize { Chevron() }
            }
            .multilineTextAlignment(.leading).padding(.vertical, 13).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("part-" + part.id)
        Divider()
    }
}

struct SheetHeading: View {
    let title: String
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 31
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: titleSize, weight: .bold)).accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Luk") { dismiss() }.foregroundStyle(Palette.brown).frame(minWidth: 44, minHeight: 44)
        }.padding(.horizontal, 20).padding(.top, 25).padding(.bottom, 12)
    }
}

struct NameSheet: View {
    let title: String
    @State var name: String
    var permitsEmpty = false
    var validate: (String) -> Bool = { _ in true }
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title3.bold())
            TextField(title, text: $name)
                .textInputAutocapitalization(.sentences).autocorrectionDisabled().focused($focused)
                .padding(10).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.secondary, lineWidth: 0.8) }
                .onSubmit(commit).submitLabel(.return)
            ActionGroup {
                ActionButton("Annuller", .outline) { dismiss() }
                ActionButton("Gem", action: commit).disabled(!valid)
            }
        }.padding(18).padding(.top, 10)
        .presentationDetents(size.isAccessibilitySize ? [.large] : [.height(195)]).presentationDragIndicator(.visible)
        .presentationBackground(Palette.paper).foregroundStyle(Palette.ink)
        .onAppear { focused = true }
    }
    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool { (permitsEmpty || !clean.isEmpty) && validate(clean) }
    private func commit() {
        guard valid else { return }
        dismiss()
        save(clean)
    }
}
