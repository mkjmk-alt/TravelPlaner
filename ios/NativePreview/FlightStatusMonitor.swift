import BackgroundTasks
import Combine
import Foundation
import NativeCore
import UserNotifications

@MainActor
final class FlightStatusMonitor: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let backgroundIdentifier = "com.travelplaner.app.nativepreview.flight-status"
    private static let preferenceKey = "native.flightStatusMonitoring"
    private static let automaticInterval: TimeInterval = 15 * 60
    private static let manualInterval: TimeInterval = 60

    private struct Watch: Codable {
        let id: UUID
        let flight: FlightTrackingTrip
        var snapshot: FlightStatus?
        var lastAttempt: Date?

        init(flight: FlightTrackingTrip) {
            id = UUID()
            self.flight = flight
        }
    }

    private struct Preferences: Codable {
        let userID: String
        var watches: [String: Watch] = [:]
        var retryAfter: Date?
    }

    private struct Lookup {
        let id = UUID()
        let flight: FlightTrackingTrip
        var attemptedAt: Date?
        var isChecking = true
        var snapshot: FlightStatus?
        var error: String?
    }

    private let account: NativeAccountStore
    private let store: NativeTripStore
    private let defaults = UserDefaults.standard
    private let notifications = UNUserNotificationCenter.current()
    private let network: URLSession
    private var observers: Set<AnyCancellable> = []
    @Published private var preferences: Preferences?
    @Published private var lookups: [String: Lookup] = [:]

    init(account: NativeAccountStore, store: NativeTripStore) {
        self.account = account
        self.store = store
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = FlightStatusQuery.requestTimeout
        network = URLSession(configuration: configuration)
        if let data = defaults.data(forKey: Self.preferenceKey) {
            preferences = try? JSONDecoder().decode(Preferences.self, from: data)
        }
        super.init()
        notifications.delegate = self

        account.$session
            .map { $0?.userID }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] userID in
                guard let self, userID == nil || userID != self.preferences?.userID else { return }
                self.clear()
            }
            .store(in: &observers)
        account.$hasRestoredSession
            .filter { $0 }
            .sink { [weak self] _ in
                guard let self, self.account.userID == nil else { return }
                self.clear()
            }
            .store(in: &observers)
        store.$trips
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconcile() }
            .store(in: &observers)
    }

    var hasWatches: Bool {
        guard let userID = account.userID, preferences?.userID == userID else { return false }
        return preferences?.watches.isEmpty == false
    }

    func hasSavedFlight(_ tripID: String) -> Bool { savedFlight(tripID) != nil }

    func canLookUp(_ tripID: String) -> Bool { savedFlight(tripID)?.query.isInLookupWindow(at: Date()) == true }

    func canWatch(_ tripID: String) -> Bool {
        guard let end = savedFlight(tripID)?.pollingWindow?.upperBound else { return false }
        return Date() < end
    }

    func isWatching(_ tripID: String) -> Bool { watch(tripID) != nil }

    func snapshot(for tripID: String) -> FlightStatus? {
        watch(tripID)?.snapshot ?? lookup(tripID)?.snapshot
    }

    func error(for tripID: String) -> String? { lookup(tripID)?.error }

    func isChecking(_ tripID: String) -> Bool { lookup(tripID)?.isChecking == true }

    enum OptInResult { case enabled, permissionDenied, unavailable }

    func enable(_ tripID: String) async -> OptInResult {
        guard let userID = account.userID, let flight = savedFlight(tripID), canWatch(tripID),
              (try? flightOnDisk(tripID, userID: userID)) == flight else { return .unavailable }
        var permission = await notifications.notificationSettings().authorizationStatus
        if permission == .notDetermined {
            do {
                _ = try await notifications.requestAuthorization(options: [.alert, .sound])
                permission = await notifications.notificationSettings().authorizationStatus
            } catch {
                return .unavailable
            }
        }
        guard permission.permitsFlightAlerts else { return .permissionDenied }
        guard account.userID == userID, savedFlight(tripID) == flight, canWatch(tripID),
              (try? flightOnDisk(tripID, userID: userID)) == flight else { return .unavailable }
        guard !isWatching(tripID) else { return .enabled }

        if preferences?.userID != userID { preferences = Preferences(userID: userID) }
        preferences?.watches[tripID] = Watch(flight: flight)
        persist()
        return .enabled
    }

    func disable(_ tripID: String) {
        guard preferences?.userID == account.userID else { return }
        removeWatch(tripID)
        persist()
        if !hasWatches { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.backgroundIdentifier) }
    }

    func refresh(_ tripID: String) async {
        await check(tripID, manually: true)
    }

    func runInForeground() async {
        while hasWatches, !Task.isCancelled {
            await refreshDueFlights(limit: 2)
            do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
        }
    }

    func runInBackground() async {
        await account.restoreSession()
        guard !Task.isCancelled, hasWatches, let userID = account.userID,
              UUID(uuidString: userID) != nil else { return }
        if !store.canSync(accountID: userID) { store.open(accountID: userID) }
        defer { scheduleBackgroundRefresh() }
        await refreshDueFlights(limit: 1)
    }

    func scheduleBackgroundRefresh() {
        guard hasWatches,
              let next = preferences?.watches.values.compactMap({ nextAutomaticCheck(for: $0) }).min() else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.backgroundIdentifier)
        request.earliestBeginDate = max(Date().addingTimeInterval(Self.automaticInterval), next)
        // iOS can disable or defer this request independently of foreground checks.
        try? BGTaskScheduler.shared.submit(request)
    }

    func reconcile() {
        guard let userID = account.userID, store.canSync(accountID: userID) else { return }
        let now = Date()
        if preferences?.userID == userID, let watches = preferences?.watches {
            for (tripID, watch) in watches {
                if (watch.flight.pollingWindow?.upperBound ?? .distantPast) <= now {
                    removeWatch(tripID)
                } else if savedFlight(tripID) != watch.flight {
                    // An asynchronously imported list can outlive its store's account scope.
                    do {
                        if try flightOnDisk(tripID, userID: userID) != watch.flight { removeWatch(tripID) }
                    } catch {
                        continue
                    }
                }
            }
            if watches.count != preferences?.watches.count {
                persist()
                if !hasWatches { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.backgroundIdentifier) }
            }
        }
        for (tripID, lookup) in lookups where savedFlight(tripID) != lookup.flight {
            lookups[tripID] = nil
        }
    }

    private func refreshDueFlights(limit: Int) async {
        reconcile()
        guard hasWatches, let watches = preferences?.watches else { return }
        let now = Date()
        let due = watches.compactMap { tripID, watch -> (String, Date)? in
            guard savedFlight(tripID) == watch.flight,
                  let next = nextAutomaticCheck(for: watch), next <= now else { return nil }
            return (tripID, next)
        }.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 < $1.1 }
        for (tripID, _) in due.prefix(limit) {
            if Task.isCancelled { return }
            await check(tripID, manually: false)
        }
    }

    private func nextAutomaticCheck(for watch: Watch) -> Date? {
        guard let window = watch.flight.pollingWindow else { return nil }
        let lastAttempt = watch.lastAttempt?.addingTimeInterval(Self.automaticInterval) ?? .distantPast
        let next = max(window.lowerBound, lastAttempt, preferences?.retryAfter ?? .distantPast)
        return next < window.upperBound && Date() < window.upperBound ? next : nil
    }

    private func check(_ tripID: String, manually: Bool) async {
        guard !Task.isCancelled, let session = account.session, let flight = savedFlight(tripID) else { return }
        let currentWatch = watch(tripID)
        let previousLookup = lookup(tripID)
        let now = Date()
        let retryAfter = preferences?.userID == session.userID ? preferences?.retryAfter : nil
        guard previousLookup?.isChecking != true, flight.query.isInLookupWindow(at: now) else { return }
        if let retryAfter, retryAfter > now {
            if manually { showError(.rateLimit, for: tripID, flight: flight) }
            return
        }
        if manually {
            let last = max(previousLookup?.attemptedAt ?? .distantPast, currentWatch?.lastAttempt ?? .distantPast)
            guard now.timeIntervalSince(last) >= Self.manualInterval else {
                showError(.rateLimit, for: tripID, flight: flight)
                return
            }
        } else {
            guard let currentWatch, let next = nextAutomaticCheck(for: currentWatch), next <= now else { return }
        }

        let lookup = Lookup(flight: flight, attemptedAt: now, snapshot: previousLookup?.snapshot)
        lookups[tripID] = lookup
        if currentWatch != nil {
            preferences?.watches[tripID]?.lastAttempt = now
            persist()
        }
        defer {
            if lookups[tripID]?.id == lookup.id { lookups[tripID]?.isChecking = false }
        }

        func isCurrent() -> Bool {
            !Task.isCancelled && account.userID == session.userID && savedFlight(tripID) == flight
                && watch(tripID)?.id == currentWatch?.id && lookups[tripID]?.id == lookup.id
        }

        do {
            let valid = try await account.sessionForRequest(session)
            guard isCurrent(), valid.userID == session.userID,
                  (try? flightOnDisk(tripID, userID: valid.userID)) == flight else { return }
            guard let configured = Bundle.main.object(forInfoDictionaryKey: "TripPlotWebURL") as? String,
                  let serverURL = URL(string: configured),
                  let request = flight.query.request(serverURL: serverURL, accessToken: valid.accessToken) else {
                throw FlightStatusError.unavailable
            }
            let (data, response) = try await network.data(for: request)
            guard isCurrent(), let response = response as? HTTPURLResponse else { return }
            if response.statusCode == 429 {
                let retrySeconds = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 0
                delayRequests(userID: session.userID, seconds: retrySeconds)
            }
            let status = try FlightStatus.decodeResponse(data, httpStatus: response.statusCode)
            guard FlightStatusQuery(number: status.number, date: status.date) == flight.query else {
                throw FlightStatusError.unavailable
            }

            let previous = currentWatch?.snapshot ?? previousLookup?.snapshot
            if let previous, previous.updatedAt > status.updatedAt { return }
            let changes = status.changes(since: currentWatch?.snapshot)
            let shouldNotify = if changes.isEmpty {
                false
            } else {
                await notifications.notificationSettings().authorizationStatus.permitsFlightAlerts
            }
            guard isCurrent(), (try? flightOnDisk(tripID, userID: valid.userID)) == flight else { return }
            lookups[tripID]?.snapshot = status
            guard let currentWatch else { return }
            preferences?.watches[tripID]?.snapshot = status
            persist()
            guard shouldNotify else { return }
            await notify(status, changes: changes, watchID: currentWatch.id)
            if watch(tripID)?.id != currentWatch.id { removeNotifications(currentWatch.id) }
        } catch {
            guard isCurrent(), !(error is CancellationError) else { return }
            if error as? FlightStatusError == .rateLimit, (preferences?.retryAfter ?? .distantPast) <= now {
                delayRequests(userID: session.userID, seconds: 0)
            }
            let code = error as? FlightStatusError
                ?? ((error as? NativeAccountError).map { issue in
                    if case .reauthenticationRequired = issue { return .loginRequired }
                    return .unavailable
                } ?? .unavailable)
            lookups[tripID]?.error = code.message
        }
    }

    private func savedFlight(_ tripID: String) -> FlightTrackingTrip? {
        guard let userID = account.userID, UUID(uuidString: userID) != nil, store.canSync(accountID: userID),
              let trip = store.trips.first(where: { $0.id == tripID }) else { return nil }
        return FlightTrackingTrip(trip)
    }

    private func flightOnDisk(_ tripID: String, userID: String) throws -> FlightTrackingTrip? {
        guard let accountID = UUID(uuidString: userID) else { return nil }
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: false)
        let database = root.appendingPathComponent("TripPlotNative/accounts", isDirectory: true)
            .appendingPathComponent(accountID.uuidString.lowercased(), isDirectory: true)
            .appendingPathComponent("trips.sqlite")
        return try FlightTrackingTrip.read(tripID: tripID, databaseURL: database)
    }

    private func watch(_ tripID: String) -> Watch? {
        guard let userID = account.userID, preferences?.userID == userID,
              let watch = preferences?.watches[tripID], savedFlight(tripID) == watch.flight else { return nil }
        return watch
    }

    private func lookup(_ tripID: String) -> Lookup? {
        guard let lookup = lookups[tripID], savedFlight(tripID) == lookup.flight else { return nil }
        return lookup
    }

    private func showError(_ error: FlightStatusError, for tripID: String, flight: FlightTrackingTrip) {
        if lookups[tripID] == nil {
            lookups[tripID] = Lookup(flight: flight, isChecking: false)
        }
        lookups[tripID]?.error = error.message
    }

    private func delayRequests(userID: String, seconds: TimeInterval) {
        if preferences?.userID != userID { preferences = Preferences(userID: userID) }
        let delay = seconds.isFinite && seconds > 0 ? min(seconds, 24 * 3600) : Self.automaticInterval
        preferences?.retryAfter = Date().addingTimeInterval(max(30, delay))
        persist()
    }

    private func removeWatch(_ tripID: String) {
        if let watch = preferences?.watches.removeValue(forKey: tripID) { removeNotifications(watch.id) }
        lookups[tripID] = nil
    }

    private func clear() {
        if let watches = preferences?.watches.values {
            for watch in watches { removeNotifications(watch.id) }
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.backgroundIdentifier)
        }
        preferences = nil
        lookups.removeAll()
        persist()
    }

    private func persist() {
        if let preferences, let data = try? JSONEncoder().encode(preferences) {
            defaults.set(data, forKey: Self.preferenceKey)
        } else {
            defaults.removeObject(forKey: Self.preferenceKey)
        }
    }

    private nonisolated static func notificationIdentifier(_ id: UUID) -> String { "native.flightStatus.\(id)" }

    private func removeNotifications(_ id: UUID) {
        let identifier = Self.notificationIdentifier(id)
        notifications.removePendingNotificationRequests(withIdentifiers: [identifier])
        notifications.removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    private func notify(_ status: FlightStatus, changes: [FlightStatusChange], watchID: UUID) async {
        let content = UNMutableNotificationContent()
        content.title = "\(status.number) 항공편 변경"
        content.body = changes.map { change in
            switch change {
            case .departureGate: return "출발 게이트 변경"
            case .arrivalGate: return "도착 게이트 변경"
            case .departureTime: return "출발 시간 변경"
            case .arrivalTime: return "도착 시간 변경"
            case .delay: return status.isDelayed ? "운항 지연" : "지연 상태 해제"
            case .cancellation: return status.cancelled ? "운항 취소" : "운항 취소 해제"
            case .diversion: return status.diverted ? "우회 운항" : "우회 운항 해제"
            }
        }.joined(separator: " · ")
        content.sound = .default
        try? await notifications.add(UNNotificationRequest(
            identifier: Self.notificationIdentifier(watchID), content: content, trigger: nil
        ))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        notification.request.identifier.hasPrefix("native.flightStatus.") ? [.banner, .list, .sound] : []
    }
}

private extension UNAuthorizationStatus {
    var permitsFlightAlerts: Bool {
        self == .authorized || self == .provisional || self == .ephemeral
    }
}

private extension FlightStatusError {
    var message: String {
        switch self {
        case .invalidArgument: return "항공편 번호와 현지 출발일을 확인해주세요."
        case .loginRequired: return "계정에 다시 로그인한 뒤 조회해주세요."
        case .notFound: return "해당 출발일의 항공편을 찾지 못했어요."
        case .ambiguousFlight: return "같은 번호와 출발일의 항공편이 여러 편이라 상태를 확인할 수 없어요."
        case .rateLimit: return "조회 간격을 두고 잠시 후 다시 시도해주세요."
        case .unavailable: return "항공편 상태를 불러오지 못했어요. 잠시 후 다시 시도해주세요."
        }
    }
}
