import Foundation

public struct TeamFields: Codable, Equatable {
    public var name: String
    public var day: Int?
    public var time: String?
    public var loc: String?
    public var amount: String?
    public var currency: String?
    public var checked: Bool?

    public init(name: String, day: Int? = nil, time: String? = nil, loc: String? = nil) {
        self.name = name
        self.day = day
        self.time = time
        self.loc = loc
    }

    public var summary: String {
        [day.map { "\($0)일차" }, time, name, loc, amount, currency, checked.map { $0 ? "완료" : "미완료" }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

public struct TeamItem: Identifiable, Codable, Equatable {
    public var id: String
    public let kind: String
    public var data: TeamFields
    public var revision: Int

    public init(kind: String, data: TeamFields) {
        self.id = UUID().uuidString.lowercased()
        self.kind = kind
        self.data = data
        self.revision = 0
    }

    public var personal: Bool { kind == "note" || kind == "personal" }

    public static func seed(_ trip: TripDocument) throws -> [TeamItem] {
        guard trip.raw["localOnly"] as? Bool != true else { throw ShareAPIError.localOnly }
        return trip.days.enumerated().flatMap { offset, day -> [TeamItem] in
            (day["items"] as? [[String: Any]] ?? []).map { item in
                let label = item["displayName"] as? String ?? ""
                let time = item["time"] as? String ?? ""
                return TeamItem(
                    kind: "place",
                    data: TeamFields(
                        name: label.isEmpty ? (item["name"] as? String ?? "장소") : label, day: offset + 1,
                        time: time.range(of: "^([01][0-9]|2[0-3]):[0-5][0-9]$", options: .regularExpression) != nil
                            ? time : "",
                        loc: item["loc"] as? String ?? ""
                    ))
            }
        }
    }
}

public struct TeamWrite: Codable, Identifiable {
    public let operation: String
    public var id: String { operation }
    public let item: TeamItem
    public let revision: Int
    public let remove: Bool

    // Optional so existing outboxes decode as before. Never send this local flag to the RPC.
    private var needsApproval: Bool?
    public private(set) var rejection: TeamResponse?
    public var canAutoSend: Bool { needsApproval != true && rejection == nil }

    public func holding(_ decision: TeamResponse) -> Self {
        var held = self
        held.rejection = decision
        return held
    }

    public func awaitingApproval() -> Self {
        var held = self
        held.needsApproval = true
        return held
    }

    public func approved() -> Self {
        var ready = self
        ready.needsApproval = nil
        return ready
    }

    public init(item: TeamItem, remove: Bool = false) {
        operation = UUID().uuidString.lowercased()
        self.item = item
        self.revision = item.revision
        self.remove = remove
    }

    public func rebased(on latest: TeamItem?) -> TeamWrite {
        var target = latest ?? TeamItem(kind: item.kind, data: item.data)
        target.data = item.data
        return TeamWrite(item: target, remove: remove)
    }
}

public struct TeamSummary: Codable, Identifiable {
    public let id: String
    public let role: String
    public let name: String?
}

public struct TeamUndo: Codable {
    public let operation: String
    public let name: String
}

public struct TeamResponse: Codable {
    public let undo: TeamUndo?
    public let status: String
    public let id: String?
    public let cursor: Int?
    public let role: String?
    public let name: String?
    public let members: [TeamSummary]?
    public let trips: [TeamSummary]?
    public let items: [TeamItem]?
    public let current: TeamItem?
    public let code: String?
    public let inviteActive: Bool?
    public let expiresAt: Int64?

    // A join can return only an ID. Replace its placeholder after the first open.
    public func updatingList(_ trips: [TeamSummary], createdName: String? = nil) -> [TeamSummary] {
        guard status == "ok", let id else { return trips }
        var next = trips
        let previous = trips.first { $0.id == id }
        let summary = TeamSummary(id: id, role: role ?? previous?.role ?? (createdName == nil ? "" : "owner"),
                                  name: name ?? createdName ?? previous?.name ?? "공동 여행")
        if let index = next.firstIndex(where: { $0.id == id }) {
            next[index] = summary
        } else {
            next.insert(summary, at: 0)
        }
        return next
    }
}
