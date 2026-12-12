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

extension Room {
    var allSources: [Part] {
        var result = parts + (identity?.linkedSources ?? [])
        if let mergedPart, !result.contains(where: { $0.id == mergedPart.id }) {
            result.insert(mergedPart, at: max(0, min(mergedIndex ?? result.count, result.count)))
        }
        return result
    }

    func canonicalID(for sourceID: String) -> String? {
        guard !(identity?.excludedIDs.contains(sourceID) ?? false) else { return nil }
        return identity?.groups.first { $0.contains(sourceID) }?.first ?? parts.first { $0.id == sourceID }?.id
    }

    func sources(for partID: String) -> [Part] {
        let ids = identity?.groups.first { $0.contains(partID) } ?? [partID]
        let all = allSources
        return ids.compactMap { id in all.first { $0.id == id } }
    }

    var plateQuestions: [Part] {
        parts.compactMap { part in
            let members = sources(for: part.id)
            guard members.allSatisfy({ $0.plateAnswer == nil }) else { return nil }
            return members.first(where: \.asksForPlate)
        }
    }

    var widthQuestions: [(partID: String, question: String)] {
        parts.compactMap { part in
            let members = sources(for: part.id)
            let width = ResolvedWidth(sources: members)
            if width.status == .conflicting { return (part.id, ResolvedWidth.conflictLabel + " · " + part.id) }
            guard width.status != .measured, members.contains(where: { $0.requiresControlWidth == true }) else { return nil }
            return (part.id, "Mangler kontrolmål · " + part.id)
        }
    }

    /// Keep each value with its own source. A difference is reported without choosing a winner.
    func differingFields(for partID: String) -> [String] {
        let members = sources(for: partID)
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
        let active = all.filter { !excluded.contains($0.id) }
        let matches = try motor.match(active.map(IdentitySource.init), decisions: state.decisions, suggestions: suggested, previousGroups: state.groups)
        state.groups = matches.groups.sorted { $0[0] < $1[0] }
        state.reviews = matches.reviews
        let hidden = Set(matches.groups.flatMap { $0.dropFirst() }).union(excluded)
        state.linkedSources = all.filter { hidden.contains($0.id) }
        parts = all.filter { !hidden.contains($0.id) }
        identity = state
        mergedPart = nil
        mergedIndex = nil
        duplicateAnswer = nil
    }
}
