import Foundation

public struct ShareReceipt: Codable {
    public let id: UUID
    public let managementToken: String
}

public struct SharedItinerary {
    public let name: String
    public let country: String
    public let dates: String
    public let days: [[PlaceDraft]]
    public let reserve: [PlaceDraft]

    public let id: UUID
    fileprivate let updatedAt: String?
    fileprivate let document: TripDocument
    public var canEdit: Bool { document.raw["shareMode"] as? String != "readOnly" && updatedAt != nil && !days.isEmpty }

    public var placeReferenceIDs: [String] {
        let sections = days.indices.map { ScheduleSection.day($0 + 1) } + [.reserve]
        let ids = sections.flatMap { items(in: $0).compactMap(PlacePresentation.lookupID(in:)) }
        return Set(ids).sorted()
    }

    public func placePresentations(in section: ScheduleSection, resolved: [String: ResolvedPlace],
                                   now: Date = Date()) -> [PlacePresentation] {
        items(in: section).map { PlacePresentation(item: $0, resolved: resolved, now: now) }
    }

    private func items(in section: ScheduleSection) -> [[String: Any]] {
        (try? TripSchedule.items(in: section, trip: document)) ?? []
    }

    public func itemKeys(in section: ScheduleSection) -> [ItemKey?] {
        items(in: section).map {
            $0["id"].flatMap { try? ItemKey(json: $0) }
        }
    }

    fileprivate init(id: UUID, updatedAt: String?, raw: [String: Any]) throws {
        self.id = id
        self.updatedAt = updatedAt
        self.document = TripDocument(raw: raw)
        guard let name = raw["name"] as? String, !name.isEmpty,
              let days = raw["itinerary"] as? [[String: Any]] else { throw ShareAPIError.invalidResponse }
        self.name = name
        country = raw["country"] as? String ?? ""
        dates = [raw["startDate"], raw["endDate"]].compactMap { $0 as? String }.joined(separator: " – ")
        self.days = try days.map { day in
            guard let items = day["items"] as? [[String: Any]] else { throw ShareAPIError.invalidResponse }
            return items.map(PlaceDraft.init(item:))
        }
        reserve = (raw["reserveItems"] as? [[String: Any]] ?? []).map(PlaceDraft.init(item:))
    }
}

public enum ShareAPIError: LocalizedError {
    case invalidCode, invalidResponse, configuration, localOnly, readOnly, rejected(Int, String)
    public var errorDescription: String? {
        switch self {
        case .invalidCode: return "TripPlot 공유 링크 또는 공유 코드를 확인해주세요."
        case .invalidResponse: return "서버의 확인 응답을 읽을 수 없습니다."
        case .configuration: return "공유 서버 주소를 확인할 수 없습니다."
        case .localOnly: return "로컬 전용 여행은 공유할 수 없습니다."
        case .readOnly: return "읽기 전용 일정은 수정할 수 없어요."
        case .rejected(_, let message): return message
        }
    }
}

private final class ShareRedirectPolicy: NSObject, URLSessionTaskDelegate {
    static let shared = ShareRedirectPolicy()
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public struct SharedTripAPI {
    private let origin: URL
    private let session: URLSession

    public init(baseURL: URL?, session: URLSession = URLSession(configuration: .ephemeral)) throws {
        guard let baseURL, var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              components.scheme == "https", components.host != nil, components.user == nil,
              components.password == nil else { throw ShareAPIError.configuration }
        components.path = "/"
        components.query = nil
        components.fragment = nil
        guard let origin = components.url else { throw ShareAPIError.configuration }
        self.origin = origin
        self.session = session
    }

    public func publicLink(_ id: UUID) -> URL {
        origin.appending(queryItems: [URLQueryItem(name: "share", value: id.uuidString.lowercased())])
    }

    public func code(_ input: String) throws -> UUID {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: text) { return id }
        guard let url = URLComponents(string: text), url.scheme == origin.scheme,
              url.host?.lowercased() == origin.host?.lowercased(), (url.port ?? 443) == (origin.port ?? 443),
              url.user == nil, url.password == nil,
              let value = url.queryItems?.first(where: { $0.name == "share" })?.value,
              let id = UUID(uuidString: value) else { throw ShareAPIError.invalidCode }
        return id
    }

    // Older servers sent whole trips. Only round-trip scalar schedule extensions
    // from an already shared record, never local notes, attachments or account state.
    private static func cleanSharedRecord(_ raw: [String: Any]) -> [String: Any] {
        // Older web and native records used different URL/Url spellings.
        let privateKeys = Set([
            "memo", "notes", "note", "desc", "menuURL", "photo", "photoURL", "addressMemo", "expenses", "checklist",
            "reservation", "reservationURL", "reservationNumber", "reservationAttachments", "imageDataURL", "imageFileName",
            "journalEntries", "budgetSettings", "travelDetails", "settlementParticipants", "lodgings",
            "flights", "attachments", "localOnly", "sharedId", "sharedManagementToken", "sharedSourceTripID", "sharedDraft"
        ].map { $0.lowercased() })
        func values(_ value: [String: Any]) -> [String: Any] {
            value.filter { !privateKeys.contains($0.key.lowercased()) && ($0.value is String || $0.value is NSNumber) }
        }
        func items(_ value: Any?) -> [[String: Any]]? {
            (value as? [[String: Any]])?.map(values)
        }
        var clean = values(raw)
        if TripBackup.containsLinkID(raw) { clean.removeValue(forKey: "id") }
        clean["itinerary"] = (raw["itinerary"] as? [[String: Any]])?.map { day in
            var plan = values(day)
            plan["items"] = items(day["items"])
            return plan
        }
        clean["reserveItems"] = items(raw["reserveItems"])
        return clean
    }

    public func create(_ trip: TripDocument, accessToken: String?, collaborative: Bool = false) async throws -> ShareReceipt {
        guard trip.raw["localOnly"] as? Bool != true else { throw ShareAPIError.localOnly }
        let itemFields = Set(["id", "name", "displayName", "time", "loc", "lat", "lng", "placeId", "googlePlaceId", "place_id", "emoji", "category", "routeOrderFixed"])
        func places(_ value: Any?) -> [[String: Any]] {
            (value as? [[String: Any]] ?? []).map { item in
                item.filter { itemFields.contains($0.key) && ($0.value is String || $0.value is NSNumber) }
            }
        }
        var snapshot = TripBackup.unlinkedFields(trip).filter {
            ["id", "name", "country", "startDate", "createdAt", "updatedAt"].contains($0.key)
                && ($0.value is String || $0.value is NSNumber)
        }
        snapshot["endDate"] = trip.endDate
        snapshot["shareMode"] = collaborative ? "collaborative" : "readOnly"
        snapshot["itinerary"] = trip.days.enumerated().map { ["day": $0.offset + 1, "items": places($0.element["items"])] }
        snapshot["reserveItems"] = places(trip.raw["reserveItems"])
        let result = try await request("shared-trips", method: "POST", accessToken: accessToken, body: ["trip_data": snapshot])
        guard let row = result["trip"] as? [String: Any], let rawID = row["id"] as? String,
              let id = UUID(uuidString: rawID), let token = result["management_token"] as? String,
              !token.isEmpty else { throw ShareAPIError.invalidResponse }
        return ShareReceipt(id: id, managementToken: token)
    }

    public func open(_ id: UUID) async throws -> SharedItinerary {
        let result = try await request("shared-trips", method: "GET", id: id)
        return try itinerary(result, matching: id)
    }

    public func apply(_ change: ScheduleChange, to shared: SharedItinerary) async throws -> SharedItinerary {
        guard shared.canEdit, let updatedAt = shared.updatedAt else { throw ShareAPIError.readOnly }
        let original = shared.document.raw
        var schedule = original
        // Older links may have a schedule but omit the trip header needed by TripSchedule.
        // Supply defaults for validation while keeping the original header on the server.
        if (try? TripDocument(data: JSONSerialization.data(withJSONObject: original))) == nil {
            let dayCount = shared.days.count
            guard (1...100).contains(dayCount), let start = TripDate.date("2000-01-01"),
                  let end = TripDate.calendar.date(byAdding: .day, value: dayCount - 1, to: start) else {
                throw ShareAPIError.invalidResponse
            }
            schedule["id"] = shared.id.uuidString
            schedule["name"] = shared.name
            schedule["country"] = shared.country
            schedule["startDate"] = TripDate.string(start)
            schedule["endDate"] = TripDate.string(end)
            schedule["createdAt"] = 0
            schedule["updatedAt"] = 0
            schedule["itinerary"] = shared.document.days.enumerated().map { index, day in
                day.merging(["day": index + 1]) { _, normalized in normalized }
            }
        }
        let updated = try TripSchedule.apply(change, to: TripDocument(raw: schedule))
        var next = original
        next["itinerary"] = updated.raw["itinerary"]
        next["reserveItems"] = updated.raw["reserveItems"]
        next["updatedAt"] = updated.raw["updatedAt"]
        next = Self.cleanSharedRecord(next)
        let result = try await request(
            "shared-trips", method: "PATCH", id: shared.id,
            body: ["trip_data": next, "expected_updated_at": updatedAt]
        )
        return try itinerary(result, matching: shared.id)
    }

    private func itinerary(_ result: [String: Any], matching id: UUID) throws -> SharedItinerary {
        guard let row = result["trip"] as? [String: Any], let rawID = row["id"] as? String,
              UUID(uuidString: rawID) == id, let trip = row["trip_data"] as? [String: Any] else {
            throw ShareAPIError.invalidResponse
        }
        return try SharedItinerary(id: id, updatedAt: row["updated_at"] as? String, raw: Self.cleanSharedRecord(trip))
    }

    public func revoke(_ receipt: ShareReceipt) async throws {
        do {
            let result = try await request("shared-trips", method: "DELETE", id: receipt.id, managementToken: receipt.managementToken)
            guard result["deleted"] as? Bool == true, let rawID = result["id"] as? String,
                  UUID(uuidString: rawID) == receipt.id else { throw ShareAPIError.invalidResponse }
        } catch ShareAPIError.rejected(404, _) {
            // A prior revoke may have succeeded before the response reached this device.
            return
        }
    }

    public func deleteAccount(accessToken: String) async throws {
        guard !accessToken.isEmpty else { throw ShareAPIError.invalidResponse }
        let result = try await request("account", method: "DELETE", accessToken: accessToken)
        guard (result["deleted"] as? NSNumber).map({ CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue }) == true
        else { throw ShareAPIError.invalidResponse }
    }

    private func request(_ path: String, method: String, id: UUID? = nil, accessToken: String? = nil,
                         managementToken: String? = nil, body: [String: Any]? = nil) async throws -> [String: Any] {
        var url = origin.appendingPathComponent("api").appendingPathComponent(path)
        if let id { url.append(queryItems: [URLQueryItem(name: "id", value: id.uuidString.lowercased())]) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        if let accessToken { request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization") }
        if let managementToken { request.setValue(managementToken, forHTTPHeaderField: "x-travelplaner-management-token") }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request, delegate: ShareRedirectPolicy.shared)
        guard let response = response as? HTTPURLResponse else { throw ShareAPIError.invalidResponse }
        let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard (200..<300).contains(response.statusCode) else {
            let message = (result?["error"] as? [String: Any])?["message"] as? String
            throw ShareAPIError.rejected(response.statusCode, message ?? "요청을 완료하지 못했습니다. (\(response.statusCode))")
        }
        guard let result else { throw ShareAPIError.invalidResponse }
        return result
    }
}
