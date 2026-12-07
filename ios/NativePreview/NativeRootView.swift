import SwiftUI

struct NativeRootView: View {
    @EnvironmentObject private var store: NativeTripStore
    @EnvironmentObject private var account: NativeAccountStore
    @AppStorage("native.selectedTab") private var selectedTab = TripPlotRootTab.trips.rawValue
    @AppStorage("native.activeTrip") private var activeTrip = ""
    @State private var openedAccountID: String?
    @Environment(\.scenePhase) private var scenePhase

    private var selectedTripID: String? {
        if !activeTrip.isEmpty, store.trips.contains(where: { $0.id == activeTrip }) { return activeTrip }
        return store.trips.first?.id
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            TripListView(activeTrip: $activeTrip)
                .tabItem { Label(TripPlotRootTab.trips.title, systemImage: TripPlotRootTab.trips.symbol) }
                .tag(TripPlotRootTab.trips.rawValue)

            SavedPlacesView(activeTrip: $activeTrip, isActive: selectedTab == TripPlotRootTab.favorites.rawValue)
                .tabItem { Label(TripPlotRootTab.favorites.title, systemImage: TripPlotRootTab.favorites.symbol) }
                .tag(TripPlotRootTab.favorites.rawValue)

            ExpenseView(activeTrip: $activeTrip, onGoToTrips: { selectedTab = TripPlotRootTab.trips.rawValue })
                .tabItem { Label(TripPlotRootTab.budget.title, systemImage: TripPlotRootTab.budget.symbol) }
                .tag(TripPlotRootTab.budget.rawValue)

            NavigationStack {
                Group {
                    if let tripID = selectedTripID {
                        TravelMemoryView(tripID: tripID)
                    } else {
                        ScrollView {
                            VStack(spacing: 18) {
                                TripPlotSectionHeading(title: "추억", subtitle: "여행의 순간과 사진을 모아보세요.")
                                TripPlotEmptyState(
                                    title: "여행을 선택해주세요",
                                    message: "내 여행에서 여행을 만들면 사진과 기록을 남길 수 있어요.",
                                    symbol: "photo.on.rectangle.angled",
                                    accent: TripPlotRootTab.memory.accent,
                                    actionTitle: "내 여행으로 이동"
                                ) {
                                    selectedTab = TripPlotRootTab.trips.rawValue
                                }
                            }
                            .padding(TripPlotTheme.pageInset)
                        }
                        .background(TripPlotTheme.background)
                    }
                }
                .navigationTitle(TripPlotRootTab.memory.title)
                .toolbar(.hidden, for: .navigationBar)
            }
            .tabItem { Label(TripPlotRootTab.memory.title, systemImage: TripPlotRootTab.memory.symbol) }
            .tag(TripPlotRootTab.memory.rawValue)

            NativeMoreView(activeTripID: selectedTripID)
                .tabItem { Label(TripPlotRootTab.more.title, systemImage: TripPlotRootTab.more.symbol) }
                .tag(TripPlotRootTab.more.rawValue)
        }
        .tint(TripPlotTheme.accent(for: selectedTab))
        .toolbarBackground(.ultraThinMaterial, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .toolbarColorScheme(.light, for: .tabBar)
        .preferredColorScheme(.light)
        .task {
            if TripPlotRootTab(rawValue: selectedTab) == nil { selectedTab = TripPlotRootTab.trips.rawValue }
            await account.restoreSession()
        }
        .onChange(of: account.userID) { userID in
            if openedAccountID != account.dataAccountID {
                openedAccountID = account.dataAccountID
                store.open(accountID: openedAccountID)
                activeTrip = store.trips.first?.id ?? ""
            }
            if userID != nil { Task { await account.syncNow(store: store) } }
        }
        .onChange(of: store.localDataRevision) { _ in
            account.scheduleAutoSync(store: store)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active, account.userID != nil {
                account.scheduleAutoSync(store: store)
            }
        }
        .task(id: scenePhase == .active ? account.userID : nil) {
            guard scenePhase == .active, account.userID != nil else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 45_000_000_000) } catch { return }
                await account.checkForRemoteChanges(store: store)
            }
        }
    }
}

private struct NativeMoreView: View {
    @EnvironmentObject private var store: NativeTripStore
    @EnvironmentObject private var account: NativeAccountStore
    let activeTripID: String?
    @State private var appFeaturesExpanded = false

    private var tripName: String? { store.trips.first { $0.id == activeTripID }?.name }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("더보기")
                        .font(.title2.bold())
                        .foregroundStyle(TripPlotTheme.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    accountCard
                    featuresCard
                    TripPlotCard(padding: 0) {
                        NavigationLink {
                            NativeSupportView().toolbar(.visible, for: .navigationBar)
                        } label: {
                            NativeMoreRow(
                                title: "지원 및 약관",
                                subtitle: "개인정보처리방침 · 이용약관",
                                symbol: "link",
                                accent: TripPlotTheme.slate,
                                trailing: "chevron.right"
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { itemCounts }
                            .fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 6) { itemCounts }
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(TripPlotTheme.secondaryText)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("native-more-counts")
                }
                .frame(maxWidth: 620)
                .padding(TripPlotTheme.pageInset)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .background(TripPlotTheme.softSurface)
            .navigationTitle("TripPlot")
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var accountCard: some View {
        TripPlotCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                NavigationLink {
                    NativeAccountView().toolbar(.visible, for: .navigationBar)
                } label: {
                    NativeMoreRow(title: "계정 및 동기화",
                                  subtitle: account.email ?? "여러 기기에서 여행을 이어갈 수 있어요.",
                                  symbol: "person.crop.circle.fill", accent: TripPlotTheme.purple, trailing: "chevron.right")
                }
                .buttonStyle(.plain)
                if let status = account.errorMessage ?? account.statusMessage {
                    let failed = account.errorMessage != nil
                    Divider().padding(.horizontal, 14)
                    Text(status)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(failed ? TripPlotTheme.danger : TripPlotTheme.teal)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
            }
        }
    }

    private var featuresCard: some View {
        TripPlotCard(padding: 0) {
            VStack(spacing: 0) {
                Button {
                    withTransaction(Transaction(animation: nil)) { appFeaturesExpanded.toggle() }
                } label: {
                    NativeMoreRow(title: "앱 전용 기능", subtitle: "백업 · 여행 준비 · 항공·숙소 정보",
                                  symbol: "slider.horizontal.3", accent: TripPlotTheme.slate,
                                  trailing: appFeaturesExpanded ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(.plain)
                .accessibilityValue(appFeaturesExpanded ? "펼침" : "접힘")
                .accessibilityIdentifier("native-more-features-toggle")

                if appFeaturesExpanded {
                    VStack(alignment: .leading, spacing: 8) {
                        if let tripName {
                            Label(tripName, systemImage: "suitcase")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(TripPlotTheme.secondaryText)
                                .padding(.horizontal, 4)
                                .accessibilityLabel("선택한 여행 \(tripName)")
                        }
                        NavigationLink {
                            TripBackupView(tripID: activeTripID ?? "").toolbar(.visible, for: .navigationBar)
                        } label: {
                            NativeMoreActionRow(title: "여행 백업 가져오기·내보내기",
                                                symbol: "square.and.arrow.up.on.square", accent: TripPlotRootTab.trips.accent)
                        }
                        .buttonStyle(.plain)
                        if let activeTripID {
                            NavigationLink {
                                TravelPrepView(tripID: activeTripID).toolbar(.visible, for: .navigationBar)
                            } label: {
                                NativeMoreActionRow(title: "여행 준비 체크리스트", symbol: "checklist", accent: TripPlotTheme.teal)
                            }
                            .buttonStyle(.plain)
                            NavigationLink {
                                TravelDetailsView(tripID: activeTripID).toolbar(.visible, for: .navigationBar)
                            } label: {
                                NativeMoreActionRow(title: "항공·숙소 정보", symbol: "airplane", accent: TripPlotTheme.sky)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text("내 여행에서 여행을 선택하면 준비 체크리스트와 항공·숙소 정보를 열 수 있어요.")
                                .font(.footnote)
                                .foregroundStyle(TripPlotTheme.secondaryText)
                                .padding(.horizontal, 4)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                    .transition(.identity)
                }
            }
        }
        .animation(nil, value: appFeaturesExpanded)
    }

    @ViewBuilder private var itemCounts: some View {
        Label("저장 장소 \(store.savedPlaces.count)개", systemImage: "heart")
        Label("여행 \(store.trips.count)개", systemImage: "airplane")
    }
}

private struct NativeMoreRow: View {
    let title: String
    let subtitle: String
    let symbol: String
    let accent: Color
    let trailing: String

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 42, height: 42)
                .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.bold()).foregroundStyle(TripPlotTheme.primaryText)
                Text(subtitle).font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
            }
            Spacer(minLength: 4)
            Image(systemName: trailing).font(.caption.weight(.semibold)).foregroundStyle(TripPlotTheme.secondaryText)
        }
        .padding(14)
        .contentShape(Rectangle())
    }
}

private struct NativeMoreActionRow: View {
    let title: String
    let symbol: String
    let accent: Color

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(accent).frame(width: 24)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(TripPlotTheme.primaryText)
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(TripPlotTheme.secondaryText)
        }
        .padding(12)
        .frame(minHeight: 48)
        .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct NativeSupportView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TripPlotSectionHeading(title: "지원 및 약관", subtitle: "TripPlot 서비스 안내를 확인하세요.")
                TripPlotCard {
                    VStack(alignment: .leading, spacing: 14) {
                        Link(destination: URL(string: "https://travelplaner-545.pages.dev/privacy.html")!) {
                            Label("개인정보처리방침", systemImage: "hand.raised")
                        }
                        Divider()
                        Link(destination: URL(string: "https://travelplaner-545.pages.dev/terms.html")!) {
                            Label("이용약관", systemImage: "doc.text")
                        }
                        Divider()
                        Link(destination: URL(string: "https://travelplaner-545.pages.dev")!) {
                            Label("웹에서 TripPlot 열기", systemImage: "safari")
                        }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .tint(TripPlotTheme.primaryText)
                }
            }
            .padding(TripPlotTheme.pageInset)
        }
        .background(TripPlotTheme.background)
        .navigationTitle("지원 및 약관")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct PreviewFeatureView: View {
    let title: String
    let symbol: String
    let message: String
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Image(systemName: symbol).font(.system(size: 48, weight: .light))
                        .foregroundStyle(.tint).padding(30)
                        .background(TripPlotTheme.purple.opacity(0.07), in: RoundedRectangle(cornerRadius: 32))
                    Text(message).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                    Text("다음 단계에서 연결될 기능입니다.").font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(32).frame(maxWidth: .infinity).padding(.top, 60)
            }
            .navigationTitle(title)
            .background(TripPlotTheme.background)
        }
    }
}
