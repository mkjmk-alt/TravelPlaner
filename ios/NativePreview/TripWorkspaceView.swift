import SwiftUI
import NativeCore

private enum WorkspaceRouteMode:String,CaseIterable,Identifiable {
    case straight,road
    var id:String { rawValue }
}
private enum WorkspaceTravelMode:String,CaseIterable,Identifiable {
    case driving,walking
    var id:String { rawValue }
    var apiValue:GoogleRoutesClient.TravelMode { self == .walking ? .walking:.driving }
    var title:String { self == .walking ? "도보":"자동차" }
}
private enum WorkspaceSheet:Identifiable {
    case editPlace(ItineraryPlaceEditTarget)
    case addPlace(UUID, ItineraryPlaceSource)
    case openNearby
    var id:String {
        switch self {
        case .editPlace(let target): "edit-place-\(target.id)"
        case .addPlace(let id, _): "add-place-\(id.uuidString)"
        case .openNearby: "open-nearby"
        }
    }
}

struct TripWorkspaceView:View {
    @EnvironmentObject private var store:NativeTripStore
    @EnvironmentObject private var account: NativeAccountStore
    @Environment(\.scenePhase) private var phase
    let tripID:String
    @StateObject private var map=MapConfiguration.makeState()
    @State private var ratio:Double
    @State private var interior:Double
    @State private var selected:Int
    @State private var showsAllDays: Bool
    @State private var scrollToken:String
    @State private var dragStart:Double?
    @State private var isResizingSplit=false
    @GestureState private var dragTranslation:CGFloat=0
    @State private var focusedToken:String?
    @State private var highlightedItem: ItemKey?
    @State private var pendingTimelineFocus: (command: UUID, item: ItemKey)?
    @State private var needsItineraryFit = false
    @State private var placeFocusTask: Task<Void, Never>?
    @State private var placeFocusError: String?
    @State private var sheet:WorkspaceSheet?
    @State private var searchQuery=""
    @State private var selectedSearchPlace:MapSearchPlace?
    @State private var pinnedCoordinate:Coordinate?
    @State private var cameraValues:[Double]
    @State private var searchBarHeight: CGFloat = 52
    @State private var routeMode:WorkspaceRouteMode
    @State private var travelMode:WorkspaceTravelMode
    @State private var roadRoutes: [String: RoadRoute] = [:]
    @State private var showRouteWarnings = false
    @State private var roadRoutesKey: String?
    @State private var routeLoading=false
    @State private var routeStatus=""
    private let dividerHeight: CGFloat = 44
    private let dividerWidth: CGFloat = 68
    private let searchTopPadding: CGFloat = 10
    init(tripID:String) {
        self.tripID=tripID
        let prefs=UserDefaults.standard, key="workspace.\(tripID)."
        _ratio=State(initialValue:SplitLayout.commit(prefs.object(forKey:key+"ratio") as? Double ?? 0.5))
        _interior=State(initialValue:SplitLayout.restore(prefs.object(forKey:key+"interior") as? Double ?? 0.5))
        _selected=State(initialValue:prefs.object(forKey:key+"day") as? Int ?? 1)
        _showsAllDays = State(initialValue: prefs.bool(forKey: key + "showsAllDays"))
        _scrollToken=State(initialValue:prefs.string(forKey:key+"scroll") ?? "")
        _cameraValues=State(initialValue:prefs.array(forKey:key+"camera") as? [Double] ?? [])
        _routeMode=State(initialValue:WorkspaceRouteMode(rawValue:prefs.string(forKey:key+"routeMode") ?? "") ?? .straight)
        _travelMode=State(initialValue:WorkspaceTravelMode(rawValue:prefs.string(forKey:key+"travelMode") ?? "") ?? .driving)
    }
    private var trip:TripDocument? { store.trips.first {$0.id==tripID} }
    private var scheduleSection: ScheduleSection { selected == 0 ? .reserve : .day(selected) }
    private var visibleSections: [ScheduleSection] {
        showsAllDays ? (trip?.days.indices.map { .day($0 + 1) } ?? []) : [scheduleSection]
    }
    private var projection: MapProjection {
        TripMapProjection.make(trip: trip, saved: [], resolved: map.resolved, sections: visibleSections)
    }
    private var references: [String] {
        let sections = visibleSections
        let prioritized = sections.contains(scheduleSection)
            ? [scheduleSection] + sections.filter { $0 != scheduleSection }
            : sections
        return TripMapProjection.googlePlaceIDs(trip: trip, saved: [], sections: prioritized, inVisitOrder: true)
    }
    private var selectedRouteLegs: [MapRouteLeg] {
        projection.routes.filter { $0.day == selected }.flatMap(\.legs)
    }

    @ViewBuilder private var koreanDirections: some View {
        let legs = selectedRouteLegs.filter(\.requiresExternalDirections)
        if !legs.isEmpty {
            Text("한국 구간 \(legs.count)개는 Google 길찾기가 지원되지 않아 점선으로 표시합니다. 조회 한도는 차감되지 않습니다.")
            if legs.contains(where: { $0.kakaoDirectionsURL(walking: travelMode == .walking) != nil }) {
                Menu("카카오맵에서 \(travelMode.title) 길찾기") {
                    ForEach(legs, id: \.destination.key) { leg in
                        if let url = leg.kakaoDirectionsURL(walking: travelMode == .walking) {
                            Link("\(leg.origin.label) → \(leg.destination.label)", destination: url)
                        }
                    }
                }
            }
        }
    }

    private var routeTaskKey: String {
        let legs = selectedRouteLegs.map { leg in
            let from = leg.origin.coordinate
            let to = leg.destination.coordinate
            return "\(leg.destination.key)@\(from.latitude),\(from.longitude)>\(to.latitude),\(to.longitude)"
        }
        return "\(routeMode.rawValue)|\(travelMode.rawValue)|\(selected)|\(ratio > 0)|\(phase == .active)|\(account.userID ?? "")|\(legs)"
    }
    var body:some View {
        let sections = visibleSections
        let groups = trip.map { trip in sections.map { ItineraryDayGroup(section: $0, trip: trip) } } ?? []
        let labels = Dictionary(groups.flatMap { group in
            (try? group.rows.get())?.compactMap { row in
                row.key.map { key in
                    let label = ItineraryMapMarkers.Label(
                        day: showsAllDays ? group.section.token : nil,
                        number: row.number
                    )
                    return (key, label)
                }
            } ?? []
        }, uniquingKeysWith: { first, _ in first })
        let highlight = highlightedItem.flatMap { labels[$0] == nil ? nil : $0 }
        let itineraryMarkers = ItineraryMapMarkers(labels: labels, highlighted: highlight)
        let visibleMap = projection
        let activeReferences = phase == .active ? references : []
        GeometryReader { geometry in
            let horizontal=SplitLayout.isHorizontal(width:geometry.size.width,height:geometry.size.height)
            let extent = max(0, horizontal ? geometry.size.width - dividerWidth : geometry.size.height - dividerHeight)
            let previewRatio=dragStart.map {
                SplitLayout.resize(startRatio:$0,delta:Double(dragTranslation),extent:Double(extent))
            } ?? ratio
            if horizontal {
                HStack(spacing:0) {
                    mapPane(projection: visibleMap, bottomInset: 0, active: previewRatio > 0, itineraryMarkers: itineraryMarkers)
                        .frame(width:extent*previewRatio).contentShape(Rectangle()).clipped().allowsHitTesting(previewRatio>0).accessibilityHidden(previewRatio==0)
                    divider(horizontal:true,extent:extent)
                    ItineraryContent(tripID:tripID,selected:$selected,showsAllDays:$showsAllDays,scrollToken:$scrollToken,groups:groups,onShowMap:showMap,focusedToken:focusedToken,highlightedItem:highlight,map:map)
                        .frame(width:extent*(1-previewRatio)).contentShape(Rectangle()).clipped().allowsHitTesting(previewRatio<1).accessibilityHidden(previewRatio==1)
                }
            } else {
                let mapHeight = extent * previewRatio
                let listHeight = extent - mapHeight
                // Keep the SDK canvas and its padding stable while the divider moves.
                let mapBottomInset = ratio > 0 ? max(0, geometry.size.height - extent * ratio) : 0
                ZStack(alignment:.top) {
                    mapPane(projection: visibleMap, bottomInset: mapBottomInset, active: ratio > 0, itineraryMarkers: itineraryMarkers)
                        .frame(maxWidth:.infinity).frame(height:geometry.size.height)
                        .contentShape(Rectangle()).clipped().allowsHitTesting(mapHeight>0).accessibilityHidden(mapHeight==0)
                    VStack(spacing:0) {
                        Color.clear.frame(height: mapHeight)
                            .allowsHitTesting(false).accessibilityHidden(true)
                        divider(horizontal:false,extent:extent)
                            .frame(maxWidth: .infinity)
                        ItineraryContent(tripID:tripID,selected:$selected,showsAllDays:$showsAllDays,scrollToken:$scrollToken,groups:groups,onShowMap:showMap,focusedToken:focusedToken,highlightedItem:highlight,map:map)
                            .frame(height:listHeight)
                            .background(TripPlotTheme.background)
                            .contentShape(Rectangle()).clipped()
                            .allowsHitTesting(listHeight>0).accessibilityHidden(listHeight==0)
                    }
                }
                .frame(maxWidth:.infinity).frame(height:geometry.size.height,alignment:.top)
            }
        }
            .background(TripPlotTheme.background)
            .tint(TripPlotRootTab.trips.accent)
            .navigationTitle(trip?.isCollaborativeCopy == true ? "일정·지도 · 공동 편집본" : "일정·지도").navigationBarTitleDisplayMode(.inline)
            .onAppear {
                selected = min(max(0, selected), trip?.dayCount ?? 1)
                if cameraValues.isEmpty {
                    needsItineraryFit = true
                    fitVisibleItineraryIfNeeded()
                }
            }
            .onChange(of: sections) { _ in
                needsItineraryFit = true
                fitVisibleItineraryIfNeeded()
            }
            .onChange(of: visibleMap.markers.map(\.coordinate)) { _ in fitVisibleItineraryIfNeeded() }
            .onChange(of: ratio > 0) { visible in
                if visible { fitVisibleItineraryIfNeeded() }
            }
            .task(id: activeReferences) {
                guard !activeReferences.isEmpty else { return }
                await map.resolveReferences(activeReferences, prioritizeItinerary: true)
            }
            .task(id:routeTaskKey) { await resolveRoadRoutes() }
            .onChange(of:selected) {
                if !showsAllDays { clearItineraryFocus() }
                UserDefaults.standard.set($0,forKey:"workspace.\(tripID).day")
            }
            .onChange(of: showsAllDays) { value in
                clearItineraryFocus()
                UserDefaults.standard.set(value, forKey: "workspace.\(tripID).showsAllDays")
            }
            .onChange(of:scrollToken) { UserDefaults.standard.set($0,forKey:"workspace.\(tripID).scroll") }
            .onChange(of:routeMode) { UserDefaults.standard.set($0.rawValue,forKey:"workspace.\(tripID).routeMode") }
            .onChange(of:travelMode) { UserDefaults.standard.set($0.rawValue,forKey:"workspace.\(tripID).travelMode") }
            .onChange(of:phase) { phase in
                if phase == .background {
                    placeFocusTask?.cancel()
                    pendingTimelineFocus = nil
                    map.deactivate()
                }
            }
            .onDisappear {
                placeFocusTask?.cancel()
                pendingTimelineFocus = nil
                saveRatio()
                map.deactivate()
            }
            .onChange(of:searchQuery) { value in
                guard value != selectedSearchPlace?.name else { return }
                if selectedSearchPlace != nil { selectedSearchPlace=nil }
                map.search(value)
            }
            .sheet(item:$sheet, onDismiss:clearMapSelection) { destination in
                switch destination {
                case .editPlace(let target):
                    ItineraryPlaceEditorView(tripID: target.tripID, mode: target.mode, map: map) { selected = $0 }
                case .addPlace(_, let source):
                    ItineraryPlaceEditorView(tripID:tripID,mode:.add(source:source,day:selected),map:map) { selected = $0 }
                case .openNearby:
                    OpenNearbyPlacesView(tripID: tripID, day: selected, map: map) { selected = $0 }
                }
            }
            .alert("지도에서 위치를 열 수 없어요", isPresented: Binding(
                get: { placeFocusError != nil }, set: { if !$0 { placeFocusError = nil } }
            )) {
                Button("확인", role: .cancel) { placeFocusError = nil }
            } message: {
                Text(placeFocusError ?? "")
            }
    }
    private func mapPane(projection: MapProjection, bottomInset: CGFloat, active: Bool, itineraryMarkers: ItineraryMapMarkers) -> some View {
        let routes = roadRoutesKey == routeTaskKey ? roadRoutes : cachedRoadRoutes()
        let paths = routes.mapValues(\.path)
        let notices = RoadRoute.notices(routes.keys.sorted().compactMap { routes[$0] }, walking: travelMode == .walking)
        return ZStack(alignment:.top) {
            NativeMapPane(projection:projection,command:map.cameraCommand,routePaths:paths,topInset:searchBarHeight + searchTopPadding,bottomInset:bottomInset,searchPlace:selectedSearchPlace,pinnedCoordinate:pinnedCoordinate,itineraryMarkers:itineraryMarkers,active:active,onSelect:selectMarker,onSelectPOI:selectMapPOI,onLongPress:selectMapCoordinate,onTapMap:clearItineraryFocus,initialCamera:MapCameraSnapshot(values:cameraValues),onCameraIdle:{snapshot in
                guard !isResizingSplit else { return }
                cameraValues=snapshot.values;UserDefaults.standard.set(snapshot.values,forKey:"workspace.\(tripID).camera")
            },onCameraCommandApplied:timelineCameraApplied,onCameraGesture:{ needsItineraryFit = false })
            VStack {
                MapSearchOverlay(query:$searchQuery,results:map.results,loading:map.loading,error:map.error,selectedPlaceName:selectedSearchPlace?.name,onSearch:{map.search(searchQuery)},onSelect:selectPrediction)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        if searchQuery.isEmpty { searchBarHeight = height }
                    }
                if let first = notices.first, searchQuery.isEmpty {
                    Button { showRouteWarnings = true } label: {
                        Label(notices.count > 1 ? "\(first) 외 \(notices.count - 1)건" : first, systemImage: "exclamationmark.triangle")
                            .font(.caption).lineLimit(2).multilineTextAlignment(.leading)
                            .padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .foregroundStyle(.primary)
                    .alert("경로 안내", isPresented: $showRouteWarnings) {
                        Button("확인", role: .cancel) {}
                    } message: { Text(notices.joined(separator: "\n\n")) }
                }
                Spacer(minLength:0)
            }
            .padding(.horizontal,12).padding(.top, searchTopPadding)
        }
        .clipped()
    }
    private func cachedRoadRoutes() -> [String: RoadRoute] {
        guard routeMode == .road, ratio > 0, phase == .active, let userID = account.userID else { return [:] }
        var paths: [String: RoadRoute] = [:]
        for leg in selectedRouteLegs {
            paths[leg.destination.key] = GoogleRoutesClient.shared.cachedRoute(
                from: leg.origin.coordinate, to: leg.destination.coordinate,
                travelMode: travelMode.apiValue, userID: userID
            )
        }
        return paths
    }

    private func resolveRoadRoutes() async {
        guard !Task.isCancelled else { return }
        let requestKey = routeTaskKey
        roadRoutesKey = nil
        roadRoutes = cachedRoadRoutes()
        routeStatus = ""
        routeLoading = false
        guard routeMode == .road else { return }
        guard ratio > 0,phase == .active else { routeStatus="지도를 열면 도로 경로를 불러옵니다.";return }
        guard selected > 0 else { routeStatus="예비 목록에는 경로를 표시하지 않습니다.";return }
        let allLegs = selectedRouteLegs
        guard !allLegs.isEmpty else { routeStatus="경로를 보려면 위치가 있는 장소를 2개 이상 추가해주세요.";return }
        let legs = allLegs.filter { !$0.requiresExternalDirections }
        guard !legs.isEmpty else { return }
        guard let userID = account.userID else {
            routeStatus = "로그인하면 실제 길을 계산할 수 있어요. 지금은 직선으로 연결합니다."
            return
        }

        let mode = travelMode.apiValue
        roadRoutesKey = requestKey
        let uncached = legs.filter { roadRoutes[$0.destination.key] == nil }
        routeLoading = !uncached.isEmpty
        var stopped: RoadRouteError?
        await ItineraryRoadRoutes.load(uncached, resolve: { leg in
            guard account.userID == userID else { throw CancellationError() }
            return try await GoogleRoutesClient.shared.route(
                from: leg.origin.coordinate, to: leg.destination.coordinate,
                travelMode: mode, account: account
            )
        }) { leg, result in
            guard requestKey == routeTaskKey else { return false }
            switch result {
            case .success(let route):
                roadRoutes[leg.destination.key] = route
            case .failure(let error):
                let reason = error as? RoadRouteError ?? .unavailable
                if reason != .noRoute && stopped == nil { stopped = reason }
            }
            return stopped == nil
        }

        guard !Task.isCancelled, requestKey == routeTaskKey else { return }
        routeLoading = false
        let fallbackCount = legs.count - roadRoutes.count
        if let stopped {
            routeStatus = "\(stopped.localizedDescription) 나머지 구간은 직선으로 연결합니다."
        } else if fallbackCount > 0 {
            routeStatus = "\(fallbackCount)개 구간은 길을 찾지 못해 직선으로 연결합니다."
        } else {
            routeStatus = "선택한 일차의 경로 \(roadRoutes.count)개 구간을 표시합니다."
        }
    }
    private func divider(horizontal:Bool,extent:Double)->some View {
        let layout=horizontal ? AnyLayout(VStackLayout(spacing:0)):AnyLayout(HStackLayout(spacing:0))
        return layout {
            Menu {
                Button("전체 장소 보기",systemImage:"arrow.up.left.and.arrow.down.right") {
                    needsItineraryFit = false
                    clearItineraryFocus()
                    map.fit(projection.markers.map(\.coordinate))
                }
                Button("현재 위치",systemImage:"location") {
                    needsItineraryFit = false
                    Task { await map.locate() }
                }
                Button("지금 영업 중", systemImage: "clock.badge.checkmark") { sheet = .openNearby }
                Divider()
                Picker("경로",selection:$routeMode) {
                    Text("직선 연결").tag(WorkspaceRouteMode.straight)
                    Text("실제 길").tag(WorkspaceRouteMode.road)
                }.accessibilityIdentifier("mapRouteMode")
                if routeMode == .road {
                    Picker("이동 방법",selection:$travelMode) {
                        Text("자동차").tag(WorkspaceTravelMode.driving)
                        Text("도보").tag(WorkspaceTravelMode.walking)
                    }
                    koreanDirections
                    if routeLoading {
                        Text("경로 계산 중…")
                    } else if !routeStatus.isEmpty {
                        Text(routeStatus)
                            .foregroundStyle(routeStatus.contains("못") || routeStatus.contains("필요") ? Color.orange:Color.secondary)
                            .accessibilityIdentifier("roadRouteStatus")
                    }
                }
                if projection.unlocatedItemCount>0 {
                    Button("위치 미확인 \(projection.unlocatedItemCount)곳 · 다시 조회",systemImage:"mappin.and.ellipse") {
                        Task { await map.resolveReferences(references, prioritizeItinerary: true) }
                    }
                }
                if let error=map.error {
                    Text(error).foregroundStyle(.red)
                }
            } label: {
                dividerActionLabel("지도 도구",systemImage:"ellipsis.circle",sideToolbar:horizontal)
            }.accessibilityLabel("지도 도구").accessibilityIdentifier("mapTools")
            Button { setRatio(SplitLayout.restore(interior)) } label:{dividerActionLabel("분할 복원",systemImage:"rectangle.split.2x1",sideToolbar:horizontal)}.accessibilityLabel("분할 복원").accessibilityIdentifier("splitRestore")
            HStack(spacing:4) {
                Image(systemName:"line.3.horizontal")
                Text("크기 조절").font(.system(size:9,weight:.medium)).lineLimit(1).minimumScaleFactor(0.65)
            }
                .frame(maxWidth:horizontal ? 68:.infinity,maxHeight:horizontal ? .infinity:44).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:1)
                    .updating($dragTranslation) { value,state,_ in state=horizontal ? value.translation.width:value.translation.height }
                    .onChanged { value in
                        if dragStart==nil {dragStart=ratio;isResizingSplit=true}
                        if horizontal {
                            ratio=SplitLayout.resize(startRatio:dragStart!,delta:value.translation.width,extent:extent)
                        }
                    }
                    .onEnded { value in
                        let start=dragStart ?? ratio
                        let target=SplitLayout.resize(startRatio:start,delta:horizontal ? value.translation.width:value.translation.height,extent:extent)
                        dragStart=nil;isResizingSplit=false;setRatio(target)
                    })
                .accessibilityElement().accessibilityLabel("지도와 일정 크기 조절").accessibilityValue("지도 \(Int((ratio*100).rounded()))%")
                .accessibilityIdentifier("splitHandle")
                .accessibilityAdjustableAction { direction in setRatio(SplitLayout.commit(ratio+(direction == .increment ? 0.1:-0.1))) }
            Button { setRatio(1) } label:{dividerActionLabel("전체 지도",systemImage:"map",sideToolbar:horizontal)}.accessibilityLabel("지도 전체 화면").accessibilityIdentifier("splitMapFull")
            Button { setRatio(0) } label:{dividerActionLabel("전체 일정",systemImage:"list.bullet",sideToolbar:horizontal)}.accessibilityLabel("일정 전체 화면").accessibilityIdentifier("splitListFull")
        }.frame(width:horizontal ? dividerWidth:nil,height:horizontal ? nil:dividerHeight).background(TripPlotTheme.softSurface)
    }
    @ViewBuilder private func dividerActionLabel(_ title:String,systemImage:String,sideToolbar:Bool)->some View {
        if sideToolbar {
            VStack(spacing:2) {
                Image(systemName:systemImage).font(.system(size:14))
                Text(title).font(.system(size:8,weight:.medium)).lineLimit(1).minimumScaleFactor(0.65)
            }.frame(width:dividerWidth,height:48)
        } else {
            HStack(spacing:3) {
                Image(systemName:systemImage).font(.system(size:13))
                Text(title).font(.system(size:9,weight:.medium)).lineLimit(1).minimumScaleFactor(0.65)
            }.frame(maxWidth:.infinity,minHeight:dividerHeight)
        }
    }
    private func setRatio(_ value:Double) { ratio=SplitLayout.commit(value); if ratio>0 && ratio<1 {interior=ratio}; saveRatio() }
    private func saveRatio() { let prefs=UserDefaults.standard; prefs.set(ratio,forKey:"workspace.\(tripID).ratio"); prefs.set(interior,forKey:"workspace.\(tripID).interior") }
    private func fitVisibleItineraryIfNeeded() {
        guard needsItineraryFit, ratio > 0 else { return }
        let coordinates = Array(Set(projection.markers.map(\.coordinate)))
        guard !coordinates.isEmpty else { return }
        needsItineraryFit = false
        map.fit(coordinates)
    }

    private func showMap(_ key: ItemKey, in section: ScheduleSection) {
        placeFocusTask?.cancel()
        pendingTimelineFocus = nil
        guard MapConfiguration.key != nil else {
            placeFocusError = "지도 연결을 확인해주세요."
            return
        }
        if let marker = projection.markers.first(where: { $0.itemKey == key }) {
            focusPlace(key, in: section, at: marker.coordinate)
            return
        }

        let day = selected
        let item = trip.flatMap { try? TripSchedule.items(in: section, trip: $0) }?.first { row in
            row["id"].flatMap { try? ItemKey(json: $0) } == key
        }
        guard let id = item.flatMap(PlacePresentation.googlePlaceID(in:)) else {
            placeFocusError = "이 장소에 저장된 지도 위치가 없어요."
            return
        }
        placeFocusTask = Task {
            let place = await map.resolveReference(id)
            guard !Task.isCancelled, selected == day else { return }
            if let place { focusPlace(key, in: section, at: place.coordinate) }
            else { placeFocusError = "장소 위치를 가져오지 못했어요. 연결을 확인한 후 다시 눌러주세요." }
        }
    }

    private func focusPlace(_ item: ItemKey, in section: ScheduleSection, at coordinate: Coordinate) {
        needsItineraryFit = false
        if showsAllDays { selected = section.token }
        if ratio == 0 { setRatio(SplitLayout.restore(interior)) }
        map.focus(coordinate)
        if let command = map.cameraCommand { pendingTimelineFocus = (command.id, item) }
    }
    private func timelineCameraApplied(_ command: UUID) {
        guard let focus = pendingTimelineFocus, focus.command == command, map.cameraCommand?.id == command else { return }
        highlightedItem = focus.item
        pendingTimelineFocus = nil
    }
    private func selectMarker(_ marker:MapMarker) {
        guard sheet == nil, let trip, let target = ItineraryPlaceEditTarget(marker: marker, trip: trip) else { return }
        dismissEditingKeyboard()
        placeFocusTask?.cancel()
        pendingTimelineFocus = nil
        selected = target.section.token
        highlightedItem = target.key
        focusedToken = target.key.token
        sheet = .editPlace(target)
    }
    private func selectPrediction(_ prediction:PlacePrediction) {
        Task {
            await map.select(placeID:prediction.placeID)
            guard sheet == nil,let details=map.selected,details.placeID==prediction.placeID else { return }
            let place=MapSearchPlace(placeID:details.placeID,name:details.displayName.isEmpty ? prediction.text:details.displayName,address:details.address,coordinate:details.coordinate)
            presentGooglePlace(place)
        }
    }
    private func selectMapPOI(_ place:MapSearchPlace) {
        guard sheet == nil else { return }
        map.cancelSearch()
        presentGooglePlace(place)
    }
    private func presentGooglePlace(_ place: MapSearchPlace) {
        needsItineraryFit = false
        dismissEditingKeyboard()
        selectedSearchPlace = place
        searchQuery = place.name
        map.focus(place.coordinate)
        sheet = .addPlace(UUID(), .google(place))
    }
    private func selectMapCoordinate(_ coordinate:Coordinate) {
        guard sheet == nil else { return }
        dismissEditingKeyboard()
        selectedSearchPlace = nil
        searchQuery = ""
        map.cancelSearch()
        pinnedCoordinate = coordinate
        sheet = .addPlace(UUID(), .pin(coordinate))
    }
    private func clearItineraryFocus() {
        placeFocusTask?.cancel()
        pendingTimelineFocus = nil
        highlightedItem = nil
    }

    private func clearMapSelection() {
        guard selectedSearchPlace != nil || pinnedCoordinate != nil else { return }
        selectedSearchPlace = nil
        pinnedCoordinate = nil
        searchQuery = ""
        map.cancelSearch()
    }
}
