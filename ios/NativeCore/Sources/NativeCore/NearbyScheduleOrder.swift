import Foundation

public struct NearbyScheduleOrder: Identifiable {
    public enum Unavailable: String {
        case tooFewLocations = "위치가 있는 장소가 3곳 이상이면 정렬할 수 있어요."
        case missingStart = "첫 장소의 위치를 확인한 뒤 다시 시도해주세요."
        case alreadyNearby = "이미 가까운 순서로 배치되어 있어요."
    }

    public struct Row {
        public let item: [String: Any]
        public let previousIndex: Int
        public let hasLocation: Bool
        public let isMeal: Bool
        public var isFixed: Bool { TripSchedule.isRouteOrderFixed(item) }
    }

    public let id = UUID()
    public let day: Int
    public let rows: [Row]
    public let beforeMeters, afterMeters: Double
    public let missingCount: Int
    public let restoredTimeSlots: Bool
    public let unavailable: Unavailable?
    private let tripID: String
    private let originalDay, sortedDay: Data

    private struct Stop {
        let item: [String: Any]
        let index: Int
        let point: Coordinate?

        var isFixed: Bool { TripSchedule.isRouteOrderFixed(item) }

        var isMeal: Bool {
            let category = (item["category"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["meal", "food", "식사", "식비"].contains(category) { return true }
            if ItineraryIcon.options.contains(where: { $0.category == category }) { return false }
            return ItineraryIcon.matching(item["emoji"] as? String ?? "").category == "meal"
        }

        var time: String? {
            guard let time = item["time"] as? String, !time.isEmpty, TripSchedule.validTime(time) else { return nil }
            return time
        }
    }

    public init(trip: TripDocument, day: Int, resolved: [String: ResolvedPlace] = [:], now: Date = Date()) throws {
        let items = try TripSchedule.itemsInVisitOrder(in: .day(day), trip: trip)
        let original = trip.days[day - 1]
        let stops = items.enumerated().map {
            Stop(item: $0.element, index: $0.offset, point: TripMapProjection.itineraryCoordinate($0.element, resolved: resolved, now: now))
        }
        let points = stops.compactMap(\.point)
        let unavailable: Unavailable?
        var ordered = stops
        var slots = stops
        var sorted = original
        if points.count < 3 {
            unavailable = .tooFewLocations
        } else if let start = stops.first?.point {
            slots = Self.restoreTimeSlots(stops)
            ordered = Self.arrange(slots, startingAt: start)
            let sortedItems = zip(ordered, slots).map { stop, slot in
                var item = stop.item
                item["time"] = slot.item["time"]
                return item
            }
            unavailable = try Self.encode(sortedItems) == Self.encode(items) ? .alreadyNearby : nil
            sorted["items"] = sortedItems
            sorted["orderMode"] = "distance"
        } else {
            unavailable = .missingStart
        }
        let sortedItems = sorted["items"] as? [[String: Any]] ?? items
        let previewItems = unavailable == nil ? sortedItems : items
        rows = zip(ordered, previewItems).map { stop, item in
            Row(item: item, previousIndex: stop.index, hasLocation: stop.point != nil, isMeal: stop.isMeal)
        }
        self.day = day
        tripID = trip.id
        originalDay = try Self.encode(original)
        sortedDay = try Self.encode(sorted)
        beforeMeters = Self.pathLength(points)
        afterMeters = Self.pathLength(ordered.compactMap(\.point))
        missingCount = stops.count - points.count
        restoredTimeSlots = zip(slots, stops).contains { $0.index != $1.index }
        self.unavailable = unavailable
    }

    public func canUndo(in trip: TripDocument) -> Bool {
        unavailable == nil && isCurrent(in: trip, snapshot: sortedDay)
    }

    func replacement(in trip: TripDocument, undo: Bool) throws -> [String: Any] {
        guard unavailable == nil, isCurrent(in: trip, snapshot: undo ? sortedDay : originalDay),
              let day = try JSONSerialization.jsonObject(with: undo ? originalDay : sortedDay) as? [String: Any] else {
            throw ScheduleError.staleOrder
        }
        return day
    }

    private func isCurrent(in trip: TripDocument, snapshot: Data) -> Bool {
        trip.id == tripID && trip.days.indices.contains(day - 1) && (try? Self.encode(trip.days[day - 1])) == snapshot
    }

    private static func encode(_ json: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: json, options: .sortedKeys)
    }

    private static func restoreTimeSlots(_ stops: [Stop]) -> [Stop] {
        var slots = stops
        let boundaries = stops.indices.dropFirst().filter { stops[$0].isFixed } + [stops.count]
        var start = 1
        // Repair older scrambled hours without moving an appointment or carrying a time across it.
        for boundary in boundaries {
            let timed = stops[start..<boundary].compactMap { stop -> (stop: Stop, time: String)? in
                guard stop.point != nil, let time = stop.time else { return nil }
                return (stop, time)
            }
            let chronological = timed.sorted { $0.time == $1.time ? $0.stop.index < $1.stop.index : $0.time < $1.time }
            for (source, destination) in zip(chronological, timed) { slots[destination.stop.index] = source.stop }
            start = boundary + 1
        }
        return slots
    }

    private static func arrange(_ slots: [Stop], startingAt start: Coordinate) -> [Stop] {
        var ordered = slots
        let boundaries = slots.indices.dropFirst().filter { slots[$0].isFixed || slots[$0].isMeal } + [slots.count]
        var blockStart = 1
        var current = start
        for boundary in boundaries {
            let indices = (blockStart..<boundary).filter { slots[$0].point != nil }
            var candidates = indices.compactMap { index in slots[index].point.map { (stop: slots[index], point: $0) } }
            for index in indices {
                var nearest = 0
                var distance = distanceMeters(current, candidates[0].point)
                for candidate in candidates.indices.dropFirst() {
                    let nextDistance = distanceMeters(current, candidates[candidate].point)
                    if nextDistance < distance - 0.001 {
                        nearest = candidate
                        distance = nextDistance
                    }
                }
                let next = candidates.remove(at: nearest)
                ordered[index] = next.stop
                current = next.point
            }
            if boundary < slots.count, let point = slots[boundary].point { current = point }
            blockStart = boundary + 1
        }
        return ordered
    }

    private static func pathLength(_ points: [Coordinate]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + distanceMeters($1.0, $1.1) }
    }

    private static func distanceMeters(_ from: Coordinate, _ to: Coordinate) -> Double {
        let radians = Double.pi / 180
        let latSine = sin((to.latitude - from.latitude) * radians / 2)
        let lngSine = sin((to.longitude - from.longitude) * radians / 2)
        let haversine = latSine * latSine + cos(from.latitude * radians) * cos(to.latitude * radians) * lngSine * lngSine
        return 6_371_000 * 2 * asin(sqrt(min(1, max(0, haversine))))
    }
}
