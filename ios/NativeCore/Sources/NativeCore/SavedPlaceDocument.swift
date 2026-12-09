import Foundation
import CoreFoundation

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

    public static func legacySyncPayload(_ item: [String: Any], userID: String) -> [String: Any]? {
        let whitespace = CharacterSet.whitespacesAndNewlines
        let address = legacyAddress(in: item)
        // Preserve the legacy record key, including the address hash for already imported places.
        var id: String?
        for field in ["id", "placeId", "place_id"] {
            let value: String
            if let text = item[field] as? String { value = text }
            else if let number = item[field] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { value = number.stringValue }
            else { continue }
            if !value.trimmingCharacters(in: whitespace).isEmpty { id = value; break }
        }
        if id == nil {
            id = address.isEmpty ? PlacePresentation.googlePlaceID(in: item) : legacyAddressID(address, userID: userID)
        }
        guard let id, id.unicodeScalars.count <= 200 else { return nil }
        var payload = item
        payload["id"] = id
        if (payload["loc"] as? String ?? "").isEmpty, !address.isEmpty { payload["loc"] = address }
        return payload
    }

    private static func legacyAddress(in item: [String: Any]) -> String {
        ["loc", "location", "formatted_address"].compactMap { item[$0] as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
    }

    public static func legacyGoogleRecoveryPayloads(_ rows: [[String: Any]], userID: String,
                                                    excluding knownIDs: Set<String>) -> [[String: Any]] {
        var excluded = knownIDs
        var candidates: [String: [String: Any]] = [:]
        for row in rows {
            let saved = legacySyncPayload(row, userID: userID)
            // A previously importable row might represent this same place under a different record ID.
            guard row["id"] == nil, row["placeId"] == nil, row["place_id"] == nil, legacyAddress(in: row).isEmpty else {
                excluded.formUnion(PlacePresentation.googlePlaceIDs(in: row))
                if let id = saved?["id"] as? String { excluded.insert(id) }
                continue
            }
            guard let payload = saved, let id = payload["id"] as? String, !excluded.contains(id) else { continue }
            if let previous = candidates[id] {
                let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
                guard let first = try? JSONSerialization.data(withJSONObject: previous, options: options),
                      let next = try? JSONSerialization.data(withJSONObject: payload, options: options),
                      first == next else { excluded.insert(id); continue }
            } else {
                candidates[id] = payload
            }
        }
        return candidates.keys.sorted().compactMap { excluded.contains($0) ? nil : candidates[$0] }
    }

    private static func legacyAddressID(_ address: String, userID: String) -> String? {
        let normalized = address.precomposedStringWithCompatibilityMapping.lowercased()
        guard let bytes = try? JSONSerialization.data(withJSONObject: ["place": normalized, "userID": userID],
                                                      options: [.sortedKeys, .withoutEscapingSlashes]),
              let identity = String(data: bytes, encoding: .utf8) else { return nil }
        var first: UInt32 = 0x811c9dc5
        var second: UInt32 = 0x9e3779b9
        for (index, unit) in identity.utf16.enumerated() {
            first = (first ^ UInt32(unit)) &* 0x01000193
            second = (second ^ (UInt32(unit) &+ UInt32(index))) &* 0x85ebca6b
        }
        return "legacy-" + String(first, radix: 36) + String(second, radix: 36) + String(identity.utf16.count, radix: 36)
    }

    public var selection: PlaceSelection {
        // A saved row is already a durable user-owned record. Copy it as an
        // existing payload so extension fields survive a second itinerary copy;
        // accepting a fresh SDK result remains the Google selection path.
        return .init(reference: .existing, originalItem: payload, sourceSavedID: id)
    }
}

extension PlacePresentation {
    public static func googlePlaceID(in item: [String: Any]) -> String? {
        googlePlaceIDs(in: item).first
    }

    public static func googlePlaceIDs(in item: [String: Any]) -> [String] {
        let fields = item["nativePlaceSource"] as? String == "google"
            ? ["placeId", "googlePlaceId", "place_id"] : ["googlePlaceId", "placeId", "place_id"]
        return fields.compactMap { key in
            let id = text(item[key] as? String ?? "")
            return (1...1024).contains(id.unicodeScalars.count) ? id : nil
        }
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
