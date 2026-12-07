import Foundation

public struct TripLodging: Identifiable {
    public let id: String
    public var name = ""
    public var address = ""
    public var checkIn: String
    public var checkOut: String
    public var checkInTime = ""
    public var checkOutTime = ""
    public var memo = ""
    let original: [String: Any]?

    public init(trip: TripDocument) {
        id = UUID().uuidString
        original = nil
        checkIn = trip.startDate
        checkOut = trip.endDate
    }

    private init(row: [String: Any], id: String) {
        self.id = id
        original = row
        name = row["name"] as? String ?? ""
        address = row["address"] as? String ?? ""
        checkIn = row["checkIn"] as? String ?? ""
        checkOut = row["checkOut"] as? String ?? ""
        checkInTime = row["checkInTime"] as? String ?? ""
        checkOutTime = row["checkOutTime"] as? String ?? ""
        memo = row["memo"] as? String ?? ""
    }

    public static func list(in trip: TripDocument) throws -> [TripLodging] {
        guard let value = trip.raw["lodgings"], !(value is NSNull) else { return [] }
        guard let rows = value as? [[String: Any]] else { throw MemoryError.malformedArray("lodgings") }
        var ids = Set<String>()
        return try rows.map { row in
            guard let id = row["id"] as? String, !id.isEmpty, ids.insert(id).inserted else {
                throw MemoryError.malformedArray("lodgings")
            }
            return TripLodging(row: row, id: id)
        }
    }

    public var validationMessage: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "숙소 이름을 입력해주세요." }
        if name.unicodeScalars.count > 200 || address.unicodeScalars.count > 2000 || memo.unicodeScalars.count > 10000 {
            return "숙소 이름, 주소 또는 메모가 너무 깁니다."
        }
        if TripDate.date(checkIn) == nil || TripDate.date(checkOut) == nil { return "올바른 체크인과 체크아웃 날짜를 입력해주세요." }
        if checkOut < checkIn { return "체크아웃 날짜는 체크인 날짜보다 빠를 수 없습니다." }
        if ![checkInTime, checkOutTime].allSatisfy({ $0.isEmpty || ($0.utf8.count == 5 && TripSchedule.validTime($0)) }) {
            return "시간을 09:30처럼 입력해주세요."
        }
        return nil
    }

    func savedRow() throws -> [String: Any] {
        if let validationMessage { throw LodgingValidationError(errorDescription: validationMessage) }
        var row = original ?? ["id": id]
        let fields = ["name": name, "address": address,
                      "checkIn": checkIn, "checkOut": checkOut, "checkInTime": checkInTime,
                      "checkOutTime": checkOutTime, "memo": memo]
        for (key, value) in fields where original == nil || (original?[key] as? String ?? "") != value {
            row[key] = key == "name" || key == "address" ? value.trimmingCharacters(in: .whitespacesAndNewlines) : value
        }
        if let original, address != (original["address"] as? String ?? "") {
            for key in ["lat", "lng", "placeId", "nativePlaceSource"] { row.removeValue(forKey: key) }
        }
        return row
    }

    public struct DailyStay: Identifiable {
        public let lodging: TripLodging
        public let labels: [String]
        public var id: String { lodging.id }
    }

    public static func daily(in trip: TripDocument, day: Int) -> [DailyStay] {
        guard day > 0, day <= trip.dayCount, let start = TripDate.date(trip.startDate),
              let date = TripDate.calendar.date(byAdding: .day, value: day - 1, to: start),
              let stays = try? list(in: trip) else { return [] }
        let text = TripDate.string(date)
        return stays.compactMap { stay in
            guard stay.checkIn <= text, text <= stay.checkOut,
                  TripDate.date(stay.checkIn) != nil, TripDate.date(stay.checkOut) != nil else { return nil }
            var labels: [String] = []
            if text == stay.checkOut { labels.append("체크아웃") }
            if text == stay.checkIn { labels.append("체크인") }
            if text < stay.checkOut { labels.append("숙박") }
            return DailyStay(lodging: stay, labels: labels)
        }
    }
}

private struct LodgingValidationError: LocalizedError {
    let errorDescription: String?
}
