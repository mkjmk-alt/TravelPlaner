import Foundation

public struct SavedPlacePresentation {
    public let name: String
    public let address: String
    public let reference: ResolvedPlace?
}

public struct SavedPlaceDocument: Identifiable {
    public let id, sourceKey: String
    public let payload: [String: Any]
    public let createdAt, updatedAt: Double
    public init(id: String, sourceKey: String, payload: [String: Any], createdAt: Double, updatedAt: Double) {
        self.id = id; self.sourceKey = sourceKey; self.payload = payload; self.createdAt = createdAt; self.updatedAt = updatedAt
    }
    public var draft: PlaceDraft { PlaceDraft(item: payload) }

    public var googlePlaceID: String? {
        guard let id = (payload["placeId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              (1...1024).contains(id.unicodeScalars.count) else { return nil }
        return id
    }

    public func presentation(resolved: [String: ResolvedPlace], now: Date = Date()) -> SavedPlacePresentation {
        let reference = googlePlaceID.flatMap { id -> ResolvedPlace? in
            guard let place = resolved[id], place.placeID == id,
                  (0..<300).contains(now.timeIntervalSince(place.fetchedAt)) else { return nil }
            return place
        }
        let draft = self.draft
        let customName = draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let storedName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let mapName = reference?.displayName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let savedAddress = draft.loc.trimmingCharacters(in: .whitespacesAndNewlines)
        let name: String
        if !customName.isEmpty {
            name = customName
        } else if !storedName.isEmpty && storedName != PlaceDraft.mapSelectionName {
            name = storedName
        } else if !mapName.isEmpty {
            name = mapName
        } else {
            name = googlePlaceID == nil && storedName.isEmpty ? "이름 없는 장소" : PlaceDraft.mapSelectionName
        }
        return .init(name: name, address: savedAddress.isEmpty ? reference?.address ?? "" : savedAddress, reference: reference)
    }

    public var selection: PlaceSelection {
        // A saved row is already a durable user-owned record. Copy it as an
        // existing payload so extension fields survive a second itinerary copy;
        // accepting a fresh SDK result remains the Google selection path.
        return .init(reference: .existing, originalItem: payload, sourceSavedID: id)
    }
}
