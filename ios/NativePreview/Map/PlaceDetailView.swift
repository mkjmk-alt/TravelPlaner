import SwiftUI
import NativeCore

struct PlaceDetailView:View {
    @EnvironmentObject private var store:NativeTripStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("native.activeTrip") private var activeTrip = ""
    let savedID:String
    @StateObject private var map=MapConfiguration.makeState()
    @State private var destination=false
    @State private var deleting=false
    @State private var showMap=false
    @State private var showsAddressCard = false
    @State private var showsBusinessDetails = false
    @State private var error:String?
    private var row:SavedPlaceDocument? { store.savedPlaces.first { $0.id==savedID } }
    var body:some View {
        ScrollView {
            if let row {
                let place = row.presentation(resolved: map.resolved)
                VStack(alignment:.leading,spacing:TripPlotTheme.sectionSpacing) {
                    TripPlotCard(accent: TripPlotRootTab.favorites.accent) {
                        VStack(alignment:.leading,spacing:12) {
                            HStack(spacing:12) {
                                Text(row.draft.emoji).font(.system(size:25)).frame(width:54,height:54)
                                    .background(TripPlotRootTab.favorites.selectedSurface,in:RoundedRectangle(cornerRadius:16,style:.continuous))
                                Text(place.name).font(.system(size:20,weight:.bold)).foregroundStyle(TripPlotTheme.primaryText)
                            }
                            if !place.address.isEmpty {
                                Label(place.address, systemImage: "mappin.and.ellipse")
                                    .font(.system(size: 13))
                                    .foregroundStyle(TripPlotTheme.secondaryText)
                                    .accessibilityIdentifier("savedPlaceDetailAddress")
                            }
                            if !row.draft.memo.isEmpty { Text(row.draft.memo).font(.system(size:14)).foregroundStyle(TripPlotTheme.primaryText) }
                            if let reference = place.reference {
                                if !reference.displayName.isEmpty && reference.displayName != place.name {
                                    Text(reference.displayName).font(.subheadline).foregroundStyle(TripPlotTheme.secondaryText)
                                }
                                if !reference.address.isEmpty && reference.address != place.address {
                                    Label(reference.address, systemImage: "map").font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                                }
                                ForEach(reference.attribution, id: \.self) { Text($0).font(.caption2) }
                                GooglePlacesAttribution()
                            } else if let id = row.googlePlaceID {
                                if map.loading {
                                    ProgressView("지도 정보 불러오는 중")
                                } else {
                                    Button("지도 정보 다시 조회") { Task { await map.select(placeID: id) } }
                                        .font(.subheadline.weight(.semibold))
                                }
                            }
                            Button {
                                showsBusinessDetails = true
                            } label: {
                                Label("장소 상세", systemImage: "info.circle")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(minHeight: 44)
                            }
                            .buttonStyle(.bordered)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .accessibilityIdentifier("savedBusinessDetails")
                        }
                    }
                    Button("지도에서 보기") {
                        showMap = true
                        focusMap(row)
                        if let id = row.googlePlaceID, place.reference == nil, !map.loading {
                            Task { await map.select(placeID: id) }
                        }
                    }
                    .buttonStyle(TripPlotPrimaryButtonStyle(accent:TripPlotRootTab.favorites.accent))
                    if showMap {
                        NativeMapPane(projection:TripMapProjection.make(trip:nil,saved:[row],resolved:map.resolved),command:map.cameraCommand)
                            .frame(height:260).clipShape(RoundedRectangle(cornerRadius:TripPlotTheme.cardRadius,style:.continuous))
                    }
                    if !place.address.isEmpty {
                        Button("현지어 목적지 카드", systemImage: "text.viewfinder") { showsAddressCard = true }
                            .buttonStyle(TripPlotPrimaryButtonStyle(accent: TripPlotRootTab.favorites.accent))
                    }
                    Button("일정에 추가") { destination=true }.buttonStyle(TripPlotPrimaryButtonStyle(accent:TripPlotRootTab.favorites.accent))
                    Button("저장 장소 삭제",role:.destructive) { deleting=true }
                        .font(.system(size:13,weight:.semibold)).frame(maxWidth:.infinity,alignment:.center).padding(.vertical,8)
                    if let error=error ?? map.error { Text(error).font(.system(size:12)).foregroundStyle(TripPlotTheme.danger) }
                }.padding(TripPlotTheme.pageInset).padding(.bottom,20).frame(maxWidth:.infinity,alignment:.leading)
            } else { Text("저장 장소가 삭제되었거나 변경되었습니다.").padding() }
        }.navigationTitle("장소 상세").navigationBarTitleDisplayMode(.inline)
            .background(TripPlotTheme.background)
            .tint(TripPlotRootTab.favorites.accent)
            .task(id: phase == .active ? row?.googlePlaceID : nil) {
                if phase == .active, let id = row?.googlePlaceID { await map.select(placeID: id) }
            }
            .onChange(of: map.selected?.placeID) { _ in
                if showMap, let row { focusMap(row) }
            }
            .sheet(isPresented: $showsAddressCard) {
                if let row {
                    let place = row.presentation(resolved: map.resolved)
                    DestinationAddressCard(title: place.name, address: place.address,
                                           country: place.reference?.area?.country ?? "",
                                           coordinate: row.googlePlaceID == nil ? Coordinate.from(item: row.payload) : nil,
                                           googleAttributions: row.draft.loc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                           ? place.reference?.attribution : nil)
                }
            }
            .sheet(isPresented: $showsBusinessDetails) {
                if let row {
                    let place = row.presentation(resolved: map.resolved)
                    BusinessPlaceDetailsView(
                        title: place.name, address: place.address,
                        placeID: BusinessPlaceDetailsView.googleID(in: row.payload), menuURL: row.draft.menuURL,
                        coordinate: Coordinate.from(item: row.payload), accent: TripPlotRootTab.favorites.accent
                    )
                }
            }
            .sheet(isPresented: $destination) {
                if let row {
                    let destinationID = store.trips.contains(where: { $0.id == activeTrip }) ? activeTrip : ""
                    ItineraryPlaceEditorView(tripID: destinationID, mode: .add(source: .saved(row), day: 0), map: map)
                }
            }
            .alert("저장 장소를 삭제할까요?",isPresented:$deleting) {
                Button("삭제",role:.destructive) { do { try store.deleteFavorite(id:savedID); dismiss() } catch { self.error=error.localizedDescription } }
                Button("취소",role:.cancel) {}
            } message: { Text("이미 복사한 여행 일정은 그대로 남습니다.") }
            .onDisappear { map.deactivate() }
            .onChange(of:phase) {if $0 == .background {map.deactivate()}}
    }
    private func focusMap(_ place: SavedPlaceDocument) {
        let projection = TripMapProjection.make(trip: nil, saved: [place], resolved: map.resolved)
        if let coordinate = projection.markers.first?.coordinate {
            map.focus(coordinate)
        }
    }
}

struct BusinessPlaceDetailsView: View {
    @Environment(\.dismiss) private var dismiss
    let title, address: String
    let placeID: String?
    let menuURL: String?
    var visitDate: String? = nil
    var visitTime = ""
    var coordinate: Coordinate? = nil
    let accent: Color

    @State private var details: GooglePlaceDetails?
    @State private var failed = false
    @State private var requestID = UUID()

    static func googleID(in item: [String: Any]) -> String? {
        for field in ["placeId", "googlePlaceId"] {
            if let id = (item[field] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               (1...1024).contains(id.unicodeScalars.count) { return id }
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: TripPlotTheme.sectionSpacing) {
                    header
                    if let details {
                        hoursCard(details)
                    } else if placeID == nil {
                        Text("Google 장소가 연결되어 있으면 영업시간을 조회할 수 있어요. 아래 지도 링크에서 이 장소를 찾아보세요.")
                            .font(.footnote)
                            .foregroundStyle(TripPlotTheme.secondaryText)
                            .accessibilityIdentifier("businessDetailsUnlinked")
                    } else if failed {
                        TripPlotEmptyState(title: "장소 정보를 불러오지 못했어요.",
                                           message: "연결 상태를 확인한 뒤 다시 조회할 수 있어요.",
                                           symbol: "wifi.exclamationmark", accent: accent,
                                           actionTitle: "다시 조회", action: { requestID = UUID() })
                    } else {
                        ProgressView("장소 정보 불러오는 중")
                    }
                    links
                    if let details {
                        if let attribution = details.attribution { Text(attribution).font(.caption2) }
                        GooglePlacesAttribution()
                    }
                }
                .padding(TripPlotTheme.pageInset)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("장소 상세")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("닫기") { dismiss() }
                }
            }
            .background(TripPlotTheme.softSurface)
        }
        .tint(accent)
        .interactiveDismissDisabled()
        .task(id: requestID) {
            guard let placeID else { return }
            failed = false
            do {
                let result = try await GooglePlacesClient.businessDetails(placeID: placeID)
                if !Task.isCancelled { details = result }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private var header: some View {
        TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 8) {
                let name = details?.name ?? ""
                Text((title == PlaceDraft.mapSelectionName || title.isEmpty) && !name.isEmpty ? name : title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                let location = details.map { $0.address.isEmpty ? address : $0.address } ?? address
                if !location.isEmpty {
                    Label(location, systemImage: "mappin")
                        .font(.subheadline).foregroundStyle(TripPlotTheme.secondaryText)
                        .textSelection(.enabled)
                }
                if let details {
                    switch details.status {
                    case .temporarilyClosed:
                        Label("임시 휴업", systemImage: "exclamationmark.circle")
                            .foregroundStyle(TripPlotTheme.danger)
                    case .permanentlyClosed:
                        Label("폐업", systemImage: "exclamationmark.circle")
                            .foregroundStyle(TripPlotTheme.danger)
                    case .operational, .unknown:
                        EmptyView()
                    }
                    if let priceLevel = details.priceLevel {
                        Label("가격대 · \(priceLevel)", systemImage: "banknote")
                            .font(.subheadline).foregroundStyle(TripPlotTheme.secondaryText)
                    }
                }
            }
        }
    }

    private func hoursCard(_ details: GooglePlaceDetails) -> some View {
        TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 10) {
                TripPlotCardHeading(title: "영업시간", symbol: "clock", accent: accent)
                if let visitDate, !visitTime.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("방문 예정 · \(visitDate) \(visitTime)").font(.caption)
                        Text(visitAvailability(details, on: visitDate)).font(.subheadline.weight(.semibold))
                    }
                    .accessibilityIdentifier("businessVisitAvailability")
                }
                if !details.regularHours.isEmpty {
                    hoursList("요일별 정규 영업시간", details.regularHours)
                }
                if !details.currentHours.isEmpty, details.regularHours != details.currentHours || details.hasExceptionalHours {
                    hoursList("향후 7일 영업시간 · 임시 변경 포함", details.currentHours)
                }
                if details.regularHours.isEmpty && details.currentHours.isEmpty {
                    Text("등록된 영업시간이 없어요.").font(.subheadline).foregroundStyle(TripPlotTheme.secondaryText)
                }
            }
        }
        .accessibilityIdentifier("businessHoursCard")
    }

    private func hoursList(_ title: String, _ entries: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(TripPlotTheme.secondaryText)
            ForEach(entries.indices, id: \.self) { index in
                Text(entries[index]).font(.subheadline)
            }
        }
    }

    private func visitAvailability(_ details: GooglePlaceDetails, on date: String) -> String {
        switch details.status {
        case .temporarilyClosed: return "현재 임시 휴업 중이에요. 방문 전 확인해 주세요."
        case .permanentlyClosed: return "폐업으로 표시돼요."
        case .operational, .unknown: break
        }
        switch details.visitHours?.availability(date: date, time: visitTime) {
        case .current(let open): return open ? "등록된 운영시간 내" : "등록된 운영시간 밖"
        case .regular(let open): return open ? "정규 운영시간 내 · 특별 운영시간 미확인" : "정규 운영시간 밖 · 특별 운영시간 미확인"
        case nil: return "이 날짜의 영업 여부를 확인할 수 없어요."
        }
    }

    private var links: some View {
        TripPlotCard(padding: 14) {
            VStack(alignment: .leading, spacing: 14) {
                if let phone = details?.phone {
                    let number = phone.filter { $0.isASCII && ($0.isNumber || $0 == "+") }
                    if let url = URL(string: "tel:\(number)"), !number.isEmpty {
                        Link(destination: url) { Label(phone, systemImage: "phone") }
                    }
                }
                if let website = details?.website {
                    Link(destination: website) { Label("공식 웹사이트", systemImage: "globe") }
                }
                if let link = PlaceDraft.webURL(menuURL) {
                    Link(destination: link) { Label("저장한 메뉴 링크", systemImage: "menucard") }
                }
                if let mapsURL {
                    Link(destination: mapsURL) { Label("Google 지도에서 보기", systemImage: "map") }
                        .accessibilityIdentifier("businessMapsLink")
                }
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var mapsURL: URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.google.com"
        components.path = "/maps/search/"
        let query: String
        if placeID == nil, let coordinate {
            query = "\(coordinate.latitude),\(coordinate.longitude)"
        } else {
            query = [details?.name ?? title, details?.address ?? address].filter { !$0.isEmpty }.joined(separator: " ")
        }
        var items = [URLQueryItem(name: "api", value: "1"), URLQueryItem(name: "query", value: query)]
        if let placeID { items.append(URLQueryItem(name: "query_place_id", value: placeID)) }
        components.queryItems = items
        return components.url
    }
}

struct GooglePlacesAttribution:View {
    @Environment(\.colorScheme) private var scheme
    private var logo:UIImage? {
        let name=scheme == .dark ? "build-with-google-white" : "build-with-google-black"
        let paths=Bundle.main.urls(forResourcesWithExtension:"bundle",subdirectory:nil) ?? []
        for path in paths {
            if let bundle=Bundle(url:path),let nested=bundle.url(forResource:"GooglePlaces",withExtension:"bundle"),let resources=Bundle(url:nested),
               let image=UIImage(named:name,in:resources,compatibleWith:nil) { return image }
            if let bundle=Bundle(url:path),let image=UIImage(named:name,in:bundle,compatibleWith:nil) { return image }
        }
        return nil
    }
    var body:some View {
        if let logo { Image(uiImage:logo).resizable().scaledToFit().frame(height:18).accessibilityLabel("Google Maps") }
        else { Text("Google Maps").font(.caption) }
    }
}
