import Foundation

struct PartPair: Codable, Hashable, Identifiable {
    let first: String
    let second: String
    init(_ a: String, _ b: String) {
        (first, second) = a < b ? (a, b) : (b, a)
    }
    var id: Self { self }
    var display: String { first + " / " + second }
}

struct PartDecision: Codable, Equatable {
    let pair: PartPair
    let answer: DuplicateAnswer
    var history: [DuplicateAnswer]?
}

struct IdentityMatches: Decodable {
    let groups: [[String]]
    let reviews: [PartPair]
}

struct RoomIdentity: Codable, Equatable {
    var groups: [[String]] = []
    var reviews: [PartPair] = []
    var decisions: [PartDecision] = []
    var linkedSources: [Part] = []
    var excludedIDs: [String] = []
}

/// A read-only summary of one physical part. The observations remain independently editable.
struct ResolvedWidth: Codable, Equatable {
    enum Status: String, Codable {
        case measured, estimated, unknown, invalid, conflicting
        case methodUnverified = "method_unverified"
    }

    static let conflictLabel = "Modstridende kontrolmål"
    let status: Status
    let value: Double?
    let method: String?
    let sourceID: String?
    let unit: String

    init(sources: [Part]) {
        let measured = sources.filter { $0.widthState == .measured }
        unit = "cm"
        if Set(measured.compactMap(\.width)).count > 1 {
            status = .conflicting
            value = nil
            method = nil
            sourceID = nil
            return
        }
        let source = measured.first ?? sources.first { $0.width != nil && $0.widthState != .invalid }
            ?? sources.first { $0.width != nil }
        status = source?.widthState ?? .unknown
        value = source?.width
        method = source?.widthSource
        sourceID = source?.id
    }

    static func text(_ value: Double?) -> String {
        value.map { $0.formatted(.number.locale(Locale(identifier: "da_DK"))) + " cm" } ?? "Ukendt"
    }

    var label: String {
        switch status {
        case .conflicting: Self.conflictLabel
        case .invalid: "Ugyldig bredde"
        default: Self.text(value)
        }
    }

    func detail(includeSource: Bool) -> String {
        if status == .unknown { return "Ikke målt" }
        return [label, method, includeSource ? sourceID : nil].compactMap { $0 }.joined(separator: " · ")
    }
}

/// A physical part's classification. Only settled values have a value in the archive.
struct ResolvedFacet: Codable, Equatable {
    enum Status: String, Codable {
        case unknown, conflicting
        case confirmed = "human_confirmed", reported = "human_reported"
        case proposal = "machine_proposal", unverified = "provenance_unverified"

        var human: Bool { self == .confirmed || self == .reported }
    }

    let status: Status
    var value: String?
    var method: String?
    var sourceID: String?
}

extension Part {
    var typeStatus: ResolvedFacet.Status {
        let type = kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if type.isEmpty || type == "ukendt" { return .unknown }
        switch typeSource {
        case "Bekræftet af registrant": return .confirmed
        case "Angivet af registrant": return .reported
        case "Billedforslag", "Billedforslag · YOLOE", "Billedforslag · YOLOv8", "Rumforslag · RoomPlan": return .proposal
        default: return .unverified
        }
    }

    fileprivate var hasAutomaticName: Bool {
        if let detection { return name == detection.detection.name }
        if let photoConfirmation { return name == photoConfirmation.suggestion.name }
        if let category = geometryCategory, category == "door" || category == "window" {
            return name == (category == "door" ? "Dør" : "Vindue")
        }
        // A linked machine proposal can predate the references above.
        return typeStatus == .proposal && name == kind
    }
}

/// Display and search the physical part without changing any source registration.
struct PartFacets {
    struct Field {
        let resolved: ResolvedFacet
        let value: String
        let sourceID: String?
        var origin: String? { resolved.status == .conflicting ? "Se kilder" : resolved.method }

        var detail: String {
            [sourceID, value, origin].compactMap { $0 }.joined(separator: " · ")
        }
    }

    let name: String
    let kind: Field
    let color: Field

    init(sources: [Part]) {
        func resolve(_ candidates: [ResolvedFacet], conflict: String, clearedID: String? = nil) -> Field {
            let result: ResolvedFacet
            if let first = candidates.first {
                let agrees = candidates.allSatisfy { $0.value?.lowercased() == first.value?.lowercased() }
                result = agrees ? first : ResolvedFacet(status: .conflicting)
            } else {
                result = ResolvedFacet(status: .unknown, method: clearedID == nil ? nil : "Fjernet af registrant",
                                       sourceID: clearedID)
            }
            return Field(resolved: result, value: result.value ?? (result.status == .conflicting ? conflict : "Ukendt"),
                         sourceID: sources.count > 1 ? result.sourceID : nil)
        }
        let types = sources.compactMap { part -> ResolvedFacet? in
            let status = part.typeStatus
            guard status != .unknown else { return nil }
            return ResolvedFacet(status: status, value: part.kind.trimmingCharacters(in: .whitespacesAndNewlines),
                                 method: part.typeSource, sourceID: part.id)
        }
        let reported = types.filter { $0.status.human }
        kind = resolve(reported.isEmpty ? types : reported, conflict: "Flere typer")
        if let primary = sources.first, primary.hasAutomaticName, kind.resolved.status.human {
            name = kind.value
        } else {
            name = sources.first?.name ?? ""
        }

        // An explicit clearing also overrides the photo suggestion, including on linked sources.
        let corrected = sources.filter { $0.colorOverride != nil }
        let colors = (corrected.isEmpty ? sources : corrected).compactMap { part -> ResolvedFacet? in
            guard let visible = part.visibleColor else { return nil }
            return ResolvedFacet(status: visible.origin == .photo ? .proposal : .reported, value: visible.value,
                                 method: visible.origin.label, sourceID: part.id)
        }
        color = resolve(colors, conflict: "Flere farver", clearedID: corrected.first?.id)
    }
}

/// Both the app and the offline catalogue use these terms. Reserved words must
/// match the current classification, even if a note still mentions an old one.
struct PartSearchTerms {
    private static let colors: [String: [String]] = {
        var forms = ["blå": ["blå", "blåt"], "grå": ["grå", "gråt"], "sort": ["sort", "sorte"],
                     "grøn": ["grøn", "grønne", "grønt"],
                     "orange": ["orange"], "beige": ["beige"], "lilla": ["lilla"], "rosa": ["rosa"], "creme": ["creme"]]
        for color in ["hvid", "rød", "gul", "brun"] {
            forms[color] = [color, color + "e", color + "t"]
        }
        return forms
    }()
    private static let types = ["dør": ["dør", "døre", "døren", "dørene"], "dørgreb": ["dørgreb"],
                                "radiator": ["radiator", "radiatoren", "radiatorer"]]
    static let reserved = Set((Array(colors.values) + Array(types.values)).flatMap { $0 })
    static let prepositions: Set<String> = ["ved", "mod", "til", "under", "over", "på", "i", "med", "bag", "for", "fra", "af"]
    static let idPattern = #"^[a-z]-[0-9]{3,}$"#

    let text: String
    let keywords: [String]
    let nameplates: [(sourceID: String, detail: String)]

    init(sources: [Part], room: String, facets: PartFacets) {
        let fields = sources.flatMap { [$0.id, $0.name, $0.wall, $0.position, $0.note, $0.surface?.value ?? ""] }
        // Only a registrant's answer is searchable. The raw OCR stays with its photo.
        let plates = sources.compactMap { source -> (id: String, answer: String)? in
            guard let answer = source.plateAnswer, answer != Part.unreadablePlateAnswer else { return nil }
            return (source.id, answer)
        }
        nameplates = plates.map { ($0.id, sources.count > 1 ? $0.id + " · " + $0.answer : $0.answer) }
        text = (fields + plates.map(\.answer) + [room, facets.kind.value, facets.color.value]).joined(separator: " ")
        var terms = Self.colors[facets.color.value.lowercased()] ?? []
        // For an unspecified type, look at the subject of the name, never a location like “ved døren”.
        let subjects = facets.kind.value == "Ukendt" ? sources.map(\.name) : [facets.kind.value]
        let categories = Set(subjects.compactMap { subject -> String? in
            let words = subject.lowercased().split { !$0.isLetter }.map(String.init)
            for word in words.prefix(while: { !Self.prepositions.contains($0) }) {
                if let category = Self.types.first(where: { _, forms in forms.contains { word.hasSuffix($0) } }) {
                    return category.key
                }
            }
            return nil
        })
        if categories.count == 1, let category = categories.first { terms += Self.types[category] ?? [] }
        // A plate code can have the same shape as a local ID, e.g. V-1234.
        let codes = plates.flatMap { $0.answer.lowercased().split(whereSeparator: \.isWhitespace).map(String.init) }
        let ids = sources.map { $0.id.lowercased() } + codes
        keywords = terms + ids.filter { $0.range(of: Self.idPattern, options: .regularExpression) != nil }
    }
}

// Keep the evidence contract independent of mutable catalogue names and classifications.
struct IdentitySource: Encodable {
    let id: String
    let label: String?
    let photoID: UUID?
    let epochID: UUID?
    let wallID: UUID?
    let surfaceID: UUID?
    let point: SIMD3<Float>?
    let ray: DetectionRay?

    init(_ part: Part) {
        self.init(id: part.id, photoID: part.detection?.photoID, detection: part.detection?.detection,
                  geometry: part.geometry, geometryCategory: part.geometryCategory)
    }

    init(id: String, photoID: UUID?, detection: Detection?,
         geometry: SpatialLocation? = nil, geometryCategory: String? = nil) {
        let location = geometry ?? detection?.spatial
        self.id = id
        label = detection?.label ?? geometryCategory
        self.photoID = photoID
        surfaceID = location?.surfaceID
        point = location?.worldMeters
        epochID = location?.epochID ?? detection?.viewRay?.epochID
        let sight = detection?.viewRay
        ray = sight?.epochID == epochID && (location?.wallID == nil || location?.wallID == sight?.intersectedWallID) ? sight : nil
        wallID = location == nil ? ray?.intersectedWallID : location?.wallID
    }
}

/// A read-only index for one pass over a room. Keep source order in the arrays,
/// including a legacy merged registration, and never cache across room edits.
struct RoomSourceIndex {
    let room: Room
    let allSources: [Part]
    private let offsets: [String: Int]
    let visibleIDs: Set<String>
    private let excluded: Set<String>
    private var groups: [String: [String]] = [:]

    init(_ room: Room) {
        self.room = room
        let all = room.allSources
        allSources = all
        offsets = Dictionary(all.indices.lazy.map { (all[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
        visibleIDs = Set(room.parts.lazy.map(\.id))
        excluded = Set(room.identity?.excludedIDs ?? [])
        for group in room.identity?.groups ?? [] {
            for id in group where groups[id] == nil { groups[id] = group }
        }
    }

    func source(_ id: String) -> Part? { offsets[id].map { allSources[$0] } }

    func canonicalID(for sourceID: String) -> String? {
        guard !excluded.contains(sourceID) else { return nil }
        return groups[sourceID]?.first ?? (visibleIDs.contains(sourceID) ? sourceID : nil)
    }

    func sources(for partID: String) -> [Part] {
        if let group = groups[partID] { return group.compactMap(source) }
        guard let offset = offsets[partID] else { return [] }
        return [allSources[offset]]
    }

    func facets(for partID: String) -> PartFacets {
        PartFacets(sources: sources(for: partID))
    }

    func title(for partID: String) -> String {
        facets(for: partID).name + " · " + partID
    }

    var plateQuestions: [Part] {
        room.parts.compactMap { part in
            let members = sources(for: part.id)
            guard members.allSatisfy({ $0.plateAnswer == nil }) else { return nil }
            return members.first(where: \.asksForPlate)
        }
    }

    var widthQuestions: [(partID: String, question: String)] {
        room.parts.compactMap { part in
            let members = sources(for: part.id)
            let width = ResolvedWidth(sources: members)
            if width.status == .conflicting { return (part.id, ResolvedWidth.conflictLabel + " · " + part.id) }
            guard width.status != .measured, members.contains(where: { $0.requiresControlWidth == true }) else { return nil }
            return (part.id, "Mangler kontrolmål · " + part.id)
        }
    }

    var openQuestions: [String] {
        var result = plateQuestions.map { "Kan mærkepladen aflæses? · " + $0.id }
        result += widthQuestions.map(\.question)
        for question in room.identity?.reviews ?? [] {
            result.append("Samme del? · " + question.display)
        }
        return result
    }
}

extension Room {
    func facets(for partID: String) -> PartFacets {
        PartFacets(sources: sources(for: partID))
    }

    var allSources: [Part] {
        var result = parts
        if let linked = identity?.linkedSources, !linked.isEmpty { result.append(contentsOf: linked) }
        if let mergedPart, !result.contains(where: { $0.id == mergedPart.id }) {
            result.insert(mergedPart, at: max(0, min(mergedIndex ?? result.count, result.count)))
        }
        return result
    }

    func canonicalID(for sourceID: String) -> String? {
        guard !(identity?.excludedIDs.contains(sourceID) ?? false) else { return nil }
        return identity?.groups.first { $0.contains(sourceID) }?.first ?? parts.first { $0.id == sourceID }?.id
    }

    // A single card needs no room-wide index or concatenation of the two collections.
    func sources(for partID: String) -> [Part] {
        let ids = identity?.groups.first { $0.contains(partID) } ?? [partID]
        return ids.compactMap { id in
            parts.first { $0.id == id } ?? identity?.linkedSources.first { $0.id == id }
                ?? (mergedPart?.id == id ? mergedPart : nil)
        }
    }

    func differingFields(for partID: String) -> [String] {
        Self.differingFields(in: sources(for: partID))
    }

    /// Keep each value with its own source. A difference is reported without choosing a winner.
    static func differingFields(in members: [Part]) -> [String] {
        guard members.count > 1 else { return [] }
        var fields: [String] = []
        func check(_ name: String, _ values: [String]) {
            if Set(values.filter { !$0.isEmpty }).count > 1 { fields.append(name) }
        }
        check("navn", members.map(\.name))
        check("type", members.map(\.kind).filter { $0 != "Ukendt" })
        if Set(members.compactMap(\.width)).count > 1 { fields.append("bredde") }
        check("væg", members.map(\.wall))
        check("placering", members.map(\.position))
        check("tilstand", members.map(\.condition).filter { $0 != "Ikke vurderet" })
        check("farve", members.compactMap { $0.visibleColor?.value.lowercased() })
        check("overflade", members.compactMap { $0.surface?.value })
        check("note", members.map(\.note))
        check("mærkeplade", members.compactMap(\.plateAnswer))
        return fields
    }

    /// Replace the source collection before projecting again, retaining decisions and legacy metadata.
    mutating func replaceSources(_ sources: [Part]) {
        parts = sources
        identity?.linkedSources = []
        mergedPart = nil
    }

    mutating func decide(_ pair: PartPair, _ answer: DuplicateAnswer?) {
        var state = identity ?? RoomIdentity()
        let previous = state.decisions.first { $0.pair == pair }
        guard previous?.answer != answer else { return }
        // A confirmed pair can have two spatially plausible alternatives. Undo must
        // release the former manual group before the motor considers those alternatives.
        if previous?.answer == .same && answer == nil {
            state.groups.removeAll { $0.contains(pair.first) && $0.contains(pair.second) }
        }
        state.decisions.removeAll { $0.pair == pair }
        var history = previous?.history ?? []
        if let answer {
            if let previous { history.append(previous.answer) }
            state.decisions.append(PartDecision(pair: pair, answer: answer, history: history.isEmpty ? nil : history))
        } else if let restored = history.popLast() {
            state.decisions.append(PartDecision(pair: pair, answer: restored, history: history.isEmpty ? nil : history))
        }
        identity = state
    }

    mutating func changeSource(_ id: String, _ change: (inout Part) -> Void) {
        var all = allSources
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        change(&all[i])
        replaceSources(all)
    }

    mutating func splitSource(_ id: String) {
        let others = sources(for: id).filter { $0.id != id }
        for other in others { decide(PartPair(id, other.id), .different) }
    }

    mutating func excludeSource(_ id: String, excluded: Bool) {
        var state = identity ?? RoomIdentity()
        state.excludedIDs.removeAll { $0 == id }
        if excluded { state.excludedIDs.append(id) }
        identity = state
    }

    mutating func reconcile(using motor: LocalMotor) throws {
        let all = allSources
        var state = identity ?? RoomIdentity()
        let suggested = pair.count == 2 ? [PartPair(pair[0], pair[1])] : []
        if let duplicateAnswer, let legacy = suggested.first, !state.decisions.contains(where: { $0.pair == legacy }) {
            state.decisions.append(PartDecision(pair: legacy, answer: duplicateAnswer))
        }
        let excluded = Set(state.excludedIDs)
        let active = excluded.isEmpty ? all : all.filter { !excluded.contains($0.id) }
        let matches = try motor.match(active.map(IdentitySource.init), decisions: state.decisions, suggestions: suggested, previousGroups: state.groups)
        state.groups = matches.groups.sorted { $0[0] < $1[0] }
        state.reviews = matches.reviews
        let hidden = Set(matches.groups.flatMap { $0.dropFirst() }).union(excluded)
        state.linkedSources = hidden.isEmpty ? [] : all.filter { hidden.contains($0.id) }
        parts = hidden.isEmpty ? all : all.filter { !hidden.contains($0.id) }
        identity = state
        mergedPart = nil
        mergedIndex = nil
        duplicateAnswer = nil
    }
}
