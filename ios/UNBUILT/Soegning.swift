import SwiftUI

struct SearchFilters {
    struct Selection: Equatable {
        var roomID: UUID?
        var kind: String?
        var color: String?
        var width = ""
    }

    private let selection: Selection
    private var words: [String] = []
    private var keywords: [String] = []
    private(set) var minimum: Double?
    private(set) var invalidWidth = false

    init(_ text: String, selection: Selection = Selection()) {
        self.selection = selection
        let width = selection.width.trimmingCharacters(in: .whitespacesAndNewlines)
        if !width.isEmpty {
            minimum = Double(width.replacingOccurrences(of: ",", with: "."))
            invalidWidth = width.range(of: #"^\d+(?:[,.]\d+)?$"#, options: .regularExpression) == nil || minimum?.isFinite != true
        }
        var rest = text.lowercased()
        if let match = rest.range(of: #"(?:^|\s)over\s*\d+(?:[,.]\d+)?(?:\s*cm)?(?=\s|$)"#, options: .regularExpression) {
            let number = rest[match].filter { $0.isNumber || $0 == "." || $0 == "," }
            if let value = Double(String(number).replacingOccurrences(of: ",", with: ".")), value.isFinite {
                minimum = max(minimum ?? 0, value)
            } else {
                invalidWidth = true
            }
            rest.replaceSubrange(match, with: " ")
        }
        var previous = ""
        for word in rest.split(whereSeparator: \.isWhitespace).map(String.init) {
            if word.range(of: PartSearchTerms.idPattern, options: .regularExpression) != nil ||
                (PartSearchTerms.reserved.contains(word) && !PartSearchTerms.prepositions.contains(previous)) {
                keywords.append(word)
            } else {
                words.append(word)
            }
            previous = word
        }
    }

    struct Hit: Identifiable {
        let roomID: UUID
        let roomLabel: String
        let part: Part
        let facets: PartFacets
        let width: ResolvedWidth
        let photoSource: Part?
        let sourceIDs: [String]
        let text: String
        let keywords: [String]
        private let nameplates: [(sourceID: String, detail: String)]

        init(_ part: Part, roomID: UUID, roomLabel: String, sources: [Part]) {
            self.part = part
            self.roomID = roomID
            self.roomLabel = roomLabel
            facets = PartFacets(sources: sources)
            width = ResolvedWidth(sources: sources)
            photoSource = sources.first { $0.photo != nil }
            sourceIDs = sources.map(\.id)
            let terms = PartSearchTerms(sources: sources, room: roomLabel, facets: facets)
            text = terms.text.lowercased()
            keywords = terms.keywords
            nameplates = terms.nameplates
        }

        var id: String { roomID.uuidString + "/" + part.id }
        var colorDetail: String? { facets.color.value == "Ukendt" ? nil : facets.color.detail }
        var widthDetail: String { width.detail(includeSource: sourceIDs.count > 1) }
        var needsMeasurement: Bool { width.status != .measured }
        var details: [String] {
            var lines: [String] = []
            if !part.position.isEmpty && !facets.name.localizedCaseInsensitiveContains(part.position) {
                lines.append(part.position)
            }
            if sourceIDs.count > 1 || !facets.name.localizedCaseInsensitiveContains(facets.kind.value) {
                lines.append(facets.kind.detail)
            }
            lines.append(widthDetail)
            if let colorDetail { lines.append(colorDetail) }
            lines += nameplates.map { "Mærkeplade · " + $0.detail }
            let shown = [width.sourceID, facets.kind.sourceID, colorDetail == nil ? nil : facets.color.sourceID]
                + nameplates.map(\.sourceID)
            let aliases = sourceIDs.dropFirst().filter { !shown.contains($0) }
            if !aliases.isEmpty { lines.append("Kilde-ID · " + aliases.joined(separator: ", ")) }
            return lines
        }
    }

    func matches(_ hit: Hit) -> Bool {
        guard !invalidWidth,
              selection.roomID == nil || selection.roomID == hit.roomID,
              selection.kind == nil || selection.kind?.lowercased() == hit.facets.kind.value.lowercased(),
              selection.color == nil || selection.color?.lowercased() == hit.facets.color.value.lowercased(),
              keywords.allSatisfy(hit.keywords.contains),
              words.allSatisfy(hit.text.contains) else { return false }
        if let minimum, !hit.needsMeasurement, let value = hit.width.value { return value > minimum }
        return true
    }

    func hit(_ part: Part, in room: Room) -> Hit? {
        guard room.canonicalID(for: part.id) == part.id else { return nil }
        let hit = Hit(part, roomID: room.id, roomLabel: room.name, sources: room.sources(for: part.id))
        return matches(hit) ? hit : nil
    }
}

// Build the searchable text and source lookup once per project snapshot, not per keystroke.
struct SearchCatalogue {
    let rooms: [(UUID, String)]
    let kinds: [String]
    let colors: [String]
    let parts: [SearchFilters.Hit]

    init(project: Project) {
        let names = Dictionary(grouping: project.rooms, by: \.name)
        rooms = project.rooms.enumerated().map { index, room in
            (room.id, names[room.name]?.count == 1 ? room.name : "\(room.name) · rum \(index + 1)")
        }
        let hits = zip(project.rooms, rooms).flatMap { room, option in
            let sources = Dictionary(room.allSources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var groups: [String: [String]] = [:]
            for group in room.identity?.groups ?? [] {
                if let first = group.first { groups[first] = group }
            }
            return room.parts.map { part in
                let members = groups[part.id]?.compactMap { sources[$0] } ?? [part]
                return SearchFilters.Hit(part, roomID: room.id, roomLabel: option.1, sources: members)
            }
        }
        func options(_ values: [String]) -> [String] {
            var seen = Set<String>()
            return values.filter { seen.insert($0.lowercased()).inserted }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        parts = hits
        kinds = options(hits.map(\.facets.kind.value))
        colors = options(hits.map(\.facets.color.value))
    }
}

struct SearchView: View {
    private let project: Project
    private let catalogue: SearchCatalogue
    @Environment(Navigation.self) private var navigation
    @Environment(\.dynamicTypeSize) private var size
    @State private var query = ""
    @State private var selection = SearchFilters.Selection()
    @FocusState private var focused: Field?
    private enum Field { case text, width }

    init(project: Project) {
        self.project = project
        catalogue = SearchCatalogue(project: project)
    }

    var body: some View {
        let filters = SearchFilters(query, selection: selection)
        let hits = catalogue.parts.filter(filters.matches)
        let results = filters.minimum == nil ? hits : hits.filter { !$0.needsMeasurement }
        let uncertain = filters.minimum == nil ? [] : hits.filter(\.needsMeasurement)
        Page {
            BackBar(project.name) {
                if !query.isEmpty || selection != .init() {
                    Button("Nulstil") {
                        focused = nil
                        query = ""
                        selection = .init()
                    }.frame(minHeight: 44).foregroundStyle(Palette.brown)
                }
            }
        } content: {
            searchField
            controls
            Divider()
            if filters.invalidWidth {
                Text("Angiv en bredde i cm, fx 80,5.").foregroundStyle(Palette.brown).padding(.vertical, 16)
            } else {
                let limited = filters.minimum != nil
                VStack(alignment: .leading, spacing: 4) {
                    if results.isEmpty {
                        Text(limited ? "Ingen målmatch" : "Ingen dele fundet")
                    } else {
                        Text(limited ? "\(results.count) målmatch" : results.count == 1 ? "1 del" : "\(results.count) dele")
                    }
                    if let minimum = filters.minimum {
                        Text("Over " + ResolvedWidth.text(minimum) + (uncertain.isEmpty ? "" : " · \(uncertain.count) med usikker bredde"))
                            .font(.subheadline).foregroundStyle(Palette.secondary)
                    }
                }.font(.headline).padding(.top, 14).accessibilityAddTraits(.isHeader)
                // Keep one stable child per physical part when a correction moves it between sections.
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(results + uncertain) { hit in
                        VStack(alignment: .leading, spacing: 0) {
                            if hit.id == uncertain.first?.id {
                                Text("Ukendt eller ukontrolleret bredde").font(.headline)
                                    .padding(.top, 20).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                            }
                            result(hit)
                        }
                    }
                }
            }
        } footer: { EmptyView() }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondary).accessibilityHidden(true)
            TextField("Søg i dele", text: $query).focused($focused, equals: .text)
                .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
            if !query.isEmpty {
                Button { query = ""; focused = .text } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel("Ryd søgning")
            }
        }.padding(.leading, 12).frame(minHeight: 44)
            .background(Palette.search, in: RoundedRectangle(cornerRadius: 9))
            .padding(.top, 8)
    }

    private var controls: some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 4) {
            layout {
                menu("Rum", all: "Alle rum", selection: $selection.roomID, options: catalogue.rooms)
                menu("Type", all: "Alle typer", selection: $selection.kind, options: catalogue.kinds.map { ($0, $0) })
                menu("Farve", all: "Alle farver", selection: $selection.color, options: catalogue.colors.map { ($0, $0) })
            }
            layout {
                Text("Kontrolleret bredde over").font(.subheadline)
                HStack(spacing: 6) {
                    TextField("cm", text: $selection.width)
                        .accessibilityLabel("Kontrolleret bredde over i cm")
                        .accessibilityIdentifier("search-width")
                        .focused($focused, equals: .width).keyboardType(.numbersAndPunctuation)
                        .submitLabel(.done).multilineTextAlignment(.trailing)
                        .frame(minWidth: 52, minHeight: 44)
                    if !selection.width.isEmpty {
                        Text("cm").foregroundStyle(Palette.secondary)
                    }
                }.padding(.horizontal, 10).background(Palette.search, in: RoundedRectangle(cornerRadius: 8))
            }
        }.padding(.vertical, 8)
    }

    private func menu<Value: Hashable>(_ title: String, all: String, selection: Binding<Value?>,
                                       options: [(Value, String)]) -> some View {
        let value = selection.wrappedValue
        let label = options.first { $0.0 == value }?.1 ?? value as? String
        return Menu {
            Button(all) { selection.wrappedValue = nil }
            ForEach(options, id: \.0) { option in
                Button { selection.wrappedValue = option.0 } label: {
                    if value == option.0 { Label(option.1, systemImage: "checkmark") }
                    else { Text(option.1) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(label ?? title).multilineTextAlignment(.leading)
                Image(systemName: "chevron.down").font(.caption)
            }.font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44).padding(.horizontal, 4)
                .foregroundStyle(label == nil ? Palette.ink : Palette.brown)
                .background(label == nil ? .clear : Palette.search, in: RoundedRectangle(cornerRadius: 8))
        }.accessibilityLabel(title).accessibilityValue(label ?? all)
    }

    private func result(_ hit: SearchFilters.Hit) -> some View {
        PartRow(part: hit.part, displayName: hit.facets.name, roomName: hit.roomLabel,
                photoSource: hit.photoSource, searchDetails: hit.details) {
            focused = nil
            navigation.push(.part(project.id, hit.roomID, hit.part.id))
        }
    }
}
