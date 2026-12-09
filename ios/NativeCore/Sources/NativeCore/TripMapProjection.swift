import Foundation

public struct MapMarker: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable { case saved, reserve, day(Int), search }
    public let key: String
    public var id: String { key }
    public let coordinate: Coordinate
    public let label: String
    public let kind: Kind
    public let tripID: String?
    public let itemKey: ItemKey?
    public let favoriteID: String?
}
public struct MapRoute: Equatable {
    public let day: Int
    public let markers: [MapMarker]

    public var legs: [MapRouteLeg] {
        zip(markers, markers.dropFirst()).compactMap { origin, destination in
            guard origin.coordinate != destination.coordinate else { return nil }
            return MapRouteLeg(origin: origin, destination: destination)
        }
    }
}

public struct MapRouteLeg: Equatable, Sendable {
    public let origin: MapMarker
    public let destination: MapMarker

    public func enters(_ item: ItemKey?) -> Bool {
        guard let item else { return false }
        return destination.itemKey == item
    }
}

public struct MapProjection: Equatable {
    public let markers: [MapMarker]
    public let unlocatedItemCount: Int
    public let routes: [MapRoute]

    public static func searchResults(_ places: [ResolvedPlace]) -> MapProjection {
        var seen = Set<String>()
        let markers = places.compactMap { place -> MapMarker? in
            guard seen.insert(place.placeID).inserted else { return nil }
            return MapMarker(key: place.placeID, coordinate: place.coordinate, label: place.displayName,
                             kind: .search, tripID: nil, itemKey: nil, favoriteID: nil)
        }
        return MapProjection(markers: markers, unlocatedItemCount: 0, routes: [])
    }
}
public enum TripMapProjection {
    public static func homePreviewDay(for trip: TripDocument, today: String) -> Int? {
        guard let date = TripDate.date(today), let start = TripDate.date(trip.startDate),
              today <= trip.endDate else { return nil }
        let elapsed = TripDate.calendar.dateComponents([.day], from: start, to: date).day ?? 0
        return min(trip.dayCount, max(1, elapsed + 1))
    }

    private static func allSections(in trip: TripDocument) -> [ScheduleSection] {
        [.reserve] + trip.days.indices.map { .day($0 + 1) }
    }

    public static func googlePlaceIDs(trip: TripDocument?, saved: [SavedPlaceDocument],
                                      sections: [ScheduleSection]? = nil, inVisitOrder: Bool = false) -> [String] {
        var items = saved.map(\.payload)
        if let trip {
            for section in sections ?? allSections(in: trip) {
                let rows = inVisitOrder
                    ? try? TripSchedule.itemsInVisitOrder(in: section, trip: trip)
                    : try? TripSchedule.items(in: section, trip: trip)
                items += rows ?? []
            }
        }
        var seen = Set<String>()
        let ids = items.compactMap { item -> String? in
            guard item["nativePlaceSource"] as? String == "google" || Coordinate.from(item: item) == nil,
                  let id = PlacePresentation.googlePlaceID(in: item), seen.insert(id).inserted else { return nil }
            return id
        }
        return inVisitOrder ? ids : ids.sorted()
    }
    public static func make(trip: TripDocument?, saved: [SavedPlaceDocument], resolved: [String: ResolvedPlace],
                            sections: [ScheduleSection]? = nil, now: Date = Date()) -> MapProjection {
        var markers = [MapMarker](), routes = [MapRoute](), missing = 0, seen = Set<String>()
        func key(_ parts: [String]) -> String {
            // Encoding a tuple avoids collisions even when IDs contain separators.
            String(data: try! JSONSerialization.data(withJSONObject: parts, options: [.withoutEscapingSlashes]), encoding: .utf8)!
        }
        if let trip {
            for section in sections ?? allSections(in: trip) {
                let distanceOrdered = TripSchedule.usesDistanceOrder(in: section, trip: trip)
                var segment = [MapMarker]()
                func flush() {
                    if section.token > 0 && segment.count > 1 { routes.append(.init(day: section.token, markers: segment)) }
                    segment.removeAll()
                }
                for item in (try? TripSchedule.itemsInVisitOrder(in: section, trip: trip)) ?? [] {
                    let point = distanceOrdered
                        ? itineraryCoordinate(item, resolved: resolved, now: now)
                        : coordinate(item, resolved: resolved, now: now)
                    guard let rawID = item["id"], let id = try? ItemKey(json: rawID),
                          let point else { missing += 1; flush(); continue }
                    let markerKey = key(["trip", trip.id, id.token])
                    guard seen.insert(markerKey).inserted else { missing += 1; flush(); continue }
                    let marker = MapMarker(key: markerKey, coordinate: point, label: placeLabel(item, resolved: resolved, now: now), kind: section.token == 0 ? .reserve : .day(section.token), tripID: trip.id, itemKey: id, favoriteID: nil)
                    markers.append(marker); segment.append(marker)
                }
                flush()
            }
        }
        for row in saved {
            guard let point = coordinate(row.payload, resolved: resolved, now: now) else { missing += 1; continue }
            let markerKey = key(["saved",row.id])
            guard seen.insert(markerKey).inserted else { missing += 1; continue }
            markers.append(.init(key: markerKey, coordinate: point, label: row.presentation(resolved: resolved, now: now).name, kind: .saved, tripID: nil, itemKey: nil, favoriteID: row.id))
        }
        return .init(markers: markers, unlocatedItemCount: missing, routes: routes)
    }

    private static func coordinate(_ item: [String: Any], resolved: [String: ResolvedPlace], now: Date) -> Coordinate? {
        if item["nativePlaceSource"] as? String != "google", let point = Coordinate.from(item: item) {
            return point
        }
        guard let id = PlacePresentation.googlePlaceID(in: item), let found = resolved[id], found.placeID == id,
              (0..<300).contains(now.timeIntervalSince(found.fetchedAt)) else { return nil }
        return found.coordinate
    }

    static func itineraryCoordinate(_ item: [String: Any], resolved: [String: ResolvedPlace], now: Date) -> Coordinate? {
        // Older web itineraries may contain coordinates stored as strings.
        coordinate(Coordinate.normalizingLegacyFields(in: item), resolved: resolved, now: now)
    }
    public static func placeLabel(_ item: [String: Any], resolved: [String: ResolvedPlace], now: Date = Date()) -> String {
        let display = item["displayName"] as? String ?? ""
        if !display.isEmpty { return display }
        let name = item["name"] as? String ?? "이름 없는 장소"
        if name == PlaceDraft.mapSelectionName,
           let id = PlacePresentation.googlePlaceID(in: item), let place = resolved[id], place.placeID == id,
           !place.displayName.isEmpty, (0..<300).contains(now.timeIntervalSince(place.fetchedAt)) {
            return place.displayName
        }
        return name
    }
}
public struct MapBounds: Equatable {
    public let south, north, west, east, longitudeSpan: Double
    public static func fit(_ coordinates: [Coordinate]) -> MapBounds? {
        guard !coordinates.isEmpty else { return nil }
        let sorted = coordinates.map { $0.longitude < 0 ? $0.longitude + 360 : $0.longitude }.sorted()
        var gap = -1.0, index = 0
        for i in sorted.indices {
            let next = i + 1 < sorted.count ? sorted[i + 1] : sorted[0] + 360
            if next - sorted[i] > gap { gap = next - sorted[i]; index = i }
        }
        func signed(_ value: Double) -> Double { value > 180 ? value - 360 : value }
        return .init(south: coordinates.map(\.latitude).min()!, north: coordinates.map(\.latitude).max()!,
                     west: signed(sorted[(index + 1) % sorted.count]), east: signed(sorted[index]), longitudeSpan: 360 - gap)
    }
}
