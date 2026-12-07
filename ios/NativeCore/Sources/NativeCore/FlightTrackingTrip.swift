import CoreData
import Foundation

public struct FlightTrackingTrip: Codable, Equatable {
    public let query: FlightStatusQuery
    private let itinerary: [String: String]

    public init?(_ trip: TripDocument) {
        guard let details = trip.raw["travelDetails"] as? [String: Any],
              let query = FlightStatusQuery(
                number: details["flightNumber"] as? String ?? "",
                date: details["flightDepartureDate"] as? String ?? ""
              ) else { return nil }
        self.query = query
        let keys = ["departure", "arrival", "flightDepartureTime", "flightArrivalDate",
                    "flightArrivalTime", "flightBoardingDate", "flightBoardingTime"]
        itinerary = Dictionary(uniqueKeysWithValues: keys.map { ($0, details[$0] as? String ?? "") })
    }

    public var pollingWindow: Range<Date>? {
        guard let day = TripDate.date(query.date) else { return nil }
        // Allow for the departure airport's offset from UTC and overnight arrivals.
        return day.addingTimeInterval(-24 * 3600)..<day.addingTimeInterval(60 * 3600)
    }

    public static func read(tripID: String, databaseURL: URL) throws -> Self? {
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: TripStoreModel.current)
        let store = try coordinator.addPersistentStore(
            ofType: NSSQLiteStoreType, configurationName: nil, at: databaseURL,
            options: [NSReadOnlyPersistentStoreOption: true]
        )
        defer { try? coordinator.remove(store) }

        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        return try context.performAndWait {
            let request = NSFetchRequest<NSManagedObject>(entityName: "TripRecord")
            request.predicate = NSPredicate(format: "id == %@", tripID)
            request.fetchLimit = 1
            guard let row = try context.fetch(request).first else { return nil }
            guard let data = row.value(forKey: "payload") as? Data else { throw TripError.invalidDocument }
            return Self(try TripDocument(data: data))
        }
    }
}
