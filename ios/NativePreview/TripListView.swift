import SwiftUI
import NativeCore

struct TripListView: View {
    @EnvironmentObject private var account: NativeAccountStore
    @EnvironmentObject private var store: NativeTripStore
    @Environment(\.scenePhase) private var scenePhase
    @Binding var activeTrip: String
    @State private var creating = false
    @State private var path: [String] = []
    @State private var today = Self.localToday()

    private static func localToday() -> String {
        let calendar = Calendar(identifier: .gregorian)
        let components = calendar.dateComponents([.year, .month, .day], from: Date())
        return TripDate.string(TripDate.calendar.date(from: components) ?? Date())
    }

    private var tripSections: (upcoming: [TripDocument], past: [TripDocument]) {
        var upcoming: [TripDocument] = []
        var past: [TripDocument] = []
        for trip in store.trips {
            if trip.endDate < today { past.append(trip) }
            else { upcoming.append(trip) }
        }
        upcoming.sort {
            let firstHasStarted = $0.startDate < today
            let secondHasStarted = $1.startDate < today
            if firstHasStarted != secondHasStarted { return firstHasStarted }
            if $0.startDate == $1.startDate { return false }
            return firstHasStarted ? $0.startDate > $1.startDate : $0.startDate < $1.startDate
        }
        past.sort { $0.startDate > $1.startDate }
        return (upcoming, past)
    }

    var body: some View {
        let sections = tripSections
        NavigationStack(path: $path) {
            GeometryReader { geometry in
                let mapHeight = min(max(geometry.size.height * 0.4, 220), 380)
                VStack(spacing: 0) {
                    TripHomeMapSection(
                        activeTrip: $activeTrip, featuredTrip: sections.upcoming.first,
                        today: today, isHomeVisible: path.isEmpty
                    )
                        .frame(height: mapHeight)
                    ScrollView {
                        VStack(alignment: .leading, spacing: TripPlotTheme.sectionSpacing) {
                            if let error = store.loadError {
                                TripPlotSectionHeading(title: "내 여행")
                                TripPlotCard(accent: TripPlotTheme.danger) {
                                  VStack(alignment: .leading, spacing: 12) {
                                    Label("여행을 불러오지 못했어요", systemImage: "exclamationmark.triangle")
                                    Text(error).font(.system(size: 13)).foregroundStyle(TripPlotTheme.secondaryText)
                                    Text("기존 데이터는 삭제하지 않았습니다.").font(.system(size: 12)).foregroundStyle(TripPlotTheme.secondaryText)
                                    Button("다시 불러오기", action: store.open)
                                        .buttonStyle(TripPlotPrimaryButtonStyle(accent: TripPlotTheme.danger))
                                  }
                                }
                            } else {
                                listHeader
                                if store.trips.isEmpty {
                                    TripPlotEmptyState(
                                        title: "아직 계획된 여행이 없습니다",
                                        message: "새 여행을 만들고 장소를 검색해 일정에 추가해 보세요.",
                                        symbol: "airplane",
                                        accent: TripPlotRootTab.trips.accent,
                                        actionTitle: "새 여행 만들기"
                                    ) { creating = true }
                                } else {
                                    upcomingSection(sections.upcoming)
                                    if !sections.past.isEmpty { pastSection(sections.past) }
                                }
                                Label("기기에 안전하게 저장됨", systemImage: "checkmark.circle.fill")
                                    .font(.system(size: 11, weight: .medium)).foregroundStyle(TripPlotTheme.secondaryText).frame(maxWidth: .infinity)
                            }
                        }.padding(TripPlotTheme.pageInset).padding(.bottom, 24)
                    }
                    .scrollIndicators(.hidden)
                    .background(TripPlotTheme.background)
                }
            }
            .navigationTitle("TripPlot")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        NativeTripSharingView(scope: account.dataAccountID ?? "guest")
                            .id(account.dataAccountID)
                    } label: {
                        Label("공유 여행", systemImage: "person.2")
                    }
                    .accessibilityIdentifier("sharedTrips")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { id in
                TripWorkspaceDestination(tripID: id, activeTrip: $activeTrip)
            }
            .sheet(isPresented: $creating) {
                        TripEditorView(original: nil) { id in
                            activeTrip = id
                            path = [id]
                        }
            }
        }
        .onAppear {
            today = Self.localToday()
            if activeTrip.isEmpty, let first = store.trips.first { activeTrip = first.id }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in today = Self.localToday() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { today = Self.localToday() }
        }
        .onChange(of: path) { ids in
            // The map/saved tabs use activeTrip as a selection. Keep that
            // selection independent from the Trips navigation stack so
            // changing the map's displayed trip cannot unexpectedly push a
            // detail screen here. Only an explicit Trips navigation change
            // updates the shared active-trip choice.
            if let id = ids.last { activeTrip = id }
        }
        .onChange(of: store.trips.map(\.id)) { ids in
            if let id = path.last, !ids.contains(id) { path = [] }
            if !activeTrip.isEmpty && !ids.contains(activeTrip) { activeTrip = ids.first ?? "" }
            else if activeTrip.isEmpty { activeTrip = ids.first ?? "" }
        }
    }

    private var listHeader: some View {
        HStack {
            Text("내 여행")
                .font(.title3.bold())
                .foregroundStyle(TripPlotTheme.primaryText)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            Button { creating = true } label: {
                Label("새 여행", systemImage: "plus.circle")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .foregroundStyle(TripPlotRootTab.trips.accent)
                    .background(TripPlotRootTab.trips.selectedSurface, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("newTripButton")
        }
    }

    private func upcomingSection(_ trips: [TripDocument]) -> some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            sectionTitle("다가오는 여행", count: trips.count, color: TripPlotRootTab.trips.accent)
            if trips.isEmpty {
                Text("예정된 여행이 없어요.")
                    .font(.subheadline)
                    .foregroundStyle(TripPlotTheme.secondaryText)
                    .padding(.vertical, 6)
            }
            ForEach(trips) { trip in
                tripLink(trip, status: status(for: trip), featured: trip.id == trips.first?.id)
            }
        }
    }

    private func pastSection(_ trips: [TripDocument]) -> some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            sectionTitle("지난 여행", count: trips.count, color: TripPlotTheme.slate)
            ForEach(trips) { trip in tripLink(trip, status: nil, featured: false) }
        }
    }

    private func sectionTitle(_ title: String, count: Int, color: Color) -> some View {
        HStack {
            Text(title).font(.headline).foregroundStyle(color).accessibilityAddTraits(.isHeader)
            Spacer()
            Text("\(count)개").font(.caption.weight(.semibold)).foregroundStyle(TripPlotTheme.secondaryText)
        }
    }

    private func status(for trip: TripDocument) -> String {
        if trip.startDate == today { return "오늘 출발" }
        if trip.startDate < today { return "여행 중" }
        guard let now = TripDate.date(today), let departure = TripDate.date(trip.startDate),
              let days = TripDate.calendar.dateComponents([.day], from: now, to: departure).day
        else { return "출발 예정" }
        return "D-\(days)"
    }

    private func tripLink(_ trip: TripDocument, status: String?, featured: Bool) -> some View {
        NavigationLink(value: trip.id) {
            TripHomeListCard(trip: trip, status: status, featured: featured, selected: trip.id == activeTrip)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("trip-\(trip.id)")
    }
}

private struct TripHomeListCard: View {
    let trip: TripDocument
    let status: String?
    let featured: Bool
    let selected: Bool

    private let accent = TripPlotRootTab.trips.accent
    private var titleColor: Color { featured ? .white : TripPlotTheme.primaryText }
    private var detailColor: Color { featured ? .white.opacity(0.92) : TripPlotTheme.secondaryText }

    var body: some View {
        if featured {
            content
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    LinearGradient(colors: [Color(tripPlotHex: 0x6D28D9), Color(tripPlotHex: 0x4338CA)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: TripPlotTheme.cardRadius)
                )
                .shadow(color: accent.opacity(0.20), radius: 12, x: 0, y: 5)
        } else {
            TripPlotCard(padding: 13, accent: status != nil || selected ? accent : nil) { content }
        }
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: status != nil ? "airplane" : "suitcase")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(featured ? .white : status != nil ? accent : TripPlotTheme.slate)
                .frame(width: 40, height: 40)
                .background(featured ? .white.opacity(0.18) : status != nil ? TripPlotRootTab.trips.selectedSurface : TripPlotTheme.softSurface,
                            in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                if let status {
                    Text(status)
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(featured ? .white : accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(featured ? .white.opacity(0.18) : TripPlotRootTab.trips.selectedSurface, in: Capsule())
                }
                Text(trip.displayTitle)
                    .font(featured ? .title3.bold() : .headline)
                    .foregroundStyle(titleColor)
                    .fixedSize(horizontal: false, vertical: true)
                Label("\(trip.startDate) – \(trip.endDate)", systemImage: "calendar")
                    .font(.caption)
                    .foregroundStyle(detailColor)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(trip.country.isEmpty ? "여행지 미정" : trip.country) · \(trip.dayCount)일")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(detailColor)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(detailColor)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}

private struct TripWorkspaceDestination: View {
    let tripID: String
    @Binding var activeTrip: String
    @State private var showingTripManagement = false

    var body: some View {
        TripWorkspaceView(tripID: tripID)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingTripManagement = true
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("여행 관리")
                    .accessibilityIdentifier("tripManagementButton")
                }
            }
            .sheet(isPresented: $showingTripManagement) {
                NavigationStack {
                    TripDetailView(tripID: tripID, activeTrip: $activeTrip)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("닫기") { showingTripManagement = false }
                            }
                        }
                }
                .interactiveDismissDisabled()
            }
    }
}

private struct TripHomeMapContent {
    let trip: TripDocument?
    let previewDay: Int?
    let visibleDay: Int?
    let inProgress: Bool
    let projection: MapProjection
    let placeIDs: [String]

    var previewLabel: String {
        if inProgress { return "오늘 일정" }
        return "\(previewDay ?? 1)일차"
    }

    var cameraScope: String? {
        trip.map { "\($0.id)|\(visibleDay ?? 0)|\($0.updatedAt)" }
    }
}

private struct TripHomeMapSection: View {
    @EnvironmentObject private var store: NativeTripStore
    @Binding var activeTrip: String
    let featuredTrip: TripDocument?
    let today: String
    let isHomeVisible: Bool
    @AppStorage("native.selectedTab") private var selectedTab = "trips"
    @Environment(\.scenePhase) private var phase
    @StateObject private var map = MapConfiguration.makeState()
    @State private var selectedSheet: MapPlaceSheet?
    @State private var searchQuery=""
    @State private var selectedSearchPlace:MapSearchPlace?
    @State private var chosenTripID: String?
    @State private var wholeTripID: String?
    @State private var framedScope: String?
    @State private var cameraInteraction = 0
    @State private var controlsBottom: CGFloat = 0
    private let cameraPreferenceKey = "native.tripHomeCamera"

    private var content: TripHomeMapContent {
        let trip = store.trips.first { $0.id == chosenTripID } ?? featuredTrip
        let previewDay = trip.flatMap { TripMapProjection.homePreviewDay(for: $0, today: today) }
        let visibleDay = wholeTripID == trip?.id ? nil : previewDay
        let sections = visibleDay.map { [ScheduleSection.day($0)] }
        return TripHomeMapContent(
            trip: trip, previewDay: previewDay, visibleDay: visibleDay,
            inProgress: trip.map { $0.startDate <= today && today <= $0.endDate } ?? false,
            projection: TripMapProjection.make(trip: trip, saved: [], resolved: map.resolved, sections: sections),
            placeIDs: TripMapProjection.googlePlaceIDs(trip: trip, saved: [], sections: sections)
        )
    }

    private var lastCamera: MapCameraSnapshot? {
        MapCameraSnapshot(values: UserDefaults.standard.array(forKey: cameraPreferenceKey) as? [Double] ?? [])
    }

    private var isVisible: Bool { isHomeVisible && selectedTab == "trips" && phase == .active }

    var body: some View {
        let mapContent = content
        ZStack(alignment: .top) {
            NativeMapPane(
                projection: mapContent.projection,
                command: map.cameraCommand,
                topInset: controlsBottom,
                searchPlace:selectedSearchPlace,
                active: isVisible,
                onSelect: selectMarker,
                onSelectPOI:selectMapPOI,
                initialCamera: lastCamera,
                onCameraIdle: { snapshot in
                    if isVisible { UserDefaults.standard.set(snapshot.values, forKey: cameraPreferenceKey) }
                },
                onCameraGesture: { cameraInteraction += 1 }
            )

            VStack(spacing:8) {
                MapSearchOverlay(query:$searchQuery,results:map.results,loading:map.loading,error:map.error,selectedPlaceName:selectedSearchPlace?.name,onSearch:{map.search(searchQuery)},onSelect:selectPrediction)
                HStack(spacing: 8) {
                    Menu {
                        ForEach(store.trips) { trip in
                            Button {
                                chosenTripID = trip.id
                                wholeTripID = nil
                                activeTrip = trip.id
                                clearMapSelection()
                            } label: {
                                if trip.id == mapContent.trip?.id {
                                    Label(trip.displayTitle, systemImage: "checkmark")
                                } else {
                                    Text(trip.displayTitle)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "suitcase.rolling.fill")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mapContent.trip?.name ?? "여행 선택").lineLimit(1)
                                if mapContent.trip != nil {
                                    Text(mapContent.visibleDay == nil ? "전체 장소" : mapContent.previewLabel)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(.regularMaterial, in: Capsule())
                    }
                    .accessibilityLabel("지도에 표시할 여행 선택")
                    .accessibilityValue(mapContent.trip?.name ?? "")
                    .accessibilityIdentifier("tripHomeMapTrip")

                    Spacer(minLength: 0)

                    Button {
                        changeMapScope(mapContent)
                    } label: {
                        Image(systemName: mapContent.previewDay != nil && mapContent.visibleDay == nil
                              ? "calendar" : "arrow.up.left.and.arrow.down.right")
                            .frame(width: 38, height: 38)
                            .background(.regularMaterial, in: Circle())
                    }
                    .accessibilityLabel(mapContent.previewDay != nil && mapContent.visibleDay == nil
                                        ? "\(mapContent.previewLabel) 보기" : "전체 장소 보기")
                    .disabled(mapContent.trip == nil)

                    Button {
                        cameraInteraction += 1
                        Task { await map.locate() }
                    } label: {
                        Image(systemName: "location.fill")
                            .frame(width: 38, height: 38)
                            .background(.regularMaterial, in: Circle())
                    }
                    .accessibilityLabel("현재 위치 보기")
                }
                .onGeometryChange(for: CGFloat.self) {
                    $0.frame(in: .named("trip-home-map")).maxY
                } action: { bottom in
                    if searchQuery.isEmpty { controlsBottom = max(0, bottom + 8) }
                }

                if let selectedSearchPlace {
                    MapPlaceSelectionCard(
                        place: selectedSearchPlace, context: "일정에 추가",
                        onSave: { selectedSheet = .placeAction(.init(placeID: selectedSearchPlace.placeID, toItinerary: false)) },
                        onAdd: {
                            if let trip = mapContent.trip { activeTrip = trip.id }
                            selectedSheet = .placeAction(.init(placeID: selectedSearchPlace.placeID, toItinerary: true))
                        },
                        onClose: clearMapSelection
                    )
                }

                if let error = map.error {
                    Text(error).font(.caption).foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }

                Spacer(minLength: 0)
            }
            .padding(10)
        }
        .coordinateSpace(name: "trip-home-map")
        .background(Color(.secondarySystemBackground))
        .accessibilityIdentifier("tripHomeMap")
        .task(id: "\(isVisible)|\(mapContent.cameraScope ?? "")|\(mapContent.placeIDs)") {
            await updateMap(mapContent)
        }
        .onChange(of: phase) { newPhase in
            if newPhase == .background { map.deactivate() }
        }
        .onChange(of:searchQuery) { value in
            guard value != selectedSearchPlace?.name else { return }
            if selectedSearchPlace != nil { selectedSearchPlace=nil }
            map.search(value)
        }
        .sheet(item:$selectedSheet) { destination in
            MapPlaceSheetView(destination: destination, map: map)
        }
    }

    private func changeMapScope(_ mapContent: TripHomeMapContent) {
        guard let trip = mapContent.trip else { return }
        clearMapSelection()
        if mapContent.previewDay != nil {
            wholeTripID = mapContent.visibleDay == nil ? nil : trip.id
        } else {
            cameraInteraction += 1
            let coordinates = mapContent.projection.markers.map(\.coordinate)
            if !coordinates.isEmpty { map.fit(coordinates) }
        }
    }

    private func updateMap(_ mapContent: TripHomeMapContent) async {
        guard isVisible else { return }
        guard let trip = mapContent.trip, let scope = mapContent.cameraScope else {
            framedScope = nil
            return
        }
        let shouldFrame = framedScope != scope && searchQuery.isEmpty
        let interaction = cameraInteraction
        let initialPoints = mapContent.projection.markers.map(\.coordinate)
        if shouldFrame, !initialPoints.isEmpty { map.fit(initialPoints) }
        await map.resolveReferences(mapContent.placeIDs)
        guard !Task.isCancelled, isVisible, shouldFrame else { return }
        framedScope = scope
        guard cameraInteraction == interaction, searchQuery.isEmpty else { return }

        let points = content.projection.markers.map(\.coordinate)
        if !points.isEmpty {
            if points != initialPoints { map.fit(points) }
            return
        }
        let destination = trip.country.trimmingCharacters(in: .whitespacesAndNewlines)
        guard MapConfiguration.key != nil, !destination.isEmpty,
              let target = try? await GooglePlacesClient.destinationCamera(named: destination),
              !Task.isCancelled, isVisible, cameraInteraction == interaction, searchQuery.isEmpty else { return }
        map.moveCamera(to: target)
    }

    private func selectMarker(_ marker: MapMarker) {
        guard selectedSheet == nil, let destination = MapPlaceSheet(marker: marker, trips: store.trips) else { return }
        dismissEditingKeyboard()
        selectedSheet = destination
    }

    private func selectPrediction(_ prediction:PlacePrediction) {
        Task {
            await map.select(placeID:prediction.placeID)
            guard let details=map.selected,details.placeID==prediction.placeID else { return }
            let place=MapSearchPlace(placeID:details.placeID,name:details.displayName.isEmpty ? prediction.text:details.displayName,address:details.address,coordinate:details.coordinate)
            selectedSearchPlace=place;searchQuery=place.name;map.focus(place.coordinate)
        }
    }

    private func selectMapPOI(_ place:MapSearchPlace) {
        dismissEditingKeyboard()
        selectedSearchPlace=place;searchQuery=place.name;map.focus(place.coordinate)
        map.cancelSearch()
        Task {
            await map.select(placeID:place.placeID)
            guard selectedSearchPlace?.placeID==place.placeID,let details=map.selected,details.placeID==place.placeID else { return }
            selectedSearchPlace=MapSearchPlace(placeID:details.placeID,name:details.displayName.isEmpty ? place.name:details.displayName,address:details.address,coordinate:details.coordinate)
        }
    }

    private func clearMapSelection() { selectedSearchPlace=nil;searchQuery="";map.cancelSearch() }
}

struct TripDetailView: View {
    @EnvironmentObject private var account: NativeAccountStore
    @EnvironmentObject private var store: NativeTripStore
    let tripID: String
    @Binding var activeTrip: String
    @State private var editing = false
    @State private var deleting = false
    @State private var error: String?
    private var trip: TripDocument? { store.trips.first { $0.id == tripID } }
    private let accent = TripPlotRootTab.trips.accent
    private let selectedSurface = TripPlotRootTab.trips.selectedSurface

    var body: some View {
        Group {
            if let trip {
                ScrollView {
                    VStack(alignment: .leading, spacing: TripPlotTheme.sectionSpacing) {
                        tripSummary(trip)
                        scheduleOverview(trip)
                        NavigationLink {
                            NativeTripSharingView(scope: account.dataAccountID ?? "guest", tripID: trip.id)
                                .id(account.dataAccountID)
                        } label: {
                            Label("일정 공유", systemImage: "person.2")
                        }
                        managementActions(trip)
                    }
                    .frame(maxWidth: 560)
                    .padding(TripPlotTheme.pageInset)
                    .frame(maxWidth: .infinity)
                }
                .navigationTitle(trip.displayTitle).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("편집") { editing = true }.accessibilityIdentifier("editTripButton") }
                .sheet(isPresented: $editing) { TripEditorView(original: trip) { _ in } }
            } else {
                VStack(spacing: 16) {
                    Text("여행을 찾을 수 없어요")
                    Button("여행 목록으로") { activeTrip = "" }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(TripPlotTheme.primaryText)
        .background(TripPlotTheme.softSurface)
        .tint(accent)
        .alert("저장 오류", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("확인") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func tripSummary(_ trip: TripDocument) -> some View {
        TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "mappin.and.ellipse")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(accent)
                        .frame(width: 42, height: 42)
                        .background(selectedSurface, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("여행지").font(.caption.weight(.semibold)).foregroundStyle(TripPlotTheme.secondaryText)
                        Text(trip.country.isEmpty ? "미정" : trip.country).font(.title3.bold())
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("tripManagementCountry")
                    Spacer(minLength: 0)
                    Text("\(trip.dayCount)일 일정")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(selectedSurface, in: Capsule())
                }
                Divider()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        dateField("출발", rawDate: trip.startDate)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.right").font(.caption.weight(.semibold)).foregroundStyle(accent)
                            .accessibilityHidden(true)
                        Spacer(minLength: 4)
                        dateField("종료", rawDate: trip.endDate)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        dateField("출발", rawDate: trip.startDate)
                        dateField("종료", rawDate: trip.endDate)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func dateField(_ title: String, rawDate: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(TripPlotTheme.secondaryText)
            Text(TripDate.date(rawDate).map { formattedDate($0, includesYear: true) } ?? rawDate)
                .font(.subheadline.weight(.semibold).monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }

    private func scheduleOverview(_ trip: TripDocument) -> some View {
        let start = TripDate.date(trip.startDate)
        return VStack(alignment: .leading, spacing: 10) {
            TripPlotSectionHeading(title: "여행 일정").accessibilityAddTraits(.isHeader)
            NavigationLink {
                ItineraryView(tripID: trip.id)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "list.bullet.rectangle").accessibilityHidden(true)
                    Text("일정·예비 목록 편집")
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
                }
            }
            .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
            .accessibilityIdentifier("openItinerary")

            TripPlotCard(padding: 0) {
                LazyVStack(spacing: 0) {
                    ForEach(trip.days.indices, id: \.self) { index in
                        let date = start.flatMap { TripDate.calendar.date(byAdding: .day, value: index, to: $0) }
                        let count = (trip.days[index]["items"] as? [Any])?.count ?? 0
                        if index > 0 { Divider().padding(.horizontal, 12) }
                        scheduleRow("\(index + 1)일차", date: date.map { formattedDate($0) }, count: count)
                            .accessibilityIdentifier("tripManagementDay-\(index + 1)")
                    }
                    if !trip.days.isEmpty { Divider().padding(.horizontal, 12) }
                    scheduleRow("예비 목록", date: nil, count: (trip.raw["reserveItems"] as? [Any])?.count ?? 0)
                        .accessibilityIdentifier("tripManagementReserve")
                }
            }
        }
    }

    private func scheduleRow(_ title: String, date: String?, count: Int) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(date ?? title).font(.subheadline.weight(.semibold).monospacedDigit())
                if date != nil { Text(title).font(.caption.weight(.semibold)).foregroundStyle(TripPlotTheme.secondaryText) }
            }
            Spacer(minLength: 0)
            Text("\(count)곳")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(count == 0 ? TripPlotTheme.secondaryText : accent)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(count == 0 ? TripPlotTheme.softSurface : selectedSurface, in: Capsule())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }

    private func managementActions(_ trip: TripDocument) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TripPlotSectionHeading(title: "백업 및 삭제").accessibilityAddTraits(.isHeader)
            TripPlotCard(padding: 0) {
                VStack(spacing: 0) {
                    NavigationLink {
                        TripBackupView(tripID: trip.id)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "square.and.arrow.up").foregroundStyle(accent).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("여행 백업").font(.subheadline.weight(.semibold))
                                Text("JSON 가져오기·내보내기").font(.caption).foregroundStyle(TripPlotTheme.secondaryText)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                .foregroundStyle(TripPlotTheme.secondaryText).accessibilityHidden(true)
                        }
                        .padding(14)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("tripManagementBackup")
                    Divider().padding(.horizontal, 14)
                    Button(role: .destructive) { deleting = true } label: {
                        Label("여행 삭제", systemImage: "trash")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(TripPlotTheme.danger)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 14)
                            .contentShape(Rectangle())
                    }
                    .confirmationDialog("이 여행을 삭제할까요?", isPresented: $deleting, titleVisibility: .visible) {
                        Button("여행 삭제", role: .destructive) {
                            do { try store.delete(trip); activeTrip = "" } catch { self.error = error.localizedDescription }
                        }
                    } message: { Text("이 여행과 해당 일정, 이 기기의 예약 파일이 삭제돼요.") }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func formattedDate(_ date: Date, includesYear: Bool = false) -> String {
        let short = Date.FormatStyle().month(.defaultDigits).day(.defaultDigits)
        var style = includesYear ? short.year() : short.weekday(.abbreviated)
        style.locale = Locale(identifier: "ko_KR")
        style.timeZone = TripDate.calendar.timeZone
        return date.formatted(style)
    }
}
