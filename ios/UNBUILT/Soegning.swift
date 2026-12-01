import SwiftUI

struct SearchFilters {
    var kind = ""
    var position = ""
    var minimum: Double?
    var white = false
    var words: [String] = []

    init(_ text: String) {
        var rest = text.lowercased()
        if let match = rest.range(of: #"over\s*\d+(?:[,.]\d+)?\s*(?:cm)?"#, options: .regularExpression) {
            let number = rest[match].filter { $0.isNumber || $0 == "." || $0 == "," }
            minimum = Double(String(number).replacingOccurrences(of: ",", with: "."))
            rest.removeSubrange(match)
        }
        for place in ["ved døren", "under vinduet"] where rest.contains(place) {
            position = place.prefix(1).uppercased() + place.dropFirst()
            rest = rest.replacingOccurrences(of: place, with: "")
        }
        if rest.contains("radiator") {
            kind = "Radiator"
            rest = rest.replacingOccurrences(of: #"radiator(?:er|en)?"#, with: "", options: .regularExpression)
        } else if rest.contains("dør") {
            kind = "Dør"
            rest = rest.replacingOccurrences(of: #"dør(?:ene|en|e)?"#, with: "", options: .regularExpression)
        }
        if rest.contains("hvid") {
            white = true
            rest = rest.replacingOccurrences(of: #"hvid(?:e|t)?"#, with: "", options: .regularExpression)
        }
        words = rest.split(whereSeparator: \.isWhitespace).map(String.init)
    }
    private func matches(_ part: Part, room: Room) -> Bool {
        let haystack = [part.id, part.name, part.kind, part.wall, part.position, room.name, part.note].joined(separator: " ").lowercased()
        let searchableType = part.kind.isEmpty || part.kind == "Ukendt" ? part.name : part.kind
        guard kind.isEmpty || searchableType.localizedCaseInsensitiveContains(kind),
              position.isEmpty || haystack.localizedCaseInsensitiveContains(position) else { return false }
        return words.allSatisfy { haystack.localizedCaseInsensitiveContains($0) }
    }

    struct Hit: Identifiable {
        let room: Room
        let part: Part
        var id: String { room.id.uuidString + "/" + part.id }
        var colorDetail: String?
        var widthDetail: String?
        var needsMeasurement = false
    }

    func hit(_ part: Part, in room: Room) -> Hit? {
        let sources = room.sources(for: part.id)
        guard sources.contains(where: { matches($0, room: room) }) else { return nil }
        var hit = Hit(room: room, part: part)
        if white {
            let reported = sources.filter { $0.colorOverride != nil }
            let reportedColors = Set(reported.compactMap { $0.visibleColor?.value.lowercased() })
            guard reportedColors.count <= 1 else { return nil }
            let candidates = reported.isEmpty ? sources : reported
            guard let source = candidates.first(where: { $0.visibleColor?.value.lowercased() == "hvid" }),
                  let color = source.visibleColor else { return nil }
            hit.colorDetail = sources.count > 1 ? source.id + " · " + color.description : color.description
        }
        guard let minimum else { return hit }
        let measured = sources.filter { $0.widthStatus == "measured" }
        if Set(measured.compactMap(\.width)).count > 1 {
            hit.needsMeasurement = true
            hit.widthDetail = "Modstridende kontrolmål"
        } else if let source = measured.first, let width = source.width {
            guard width > minimum else { return nil }
            hit.widthDetail = source.widthText + " · " + source.widthSource
        } else {
            hit.needsMeasurement = true
            if let source = sources.first(where: { $0.width != nil }) {
                hit.widthDetail = source.widthText + " · " + source.widthSource
            } else {
                hit.widthDetail = "Ikke målt"
            }
        }
        return hit
    }
}

struct SearchView: View {
    let project: Project
    @Environment(Navigation.self) private var navigation
    @State private var query: String
    @State private var filters: SearchFilters
    @FocusState private var focused: Bool
    @State private var facet: Facet?
    init(project: Project) {
        self.project = project
        let example = project.rooms.flatMap(\.parts).contains { $0.id == "R-014" && $0.name == "Radiator ved døren" }
        let text = example ? "radiator ved døren" : ""
        _query = State(initialValue: text)
        _filters = State(initialValue: SearchFilters(text))
    }

    private enum Facet: String, Identifiable {
        case kind = "Type", position = "Placering", width = "Kontrolleret bredde over", color = "Farve"
        var id: String { rawValue }
    }
    private var hits: [SearchFilters.Hit] {
        project.rooms.flatMap { room in
            room.parts.compactMap { filters.hit($0, in: room) }
        }
    }
    var body: some View {
        Page { BackBar(project.name) } content: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondary)
                TextField("Søg i dele", text: $query).focused($focused)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                if !query.isEmpty {
                    Button { query = ""; focused = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.secondary)
                    }.accessibilityLabel("Ryd søgning").frame(minWidth: 34, minHeight: 44)
                }
            }.padding(.horizontal, 12).frame(minHeight: 44)
                .background(Palette.search, in: RoundedRectangle(cornerRadius: 9))
                .padding(.top, 10).padding(.bottom, 20)
            Divider()
            if !filters.kind.isEmpty { facetRow(.kind, filters.kind) }
            if !filters.position.isEmpty { facetRow(.position, filters.position) }
            if let minimum = filters.minimum { facetRow(.width, "\(minimum.formatted()) cm") }
            if filters.white { facetRow(.color, "Hvid") }
            let results = hits
            let measured = results.filter { !$0.needsMeasurement }
            let unknown = results.filter(\.needsMeasurement)
            VStack(alignment: .leading, spacing: 0) {
                if measured.isEmpty { Text(filters.minimum == nil ? "Ingen dele fundet" : "Ingen målmatch").foregroundStyle(Palette.secondary).padding(.vertical, 16) }
                ForEach(measured) { hit in result(hit) }
                if !unknown.isEmpty {
                    Text("Ukendt eller ukontrolleret bredde").font(.headline).padding(.vertical, 14)
                    ForEach(unknown) { hit in result(hit) }
                }
            }.padding(.top, 16)
        } footer: { EmptyView() }
        .onChange(of: query) { _, value in filters = SearchFilters(value) }
        .sheet(item: $facet) { item in
            NameSheet(title: item.rawValue, name: facetValue(item), permitsEmpty: true, validate: { value in
                guard item == .width, !value.isEmpty else { return true }
                return Double(value.replacingOccurrences(of: ",", with: ".")).map { $0.isFinite && $0 >= 0 } == true
            }) { value in
                switch item {
                case .kind: filters.kind = value
                case .position: filters.position = value
                case .width: filters.minimum = Double(value.replacingOccurrences(of: ",", with: "."))
                case .color: filters.white = value.localizedCaseInsensitiveContains("hvid")
                }
            }
        }
    }

    private func facetValue(_ item: Facet) -> String {
        switch item {
        case .kind: filters.kind
        case .position: filters.position
        case .width: filters.minimum?.formatted() ?? ""
        case .color: filters.white ? "Hvid" : ""
        }
    }
    private func facetRow(_ item: Facet, _ value: String) -> some View {
        VStack(spacing: 0) {
            Button { focused = false; facet = item } label: {
                HStack(spacing: 4) {
                    Text(item.rawValue + ":").fontWeight(.semibold)
                    Text(value).foregroundStyle(Palette.secondary)
                    Spacer()
                    Chevron()
                }.frame(minHeight: 46).contentShape(Rectangle())
            }
            Divider()
        }
    }
    private func result(_ hit: SearchFilters.Hit) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PartRow(part: hit.part, roomName: hit.room.name, photoSource: hit.room.sources(for: hit.part.id).first { $0.photo != nil }) {
                focused = false
                navigation.push(.part(project.id, hit.room.id, hit.part.id))
            }
            if let detail = hit.widthDetail {
                Text(detail)
                    .font(.subheadline).foregroundStyle(Palette.secondary).padding(.vertical, 6)
            }
            if let color = hit.colorDetail {
                Text(color).font(.subheadline).foregroundStyle(Palette.secondary).padding(.bottom, 6)
            }
        }
    }
}
