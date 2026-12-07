import SwiftUI

@main
@MainActor
struct TripPlotNativePreviewApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store: NativeTripStore
    @StateObject private var account: NativeAccountStore
    @StateObject private var flightMonitor: FlightStatusMonitor

    init() {
        let store = NativeTripStore()
        let account = NativeAccountStore()
        _store = StateObject(wrappedValue: store)
        _account = StateObject(wrappedValue: account)
        _flightMonitor = StateObject(wrappedValue: FlightStatusMonitor(account: account, store: store))
    }

    var body: some Scene {
        let flightMonitor = flightMonitor
        WindowGroup {
            NativeRootView()
                .background {
                    KeyboardDismissControl()
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                }
                .environmentObject(store)
                .environmentObject(account)
                .environmentObject(flightMonitor)
                .tint(Color(red: 0.49, green: 0.34, blue: 0.87))
                .onOpenURL { url in
                    Task { await account.handleAuthenticationCallback(url) }
                }
                .task(id: scenePhase == .active && flightMonitor.hasWatches) {
                    if scenePhase == .active { await flightMonitor.runInForeground() }
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .background { flightMonitor.scheduleBackgroundRefresh() }
                }
        }
        .backgroundTask(.appRefresh(FlightStatusMonitor.backgroundIdentifier)) {
            await flightMonitor.runInBackground()
        }
    }
}
