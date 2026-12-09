import Foundation
import CoreFoundation

public enum ScheduleSection: Hashable {
    case reserve, day(Int)
    public var token: Int { if case .day(let number) = self { return number }; return 0 }
    public var title: String { token == 0 ? "예비 목록" : "\(token)일차" }
}

public enum ItemKey: Hashable, Sendable {
    case string(String), integer(Int64)
    public init(json: Any) throws {
        if let value = json as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self = .string(value)
        } else if let value = json as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                  value.doubleValue.isFinite, abs(value.doubleValue) <= 9007199254740991,
                  value.doubleValue.rounded() == value.doubleValue {
            self = .integer(value.int64Value)
        } else { throw ScheduleError.invalidID }
    }
    public var token: String {
        switch self { case .string(let value): return "s:\(value)"; case .integer(let value): return "n:\(value)" }
    }
}

public struct ItineraryIcon: Identifiable {
    public let id, category, label: String

    public static let options: [Self] = [
        .init(id: "📍", category: "other", label: "기타"),
        .init(id: "✈️", category: "flight", label: "항공"),
        .init(id: "🏨", category: "lodging", label: "숙박"),
        .init(id: "🍽️", category: "meal", label: "식사"),
        .init(id: "☕", category: "cafe", label: "카페"),
        .init(id: "🏖️", category: "sightseeing", label: "관광"),
        .init(id: "🛍️", category: "shopping", label: "쇼핑"),
        .init(id: "🚗", category: "transport", label: "교통"),
        .init(id: "🎫", category: "activity", label: "액티비티"),
        .init(id: "📸", category: "sightseeing", label: "관광"),
        .init(id: "🌅", category: "sightseeing", label: "관광"),
        .init(id: "🏛️", category: "sightseeing", label: "관광"),
        .init(id: "🎉", category: "event", label: "행사"),
        .init(id: "🧳", category: "other", label: "기타")
    ]

    public static func matching(_ emoji: String) -> Self {
        let normalized = emoji.replacingOccurrences(of: "\u{FE0F}", with: "")
        return options.first { $0.id.replacingOccurrences(of: "\u{FE0F}", with: "") == normalized } ?? options[0]
    }
}

public struct PlaceDraft: Equatable {
    public static let mapSelectionName = "지도에서 선택한 장소"
    public var name, displayName, loc, time, memo, emoji: String
    public var category: String?
    public var menuURL: String?
    public init(name: String = "", displayName: String = "", loc: String = "", time: String = "", memo: String = "", emoji: String = "📍", category: String? = nil, menuURL: String? = nil) {
        self.name = name; self.displayName = displayName; self.loc = loc; self.time = time; self.memo = memo; self.emoji = emoji
        self.category = category
        self.menuURL = menuURL
    }
    public init(item: [String: Any]) {
        self.init(name: item["name"] as? String ?? "", displayName: item["displayName"] as? String ?? "",
                  loc: item["loc"] as? String ?? "", time: item["time"] as? String ?? "",
                  memo: item["memo"] as? String ?? "", emoji: item["emoji"] as? String ?? "📍",
                  category: item["category"] as? String, menuURL: item["menuURL"] as? String)
    }
    var fields: [String: String] {
        var values = ["name": name, "displayName": displayName, "loc": loc, "time": time, "memo": memo, "emoji": emoji]
        values["category"] = category
        values["menuURL"] = menuURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        return values
    }
    public func hasValidName(whenEditing original: PlaceDraft? = nil) -> Bool {
        if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        guard let original, original.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !original.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func validate(original: [String: Any] = [:]) throws {
        guard hasValidName(whenEditing: PlaceDraft(item: original)) else { throw ScheduleError.emptyName }
        guard TripSchedule.validTime(time) else { throw ScheduleError.invalidTime }
        for (key, limit) in [("name", 200), ("displayName", 200), ("loc", 2000), ("memo", 10000)] {
            let value = fields[key]!
            if value != original[key] as? String && value.unicodeScalars.count > limit { throw ScheduleError.tooLong(key, limit) }
        }
        if let link = fields["menuURL"], !link.isEmpty, link != original["menuURL"] as? String,
           Self.webURL(link) == nil {
            throw ScheduleError.invalidMenuURL
        }
    }

    public static func webURL(_ value: String?) -> URL? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), text.utf8.count <= 2048,
              let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              ["https", "http"].contains(scheme), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}

public enum ScheduleChange {
    case add(section: ScheduleSection, id: String, draft: PlaceDraft)
    case addPlace(section: ScheduleSection, id: String, draft: PlaceDraft, selection: PlaceSelection)
    case edit(section: ScheduleSection, key: ItemKey, draft: PlaceDraft, destination: ScheduleSection? = nil)
    case move(section: ScheduleSection, key: ItemKey, to: ScheduleSection)
    case shift(section: ScheduleSection, key: ItemKey, offset: Int)
    case remove(section: ScheduleSection, key: ItemKey)
    case sortByTime(section: ScheduleSection)
    case setRouteOrderFixed(section: ScheduleSection, key: ItemKey, fixed: Bool)
    case applyNearbyOrder(NearbyScheduleOrder)
    case undoNearbyOrder(NearbyScheduleOrder)
    var section: ScheduleSection {
        switch self {
        case .add(let section, _, _), .addPlace(let section, _, _, _), .edit(let section, _, _, _), .move(let section, _, _), .shift(let section, _, _),
             .remove(let section, _), .sortByTime(let section), .setRouteOrderFixed(let section, _, _): return section
        case .applyNearbyOrder(let order), .undoNearbyOrder(let order): return .day(order.day)
        }
    }
}

public enum TripSchedule {
    static let routeOrderFixedField = "routeOrderFixed"

    public static func isRouteOrderFixed(_ item: [String: Any]) -> Bool {
        guard let value = item[routeOrderFixedField] as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return false }
        return value.boolValue
    }

    public static func validTime(_ time: String) -> Bool {
        time.isEmpty || time.range(of: "^(?:[01][0-9]|2[0-3]):[0-5][0-9]$", options: .regularExpression) != nil
    }
    public static func items(in section: ScheduleSection, trip: TripDocument) throws -> [[String: Any]] {
        switch section {
        case .reserve:
            if trip.raw["reserveItems"] == nil { return [] }
            guard let items = trip.raw["reserveItems"] as? [[String: Any]] else { throw TripError.invalidDocument }
            return items
        case .day(let number):
            guard number > 0, number <= trip.days.count, let items = trip.days[number - 1]["items"] as? [[String: Any]] else { throw ScheduleError.missingSection }
            return items
        }
    }
    public static func chronologicalItems(_ items: [[String: Any]]) -> [[String: Any]] {
        items.enumerated().sorted { lhs, rhs in
            let left = lhs.element["time"] as? String ?? ""
            let right = rhs.element["time"] as? String ?? ""
            let leftIsTimed = validTime(left) && !left.isEmpty
            let rightIsTimed = validTime(right) && !right.isEmpty
            if leftIsTimed != rightIsTimed { return leftIsTimed }
            if leftIsTimed && left != right { return left < right }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
    public static func itemsInVisitOrder(in section: ScheduleSection, trip: TripDocument) throws -> [[String: Any]] {
        ordered(try items(in: section, trip: trip), in: section, trip: trip)
    }

    public static func chronologicalItems(in section: ScheduleSection, trip: TripDocument) throws -> [[String: Any]] {
        chronologicalItems(try items(in: section, trip: trip))
    }

    public static func usesDistanceOrder(in section: ScheduleSection, trip: TripDocument) -> Bool {
        guard case .day(let number) = section, number > 0, number <= trip.dayCount else { return false }
        return trip.days[number - 1]["orderMode"] as? String == "distance"
    }

    private static func ordered(_ items: [[String: Any]], in section: ScheduleSection, trip: TripDocument) -> [[String: Any]] {
        usesDistanceOrder(in: section, trip: trip) ? items : chronologicalItems(items)
    }

    public static func apply(_ change: ScheduleChange, to trip: TripDocument) throws -> TripDocument {
        var allKeys = Set<ItemKey>()
        for section in [.reserve] + (1...trip.dayCount).map(ScheduleSection.day) {
            for item in try items(in: section, trip: trip) {
                guard let id = item["id"] else { throw ScheduleError.invalidID }
                guard try allKeys.insert(ItemKey(json: id)).inserted else { throw ScheduleError.duplicateID }
            }
        }
        var raw = trip.raw
        var list = try items(in: change.section, trip: trip)
        func index(_ key: ItemKey) throws -> Int {
            let matches = try list.indices.filter { try ItemKey(json: list[$0]["id"]!) == key }
            guard matches.count == 1 else { throw ScheduleError.missingItem }
            return matches[0]
        }
        func set(_ items: [[String: Any]], _ section: ScheduleSection, clearDistanceOrder: Bool = false) {
            if case .reserve = section { raw["reserveItems"] = items }
            else {
                var days = raw["itinerary"] as! [[String: Any]]
                if clearDistanceOrder { days[section.token - 1].removeValue(forKey: "orderMode") }
                days[section.token - 1]["items"] = items
                raw["itinerary"] = days
            }
        }
        func setInVisitOrder(_ items: [[String: Any]], _ section: ScheduleSection, useTimeOrder: Bool = false) {
            guard useTimeOrder else {
                set(ordered(items, in: section, trip: trip), section)
                return
            }
            let sorted = chronologicalItems(items)
            let leavingDistanceOrder = usesDistanceOrder(in: section, trip: trip)
            // Keep legacy map points visible when leaving the distance-ordered projection.
            let saved = leavingDistanceOrder ? sorted.map(Coordinate.normalizingLegacyFields) : sorted
            set(saved, section, clearDistanceOrder: leavingDistanceOrder)
        }
        switch change {
        case .addPlace(_, let id, let draft, let selection):
            let payload = try selection.durablePayload(id: id, draft: draft)
            if allKeys.contains(.string(id)) {
                guard let existing = list.first(where: { $0["id"] as? String == id }),
                      try JSONSerialization.data(withJSONObject: existing, options: [.sortedKeys]) == JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { throw PlaceError.conflictingOperation }
                return trip
            }
            list.append(payload)
        case .add(_, let id, let draft):
            guard UUID(uuidString: id) != nil, !allKeys.contains(.string(id)) else { throw ScheduleError.invalidID }
            try draft.validate()
            list.append(draft.fields.merging(["id": id]) { _, new in new })
        case .edit(_, let key, let draft, let destination):
            let i = try index(key); try draft.validate(original: list[i])
            let timeChanged = (list[i]["time"] as? String ?? "") != draft.time
            let iconChanged = (list[i]["emoji"] as? String ?? "📍") != draft.emoji
            let originalName = list[i]["name"] as? String ?? ""
            for (field, value) in draft.fields where field != "name" || value != originalName {
                list[i][field] = value
            }
            if iconChanged { list[i]["category"] = ItineraryIcon.matching(draft.emoji).category }
            if let destination, change.section != destination {
                var target = try items(in: destination, trip: trip)
                target.append(list.remove(at: i))
                setInVisitOrder(target, destination, useTimeOrder: timeChanged)
                setInVisitOrder(list, change.section)
            } else {
                setInVisitOrder(list, change.section, useTimeOrder: timeChanged)
            }
        case .move(_, let key, let destination):
            let i = try index(key)
            if change.section == destination { return trip }
            var target = try items(in: destination, trip: trip)
            target.append(list.remove(at: i)); setInVisitOrder(target, destination)
        case .shift(_, let key, let offset):
            guard offset == -1 || offset == 1 else { throw ScheduleError.invalidShift }
            let i = try index(key); let next = i + offset
            guard list.indices.contains(next) else { return trip }
            list.swapAt(i, next)
        case .remove(_, let key): list.remove(at: try index(key))
        case .setRouteOrderFixed(let section, let key, let fixed):
            guard case .day = section else { throw ScheduleError.missingSection }
            let position = try index(key)
            list[position][routeOrderFixedField] = fixed ? true : nil
        case .sortByTime:
            setInVisitOrder(list, change.section, useTimeOrder: true)
        case .applyNearbyOrder(let order):
            var days = trip.days
            days[order.day - 1] = try order.replacement(in: trip, undo: false)
            raw["itinerary"] = days
        case .undoNearbyOrder(let order):
            var days = trip.days
            days[order.day - 1] = try order.replacement(in: trip, undo: true)
            raw["itinerary"] = days
        }
        switch change {
        case .edit, .sortByTime, .applyNearbyOrder, .undoNearbyOrder: break
        case .shift, .setRouteOrderFixed: set(list, change.section)
        default: setInVisitOrder(list, change.section)
        }
        let next = try JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys])
        if next == (try trip.encoded()) { return trip }
        raw["updatedAt"] = max(floor(Date().timeIntervalSince1970 * 1000), trip.updatedAt + 1)
        return try TripDocument(data: JSONSerialization.data(withJSONObject: raw))
    }
}

public enum ScheduleError: LocalizedError {
    case invalidID, duplicateID, missingSection, missingItem, emptyName, invalidTime, invalidMenuURL, invalidShift, staleOrder, tooLong(String, Int)
    public var errorDescription: String? {
        switch self {
        case .invalidID, .duplicateID: return "장소 식별자가 잘못되었거나 중복되었습니다. 원본을 변경하지 않았습니다."
        case .missingSection, .missingItem: return "일정이 변경되었습니다. 화면을 다시 확인해주세요."
        case .emptyName: return "장소 이름을 입력해주세요."
        case .invalidTime: return "시간은 09:30처럼 입력하거나 비워주세요."
        case .invalidMenuURL: return "메뉴 링크를 https:// 또는 http://로 시작하는 주소로 입력해주세요."
        case .invalidShift: return "한 칸씩 위아래로 이동할 수 있습니다."
        case .staleOrder: return "일정이 변경됐어요. 최신 일정에서 다시 정렬해주세요."
        case .tooLong(let field, let count): return "\(field) 입력은 최대 \(count)자까지 가능합니다. 기존 긴 내용은 그대로 보관할 수 있습니다."
        }
    }
}
