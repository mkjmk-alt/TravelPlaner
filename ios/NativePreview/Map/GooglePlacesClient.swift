import Foundation
import CoreLocation
import GoogleMaps
import GooglePlaces
import NativeCore

struct GooglePlaceDetails {
    enum BusinessStatus {
        case operational, temporarilyClosed, permanentlyClosed, unknown
    }

    let name, address: String
    let phone: String?
    let website: URL?
    let priceLevel: String?
    let status: BusinessStatus
    let regularHours, currentHours: [String]
    let hasExceptionalHours: Bool
    let visitHours: PlaceVisitHours?
    let attribution: AttributedString?
}

@MainActor final class GooglePlacesClient: PlacesClient {
    private let client=GMSPlacesClient.shared()
    private var sessionID:UUID?
    private var token:GMSAutocompleteSessionToken?
    private func session(_ id:UUID?) -> GMSAutocompleteSessionToken? {
        guard let id else { return nil }
        if sessionID != id { sessionID=id; token=GMSAutocompleteSessionToken() }
        return token
    }
    func endSession() { token=nil; sessionID=nil }
    func autocomplete(query:String,sessionID:UUID) async throws -> [PlacePrediction] {
        let request=GMSAutocompleteRequest(query:query); request.sessionToken=session(sessionID)
        return try await NativeCallback.perform { finish in
            client.fetchAutocompleteSuggestions(from:request) { values,error in
                if let error { finish(.failure(error)); return }
                finish(.success((values ?? []).compactMap { result in
                    guard let place=result.placeSuggestion else { return nil }
                    return PlacePrediction(placeID:place.placeID,text:place.attributedFullText.string,attribution:[])
                }))
            }
        }
    }
    func details(placeID:String,sessionID:UUID?) async throws -> ResolvedPlace {
        let fields: [GMSPlaceProperty] = [.placeID, .name, .formattedAddress, .coordinate, .addressComponents]
        let request=GMSFetchPlaceRequest(placeID:placeID,placeProperties:fields.map(\.rawValue),sessionToken:session(sessionID))
        return try await NativeCallback.perform { finish in
            client.fetchPlace(with:request) { place,error in
                if let error { finish(.failure(error)); return }
                guard let place else { finish(.failure(PlaceError.invalidReference)); return }
                do {
                    let coordinate=try Coordinate(latitude:place.coordinate.latitude,longitude:place.coordinate.longitude)
                    finish(.success(ResolvedPlace(
                        placeID: place.placeID ?? placeID, coordinate: coordinate,
                        displayName: place.name ?? "", address: place.formattedAddress ?? "",
                        attribution: place.attributions.map { [$0.string] } ?? [], fetchedAt: Date(),
                        area: Self.area(from: place.addressComponents ?? [])
                    )))
                } catch { finish(.failure(error)) }
            }
        }
    }

    static func businessDetails(placeID: String) async throws -> GooglePlaceDetails {
        guard MapConfiguration.configure() else { throw PlaceError.invalidReference }
        let fields: [GMSPlaceProperty] = [
            .placeID, .name, .formattedAddress, .businessStatus, .timeZone, .utcOffsetMinutes,
            .openingHours, .currentOpeningHours, .phoneNumber, .website, .priceLevel
        ]
        // A standalone, on-demand Details request uses the Enterprise field mask.
        let request = GMSFetchPlaceRequest(placeID: placeID, placeProperties: fields.map(\.rawValue), sessionToken: nil)
        return try await NativeCallback.perform { finish in
            GMSPlacesClient.shared().fetchPlace(with: request) { place, error in
                if let error { finish(.failure(error)); return }
                guard let place, place.placeID == placeID else {
                    finish(.failure(PlaceError.invalidReference))
                    return
                }
                let status: GooglePlaceDetails.BusinessStatus
                switch place.businessStatus {
                case .operational: status = .operational
                case .closedTemporarily: status = .temporarilyClosed
                case .closedPermanently: status = .permanentlyClosed
                default: status = .unknown
                }
                let timeZone = place.timeZone ?? place.utcOffsetMinutes.flatMap {
                    TimeZone(secondsFromGMT: $0.intValue * 60)
                }
                let regular = place.openingHours
                let current = place.currentOpeningHours
                let visitHours = timeZone.map {
                    PlaceVisitHours(regular: periods(regular), current: periods(current),
                                    localToday: PlaceVisitHours.localDay(at: Date(), timeZone: $0))
                }
                let prices = [0: "무료", 1: "저렴", 2: "보통", 3: "높음", 4: "매우 높음"]
                finish(.success(GooglePlaceDetails(
                    name: place.name ?? "", address: place.formattedAddress ?? "",
                    phone: place.phoneNumber, website: PlaceDraft.webURL(place.website?.absoluteString),
                    priceLevel: prices[place.priceLevel.rawValue], status: status,
                    regularHours: regular?.weekdayText ?? [], currentHours: current?.weekdayText ?? [],
                    hasExceptionalHours: current?.specialDays?.contains(where: \.isExceptional) ?? false,
                    visitHours: visitHours,
                    attribution: place.attributions.flatMap { try? AttributedString($0, including: \.uiKit) }
                )))
            }
        }
    }

    private static func periods(_ hours: GMSOpeningHours?) -> [PlaceVisitHours.Period]? {
        hours?.periods?.map { period in
            func minuteOfWeek(_ event: GMSEvent) -> Int {
                (Int(event.day.rawValue) - 1) * 1440 + Int(event.time.hour) * 60 + Int(event.time.minute)
            }
            let open = minuteOfWeek(period.openEvent)
            let close = period.closeEvent.map { event in
                let minute = minuteOfWeek(event)
                // A clipped final day includes 23:59; the usual closing time is exclusive.
                return event.truncated && minute % 1440 == 1439 ? (minute + 1) % 10080 : minute
            }
            if close == open && period.closeEvent?.truncated == true {
                return PlaceVisitHours.Period(open: open, close: nil)
            }
            return PlaceVisitHours.Period(open: open, close: close)
        }
    }

    private static let nearbyClock = ContinuousClock()
    private static var nextNearbySearch: ContinuousClock.Instant?

    static func openNearby(type: String, query: String, around center: Coordinate) async throws -> [ResolvedPlace] {
        if let nextNearbySearch, nearbyClock.now < nextNearbySearch {
            throw NearbySearchError.cooldown
        }
        nextNearbySearch = nearbyClock.now.advanced(by: .seconds(8))

        let radius: CLLocationDistance = 1_500
        let origin = CLLocation(latitude: center.latitude, longitude: center.longitude)
        let fields: [GMSPlaceProperty] = [.placeID, .name, .formattedAddress, .coordinate]
        let request = GMSPlaceSearchByTextRequest(textQuery: query, placeProperties: fields.map(\.rawValue))
        request.includedType = type
        request.isStrictTypeFiltering = true
        request.isOpenNow = true
        request.rankPreference = .distance
        request.maxResultCount = 5
        request.locationBias = GMSPlaceCircularLocationOption(origin.coordinate, radius)

        return try await NativeCallback.perform { finish in
            GMSPlacesClient.shared().searchByText(with: request, completion: { response, error in
                if let error { finish(.failure(error)); return }
                let now = Date()
                var seen = Set<String>()
                let places = (response?.places ?? []).compactMap { place -> ResolvedPlace? in
                    guard let id = place.placeID, !id.isEmpty,
                          let name = place.name, !name.isEmpty,
                          let point = try? Coordinate(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude),
                          origin.distance(from: CLLocation(latitude: point.latitude, longitude: point.longitude)) <= radius,
                          seen.insert(id).inserted else { return nil }
                    return ResolvedPlace(placeID: id, coordinate: point, displayName: name, address: place.formattedAddress ?? "",
                                         attribution: place.attributions.map { [$0.string] } ?? [], fetchedAt: now)
                }
                finish(.success(places))
            })
        }
    }

    enum NearbySearchError: Error {
        case cooldown
    }

    static func destinationCamera(named destination: String) async throws -> CameraCommand.Target? {
        let client = GMSPlacesClient.shared()
        let session = GMSAutocompleteSessionToken()
        let filter = GMSAutocompleteFilter()
        filter.types = ["(regions)"]
        let query = GMSAutocompleteRequest(query: destination)
        query.sessionToken = session
        query.filter = filter

        let placeID: String? = try await NativeCallback.perform { finish in
            client.fetchAutocompleteSuggestions(from: query) { suggestions, error in
                if let error { finish(.failure(error)); return }
                finish(.success(suggestions?.lazy.compactMap { $0.placeSuggestion?.placeID }.first))
            }
        }
        guard let placeID else { return nil }
        let fields: [GMSPlaceProperty] = [.coordinate, .viewport]
        let request = GMSFetchPlaceRequest(placeID: placeID, placeProperties: fields.map(\.rawValue), sessionToken: session)
        return try await NativeCallback.perform { finish in
            client.fetchPlace(with: request) { place, error in
                if let error { finish(.failure(error)); return }
                guard let place else { finish(.success(nil)); return }
                let viewport = place.viewportInfo
                if let viewport, viewport.isValid,
                   let southwest = try? Coordinate(latitude: viewport.southWest.latitude, longitude: viewport.southWest.longitude),
                   let northeast = try? Coordinate(latitude: viewport.northEast.latitude, longitude: viewport.northEast.longitude),
                   southwest != northeast {
                    finish(.success(.fit([southwest, northeast])))
                } else if let point = try? Coordinate(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude) {
                    finish(.success(.center(point, zoom: 5)))
                } else {
                    finish(.success(nil))
                }
            }
        }
    }

    private static func area(from components: [GMSAddressComponent]) -> PlaceArea? {
        let country = components.first { $0.types.contains("country") }
        let countryName = country?.shortName.flatMap { Locale(identifier: "ko_KR").localizedString(forRegionCode: $0) }
            ?? country?.name
        let region = ["locality", "postal_town", "administrative_area_level_2", "administrative_area_level_1"]
            .lazy.compactMap { type in components.first { $0.types.contains(type) }?.name }.first
        guard countryName != nil || region != nil else { return nil }
        return PlaceArea(country: countryName, region: region)
    }

    static func area(at coordinate: Coordinate) async throws -> PlaceArea {
        let point = CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return try await NativeCallback.perform { finish in
            GMSGeocoder().reverseGeocodeCoordinate(point) { response, error in
                if let error { finish(.failure(error)); return }
                let address = response?.firstResult()
                finish(.success(PlaceArea(country: address?.country, region: address?.locality ?? address?.administrativeArea)))
            }
        }
    }
}
// SDK callbacks may arrive after cancellation/timeout. Resume exactly once; don't log payloads.
@MainActor private final class NativeCallback<T> {
    private var continuation:CheckedContinuation<T,Error>?
    private var timeout:Task<Void,Never>?
    func finish(_ result:Result<T,Error>) { guard let continuation else { return }; self.continuation=nil; timeout?.cancel(); timeout=nil; continuation.resume(with:result) }
    static func perform(_ register: (@escaping (Result<T,Error>)->Void)->Void) async throws -> T {
        let box=NativeCallback<T>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                box.continuation=continuation
                if Task.isCancelled { box.finish(.failure(CancellationError())); return }
                box.timeout=Task {
                    do { try await Task.sleep(nanoseconds:10000000000) } catch { return }
                    box.finish(.failure(URLError(.timedOut)))
                }
                register { result in Task { @MainActor in box.finish(result) } }
            }
        } onCancel: { Task { @MainActor in box.finish(.failure(CancellationError())) } }
    }
}
