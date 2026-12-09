import Foundation

public struct PlacePresentation {
    public let name: String
    public let address: String
    public let reference: ResolvedPlace?
}

public typealias SavedPlacePresentation = PlacePresentation

public struct SavedPlaceDocument: Identifiable {
    public let id, sourceKey: String
    public let payload: [String: Any]
    public let createdAt, updatedAt: Double
    public init(id: String, sourceKey: String, payload: [String: Any], createdAt: Double, updatedAt: Double) {
        self.id = id; self.sourceKey = sourceKey; self.payload = payload; self.createdAt = createdAt; self.updatedAt = updatedAt
    }
    public var draft: PlaceDraft { PlaceDraft(item: payload) }

    public var googlePlaceID: String? { PlacePresentation.googlePlaceID(in: payload) }

    public func presentation(resolved: [String: ResolvedPlace], now: Date = Date()) -> SavedPlacePresentation {
        PlacePresentation(item: payload, resolved: resolved, now: now)
    }

    public var selection: PlaceSelection {
        // A saved row is already a durable user-owned record. Copy it as an
        // existing payload so extension fields survive a second itinerary copy;
        // accepting a fresh SDK result remains the Google selection path.
        return .init(reference: .existing, originalItem: payload, sourceSavedID: id)
    }
}

extension PlacePresentation {
    static func googlePlaceID(in item: [String: Any]) -> String? {
        for key in ["googlePlaceId", "placeId", "place_id"] {
            let id = text(item[key] as? String ?? "")
            if (1...1024).contains(id.unicodeScalars.count) { return id }
        }
        return nil
    }

    static func lookupID(in item: [String: Any]) -> String? {
        let draft = PlaceDraft(item: item)
        guard storedName(for: draft).isEmpty || text(draft.loc).isEmpty else { return nil }
        return googlePlaceID(in: item)
    }

    init(item: [String: Any], resolved: [String: ResolvedPlace], now: Date) {
        let draft = PlaceDraft(item: item)
        let storedName = Self.storedName(for: draft)
        let storedAddress = Self.text(draft.loc)
        let googleID = Self.googlePlaceID(in: item)
        let place = googleID.flatMap { id -> ResolvedPlace? in
            guard let detail = resolved[id], detail.placeID == id,
                  (0..<300).contains(now.timeIntervalSince(detail.fetchedAt)) else { return nil }
            return detail
        }
        let mapName = storedName.isEmpty ? Self.text(place?.displayName ?? "") : ""
        let mapAddress = storedAddress.isEmpty ? Self.text(place?.address ?? "") : ""
        if !storedName.isEmpty {
            name = storedName
        } else if !mapName.isEmpty {
            name = mapName
        } else {
            name = googleID == nil && Self.text(draft.name).isEmpty && Self.text(draft.displayName).isEmpty
                ? "이름 없는 장소" : PlaceDraft.mapSelectionName
        }
        address = storedAddress.isEmpty ? mapAddress : storedAddress
        reference = place
    }

    private static func storedName(for draft: PlaceDraft) -> String {
        for field in [draft.displayName, draft.name] {
            let value = text(field)
            if !value.isEmpty && value != PlaceDraft.mapSelectionName { return value }
        }
        return ""
    }

    private static func text(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
