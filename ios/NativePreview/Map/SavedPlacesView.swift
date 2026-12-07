import SwiftUI
import NativeCore

struct SavedPlacesView: View {
    @EnvironmentObject private var store: NativeTripStore
    @Environment(\.scenePhase) private var scenePhase
    @Binding var activeTrip: String
    let isActive: Bool
    @StateObject private var map = MapConfiguration.makeState()
    @State private var adding = false
    @State private var searchingMap = false
    @State private var query = ""
    @State private var lookedUpAreas: [String: PlaceArea] = [:]
    @State private var coordinateAreas: [SavedPlaceCoordinate: PlaceArea] = [:]
    @State private var expansion: [SavedPlaceGroupKey: Bool] = [:]

    private var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var referenceIDs: [String] {
        guard isActive, scenePhase == .active else { return [] }
        return Array(Set(store.savedPlaces.compactMap { row in
            guard let id = row.googlePlaceID else { return nil }
            let stored = SavedPlaceGrouping.storedArea(row.payload)
            let needsArea = (stored.country == nil || stored.region == nil) && lookedUpAreas[id] == nil
            let local = row.presentation(resolved: [:])
            return needsArea || local.name == PlaceDraft.mapSelectionName || local.address.isEmpty ? id : nil
        })).sorted()
    }
    private var groups: [SavedPlaceCountryGroup] {
        typealias Regions = [String: [SavedPlaceDocument]]
        var countries: [String: Regions] = [:]
        for row in store.savedPlaces {
            let geocoded = SavedPlaceCoordinate(row).flatMap { coordinateAreas[$0] }
            let area = SavedPlaceGrouping.area(row, resolved: lookedUpAreas, geocoded: geocoded)
            let country = area.country ?? "나라 미분류"
            let region = area.region ?? "지역 미분류"
            let place = row.presentation(resolved: map.resolved)
            guard search.isEmpty || [place.name, place.address, row.draft.memo, country, region]
                .contains(where: { $0.localizedCaseInsensitiveContains(search) }) else { continue }
            countries[country, default: [:]][region, default: []].append(row)
        }
        return countries.keys.sorted(by: SavedPlaceGrouping.groupOrder).map { country in
            let regions = countries[country] ?? [:]
            return SavedPlaceCountryGroup(name: country, regions: regions.keys.sorted(by: SavedPlaceGrouping.groupOrder).map {
                SavedPlaceRegionGroup(name: $0, places: regions[$0] ?? [])
            })
        }
    }

    private var coordinatesToClassify: [SavedPlaceCoordinate] {
        guard isActive, scenePhase == .active else { return [] }
        return store.savedPlaces.compactMap { row in
            guard row.googlePlaceID == nil else { return nil }
            let area = SavedPlaceGrouping.area(row, resolved: [:])
            guard area.country == nil || area.region == nil else { return nil }
            return SavedPlaceCoordinate(row)
        }
    }

    var body: some View {
        let visibleGroups = groups
        let coordinates = coordinatesToClassify
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: TripPlotTheme.sectionSpacing) {
                    TripPlotSectionHeading(title: "저장", subtitle: "다시 가고 싶은 장소를 모아보세요.")

                    HStack(spacing: 9) {
                        Image(systemName: "magnifyingglass").foregroundStyle(TripPlotTheme.secondaryText)
                        TextField("장소·주소·나라·지역 검색", text: $query)
                            .font(.system(size: 14))
                            .accessibilityIdentifier("savedPlaceSearch")
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(TripPlotTheme.secondaryText) }
                                .accessibilityLabel("검색어 지우기")
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 13)
                    .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: TripPlotTheme.controlRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: TripPlotTheme.controlRadius).stroke(TripPlotTheme.border, lineWidth: 1))

                    HStack(spacing: 10) {
                        Button { searchingMap = true } label: { Label("지도에서 검색", systemImage: "map") }
                            .buttonStyle(TripPlotPrimaryButtonStyle(accent: TripPlotRootTab.favorites.accent))
                            .accessibilityIdentifier("savedPlaceSearchMap")
                        Button { adding = true } label: { Label("직접 등록", systemImage: "plus") }
                            .buttonStyle(TripPlotPrimaryButtonStyle(accent: TripPlotTheme.slate))
                            .accessibilityIdentifier("savedPlaceAddManual")
                    }

                    if let error = store.savedLoadError {
                        TripPlotCard(accent: TripPlotTheme.danger) {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("저장 장소를 불러오지 못했어요", systemImage: "exclamationmark.triangle.fill")
                                    .font(.system(size: 14, weight: .bold)).foregroundStyle(TripPlotTheme.danger)
                                Text(error).font(.system(size: 12)).foregroundStyle(TripPlotTheme.secondaryText)
                                Button("다시 불러오기", action: store.reloadSavedPlaces)
                                    .buttonStyle(TripPlotPrimaryButtonStyle(accent: TripPlotTheme.danger))
                            }
                        }
                    } else if store.savedPlaces.isEmpty {
                        TripPlotEmptyState(
                            title: "저장한 장소가 없습니다",
                            message: "지도에서 장소를 검색하거나 이름과 메모를 직접 입력해 저장할 수 있어요.",
                            symbol: "heart",
                            accent: TripPlotRootTab.favorites.accent,
                            actionTitle: "지도에서 장소 검색"
                        ) { searchingMap = true }
                    } else if visibleGroups.isEmpty {
                        TripPlotEmptyState(title: "검색 결과가 없습니다", message: "다른 장소명이나 지역으로 다시 검색해보세요.", symbol: "magnifyingglass", accent: TripPlotRootTab.favorites.accent)
                    } else {
                        HStack {
                            Text("저장한 장소").font(.system(size: 17, weight: .bold)).foregroundStyle(TripPlotTheme.primaryText)
                            Spacer()
                            Text("\(visibleGroups.reduce(0) { $0 + $1.count })개").font(.system(size: 13, weight: .semibold)).foregroundStyle(TripPlotTheme.secondaryText)
                        }
                        LazyVStack(spacing: 10) {
                            ForEach(visibleGroups) { group in
                                countryGroup(group, expandedByDefault: visibleGroups.count == 1)
                            }
                        }
                        if !map.resolved.isEmpty || !lookedUpAreas.isEmpty || !coordinateAreas.isEmpty { GooglePlacesAttribution() }
                    }
                }
                .padding(TripPlotTheme.pageInset)
                .padding(.bottom, 22)
            }
            .scrollIndicators(.hidden)
            .refreshable { await map.resolveReferences(referenceIDs) }
            .background(TripPlotTheme.background)
            .navigationTitle("저장")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .onAppear(perform: store.reloadSavedPlaces)
            .sheet(isPresented: $adding) { SavedPlaceEditorView() }
            .sheet(isPresented: $searchingMap) {
                PlaceSearchView(activeTrip: $activeTrip)
                    .presentationDetents([.large])
            }
        }
        .task(id: isActive && scenePhase == .active ? store.savedPlaces.map(\.id).sorted() : []) {
            let ids = referenceIDs
            if !ids.isEmpty { await map.resolveReferences(ids) }
        }
        .onReceive(map.$resolved) { places in
            for (id, place) in places where lookedUpAreas[id] == nil {
                lookedUpAreas[id] = place.area ?? PlaceArea(country: nil, region: nil)
            }
        }
        .task(id: coordinates) {
            guard !coordinates.isEmpty, MapConfiguration.configure() else { return }
            for entry in coordinates where coordinateAreas[entry] == nil {
                guard !Task.isCancelled else { return }
                if let area = try? await GooglePlacesClient.area(at: entry.coordinate), !Task.isCancelled {
                    coordinateAreas[entry] = area
                }
            }
        }
        .tint(TripPlotRootTab.favorites.accent)
    }

    private func countryGroup(_ group: SavedPlaceCountryGroup, expandedByDefault: Bool) -> some View {
        let key = SavedPlaceGroupKey(country: group.name, region: nil, searching: !search.isEmpty)
        return TripPlotCard(padding: 12, accent: TripPlotRootTab.favorites.accent) {
            DisclosureGroup(isExpanded: expansionBinding(key, expandedByDefault: expandedByDefault)) {
                VStack(spacing: 8) {
                    ForEach(group.regions) { region in
                        regionGroup(region, country: group.name, expandedByDefault: group.regions.count == 1)
                    }
                }
                .padding(.top, 8)
            } label: {
                groupLabel(group.name, count: group.count, symbol: "globe", isCountry: true)
            }
        }
    }

    private func regionGroup(_ group: SavedPlaceRegionGroup, country: String, expandedByDefault: Bool) -> some View {
        let key = SavedPlaceGroupKey(country: country, region: group.name, searching: !search.isEmpty)
        return DisclosureGroup(isExpanded: expansionBinding(key, expandedByDefault: expandedByDefault)) {
            VStack(spacing: 0) {
                ForEach(group.places) { row in
                    NavigationLink {
                        PlaceDetailView(savedID: row.id)
                            .toolbar(.visible, for: .navigationBar)
                    } label: { placeRow(row) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("saved-row-" + row.id)
                }
            }
        } label: {
            groupLabel(group.name, count: group.places.count, symbol: "mappin.and.ellipse", isCountry: false)
        }
        .padding(.horizontal, 10)
        .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func expansionBinding(_ key: SavedPlaceGroupKey, expandedByDefault: Bool) -> Binding<Bool> {
        Binding(get: { expansion[key] ?? (key.searching || expandedByDefault) },
                set: { expansion[key] = $0 })
    }

    private func groupLabel(_ name: String, count: Int, symbol: String, isCountry: Bool) -> some View {
        HStack(spacing: 8) {
            Label(name, systemImage: symbol)
                .font(isCountry ? .headline : .subheadline.weight(.semibold))
                .foregroundStyle(isCountry ? TripPlotRootTab.favorites.accent : TripPlotTheme.primaryText)
            Spacer()
            Text("\(count)개").font(.caption).foregroundStyle(TripPlotTheme.secondaryText)
        }
        .frame(minHeight: 44)
    }

    private func placeRow(_ row: SavedPlaceDocument) -> some View {
        let draft = row.draft
        let place = row.presentation(resolved: map.resolved)
        return HStack(spacing: 9) {
            Text(draft.emoji).font(.title3).frame(width: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(place.name).font(.subheadline.weight(.semibold)).foregroundStyle(TripPlotTheme.primaryText)
                if !draft.memo.isEmpty { Text(draft.memo).font(.caption).foregroundStyle(TripPlotTheme.secondaryText).lineLimit(2) }
                if !place.address.isEmpty { Text(place.address).font(.caption).foregroundStyle(TripPlotTheme.secondaryText).lineLimit(1) }
                if let reference = place.reference {
                    ForEach(reference.attribution, id: \.self) { Text($0).font(.caption2) }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(TripPlotTheme.secondaryText).accessibilityHidden(true)
        }
        .padding(.vertical, 9)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

private struct SavedPlaceCoordinate: Hashable {
    let id: String
    let coordinate: Coordinate

    init?(_ row: SavedPlaceDocument) {
        guard let coordinate = Coordinate.from(item: row.payload) else { return nil }
        id = row.id
        self.coordinate = coordinate
    }
}

private struct SavedPlaceGroupKey: Hashable {
    let country: String
    let region: String?
    let searching: Bool
}

private struct SavedPlaceCountryGroup: Identifiable {
    let name: String
    let regions: [SavedPlaceRegionGroup]
    var id: String { name }
    var count: Int { regions.reduce(0) { $0 + $1.places.count } }
}

private struct SavedPlaceRegionGroup: Identifiable {
    let name: String
    let places: [SavedPlaceDocument]
    var id: String { name }
}

private enum SavedPlaceGrouping {
    private static let korean = Locale(identifier: "ko_KR")
    private static let countryAliases: [String: String] = {
        let locales = [korean, Locale(identifier: "en_US"), Locale(identifier: "ja_JP")]
        var names: [String: String] = [:]
        for region in Locale.Region.isoRegions where region.identifier.count == 2 {
            let code = region.identifier
            guard let name = korean.localizedString(forRegionCode: code) else { continue }
            for locale in locales {
                if let alias = locale.localizedString(forRegionCode: code) { names[alias.lowercased()] = name }
            }
            names[code.lowercased()] = name
        }
        names["한국"] = "대한민국"
        names["대한민국"] = "대한민국"
        names["south korea"] = "대한민국"
        names["usa"] = "미국"
        names["uk"] = "영국"
        return names
    }()

    private static let koreanAreas = [
        "서울특별시", "부산광역시", "대구광역시", "인천광역시", "광주광역시", "대전광역시", "울산광역시",
        "세종특별자치시", "경기도", "강원특별자치도", "강원도", "충청북도", "충청남도",
        "전북특별자치도", "전라북도", "전라남도", "경상북도", "경상남도", "제주특별자치도", "제주도",
        "서울", "부산", "대구", "인천", "광주", "대전", "울산", "세종", "제주"
    ]

    private static func cleaned(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let result = text.replacingOccurrences(of: #"^(?:〒\s*)?\d{3,6}(?:-\d{3,4})?\s+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty || ["기타", "나라 미분류", "지역 미분류"].contains(result) ? nil : result
    }

    static func storedArea(_ payload: [String: Any]) -> PlaceArea {
        let components = (payload["addressComponents"] ?? payload["address_components"]) as? [[String: Any]] ?? []
        func component(_ type: String) -> String? {
            guard let row = components.first(where: { ($0["types"] as? [String])?.contains(type) == true }) else { return nil }
            return ["longText", "long_name", "shortText", "short_name"].lazy.compactMap { key in
                cleaned(row[key]) ?? cleaned((row[key] as? [String: Any])?["text"])
            }.first
        }
        let country = cleaned(payload["country"]) ?? component("country")
        let region = cleaned(payload["region"]) ??
            ["locality", "postal_town", "administrative_area_level_2", "administrative_area_level_1"].lazy.compactMap(component).first
        return PlaceArea(country: country.map { countryAliases[$0.lowercased()] ?? $0 }, region: region)
    }

    static func area(_ row: SavedPlaceDocument, resolved: [String: PlaceArea], geocoded: PlaceArea? = nil) -> PlaceArea {
        let stored = storedArea(row.payload)
        let remote = row.googlePlaceID.flatMap { resolved[$0] } ?? geocoded
        let resolvedCountry = remote?.country.map { countryAliases[$0.lowercased()] ?? $0 }
        if let country = stored.country ?? resolvedCountry, let region = stored.region ?? remote?.region {
            return PlaceArea(country: country, region: region)
        }
        let fallback = area(from: row.draft.loc)
        return PlaceArea(country: stored.country ?? resolvedCountry ?? fallback.country,
                         region: stored.region ?? remote?.region ?? fallback.region)
    }

    private static func area(from address: String) -> PlaceArea {
        let parts = address.split(whereSeparator: { $0 == "," || $0 == "，" }).compactMap { cleaned(String($0)) }
        guard let first = parts.first, let last = parts.last else { return PlaceArea(country: nil, region: nil) }
        let tokens = first.split(whereSeparator: \.isWhitespace)
        let firstToken = tokens.first.map(String.init) ?? first
        let lastToken = last.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? last
        // Two-letter codes in free-form addresses can also be state abbreviations.
        func countryName(_ token: String) -> String? {
            guard token.utf8.count > 2 else { return nil }
            return countryAliases[token.lowercased()]
        }
        let firstCountry = countryName(first) ?? countryName(firstToken)
        let lastCountry = countryName(last) ?? countryName(lastToken)
        let koreanArea = tokens.prefix(2).map(String.init).first { koreanAreas.contains($0) }
        let country = lastCountry ?? firstCountry ?? (koreanArea == nil ? nil : "대한민국")
        guard let country else { return PlaceArea(country: nil, region: nil) }
        if country == "대한민국", let koreanArea { return PlaceArea(country: country, region: koreanArea) }
        let candidate: String?
        if parts.count > 1, lastCountry != nil { candidate = parts[parts.count - 2] }
        else if parts.count > 1, firstCountry != nil { candidate = parts[1] }
        else { candidate = nil }
        let region = candidate.flatMap { value in
            value.rangeOfCharacter(from: .decimalDigits) == nil && countryAliases[value.lowercased()] != country ? value : nil
        }
        return PlaceArea(country: country, region: region)
    }

    static func groupOrder(_ first: String, _ second: String) -> Bool {
        if first.hasSuffix("미분류") != second.hasSuffix("미분류") { return second.hasSuffix("미분류") }
        return first.localizedStandardCompare(second) == .orderedAscending
    }
}

struct SavedPlaceEditorView:View {
    @EnvironmentObject private var store:NativeTripStore
    @Environment(\.dismiss) private var dismiss
    var googlePlaceID:String?=nil
    var toItinerary=false
    @State private var draft=PlaceDraft()
    @State private var latitude=""
    @State private var longitude=""
    @State private var operationID=UUID().uuidString
    @State private var error:String?
    @State private var saving=false
    @State private var destination=false
    @State private var chosen:PlaceSelection?
    var body:some View {
        NavigationStack {
            Form {
                Section("내가 붙일 이름") {
                    TextField("장소 이름",text:$draft.name).accessibilityIdentifier("savedPlaceName")
                    if googlePlaceID != nil {
                        Text(toItinerary ? "일정에 표시할 이름을 입력해주세요." : "이름을 비우면 지도에서 조회한 장소 이름을 표시해요.")
                            .font(.caption)
                    }
                }
                Section("내 기록") {
                    TextField("메모",text:$draft.memo,axis:.vertical)
                        .accessibilityIdentifier("savedPlaceMemo")
                    TextField("아이콘",text:$draft.emoji)
                    if googlePlaceID == nil { TextField("주소 (선택)",text:$draft.loc,axis:.vertical) }
                }
                if googlePlaceID == nil {
                    Section("직접 입력한 좌표 (선택)") {
                        TextField("위도",text:$latitude).keyboardType(.numbersAndPunctuation)
                        TextField("경도",text:$longitude).keyboardType(.numbersAndPunctuation)
                        Text("두 값 모두 입력하거나 모두 비워주세요.").font(.caption)
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
                .scrollContentBackground(.hidden)
                .background(TripPlotTheme.background)
                .tint(TripPlotRootTab.favorites.accent)
                .navigationTitle(toItinerary ? "일정에 추가할 장소":"장소 저장")
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button("취소") { dismiss() }.disabled(saving) }
                    ToolbarItem(placement:.confirmationAction) { Button("저장",action:save).disabled(saving).accessibilityIdentifier("savedPlaceSave") }
                }
                .sheet(isPresented:$destination) { if let chosen { PlaceDestinationView(selection:chosen,draft:draft,onAdded:{dismiss()}) } }
        }
        .interactiveDismissDisabled()
    }
    private func save() {
        guard !saving else { return }; saving=true
        defer { saving=false }
        do {
            let selection:PlaceSelection
            if let googlePlaceID { selection = .init(reference:.google(placeID:googlePlaceID)) }
            else if latitude.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && longitude.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { selection = .init(reference:.unlocated) }
            else {
                guard let lat=Double(latitude.trimmingCharacters(in:.whitespacesAndNewlines)),let lng=Double(longitude.trimmingCharacters(in:.whitespacesAndNewlines)) else { throw PlaceError.invalidCoordinate }
                selection = .init(reference:.manual(try Coordinate(latitude:lat,longitude:lng)))
            }
            if toItinerary { try draft.validate(original:[:]); chosen=selection; destination=true }
            else { _ = try store.saveFavorite(selection:selection,draft:draft,id:operationID); dismiss() }
        } catch { self.error=error.localizedDescription }
    }
}
