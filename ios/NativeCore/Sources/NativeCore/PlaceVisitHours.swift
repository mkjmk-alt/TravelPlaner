import Foundation

public struct PlaceVisitHours {
    private static let dayMinutes = 24 * 60

    public struct Period {
        /// Minutes from Sunday at 00:00 in the place's local time.
        public let open: Int
        public let close: Int?

        public init(open: Int, close: Int?) {
            self.open = open
            self.close = close
        }

        fileprivate func contains(_ minute: Int) -> Bool {
            guard let close else { return true }
            if close < open { return minute >= open || minute < close }
            return minute >= open && minute < close
        }
    }

    public enum Availability: Equatable {
        case current(open: Bool)
        case regular(open: Bool)
    }

    private let regular: [Period]?
    private let current: [Period]?
    private let localToday: String

    public init(regular: [Period]?, current: [Period]?, localToday: String) {
        self.regular = regular
        self.current = current
        self.localToday = localToday
    }

    public func availability(date: String, time: String) -> Availability? {
        guard let visit = TripDate.date(date), let today = TripDate.date(localToday), visit >= today,
              TripSchedule.validTime(time), let hour = Int(time.prefix(2)), let minute = Int(time.suffix(2))
        else { return nil }
        let calendar = TripDate.calendar
        let weekday = calendar.component(.weekday, from: visit)
        let minuteOfWeek = (weekday - 1) * Self.dayMinutes + hour * 60 + minute
        if let current, let lastDay = calendar.date(byAdding: .day, value: 6, to: today), visit <= lastDay {
            return .current(open: current.contains { $0.contains(minuteOfWeek) })
        }
        return regular.map { periods in .regular(open: periods.contains { $0.contains(minuteOfWeek) }) }
    }

    public static func localDay(at date: Date, timeZone: TimeZone) -> String {
        var calendar = TripDate.calendar
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
