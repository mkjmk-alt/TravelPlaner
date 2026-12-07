import SwiftUI
import NativeCore

struct OpenNearbyPlacesView: View {
    @Environment(\.dismiss) private var dismiss
    let tripID: String
    let day: Int
    @ObservedObject var map: NativeMapState
    let onSaved: (Int) -> Void

    @State private var location = CurrentLocationClient()
    @State private var category = Category.restaurant
    @State private var places: [ResolvedPlace] = []
    @State private var camera: CameraCommand?
    @State private var highlightedID: String?
    @State private var editorPlace: MapSearchPlace?
    @State private var searchTask: Task<Void, Never>?
    @State private var message: String?
    @State private var saved = false
    private let accent = TripPlotRootTab.trips.accent

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        TripPlotCard(accent: accent) {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("현재 위치에서 1.5km 안의 영업 중인 장소를 찾아요.")
                                    .font(.subheadline)
                                    .foregroundStyle(TripPlotTheme.secondaryText)
                                Picker("장소 종류", selection: $category) {
                                    ForEach(Category.allCases) { option in
                                        Text(option.label).tag(option)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .disabled(searchTask != nil)
                                Button("주변 검색", systemImage: "location.magnifyingglass", action: search)
                                    .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
                                    .disabled(searchTask != nil)
                                    .accessibilityIdentifier("searchOpenNearby")
                                if searchTask != nil {
                                    ProgressView("주변 장소 찾는 중")
                                }
                                if let message {
                                    Text(message).font(.subheadline).foregroundStyle(TripPlotTheme.secondaryText)
                                }
                            }
                        }
                        if let camera {
                            NativeMapPane(
                                projection: .searchResults(places), command: camera,
                                onSelect: { marker in
                                    highlightedID = marker.key
                                    withAnimation { scroll.scrollTo(marker.key, anchor: .center) }
                                }
                            )
                            .frame(height: 240)
                            .clipShape(RoundedRectangle(cornerRadius: TripPlotTheme.cardRadius))
                        }
                        ForEach(places, id: \.placeID) { place in
                            result(place).id(place.placeID)
                        }
                        if !places.isEmpty { GooglePlacesAttribution() }
                        if saved {
                            Label("일정에 추가했어요.", systemImage: "checkmark.circle.fill").foregroundStyle(accent)
                        }
                    }
                    .padding(TripPlotTheme.pageInset)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(TripPlotTheme.softSurface)
            .navigationTitle("지금 영업 중")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
            .sheet(item: $editorPlace) { place in
                ItineraryPlaceEditorView(tripID: tripID, mode: .add(source: .google(place), day: day), map: map) {
                    onSaved($0)
                    saved = true
                }
            }
            .onChange(of: category) { _ in clearResults() }
        }
        .onDisappear {
            searchTask?.cancel()
            location.cancel()
        }
    }

    private func result(_ place: ResolvedPlace) -> some View {
        TripPlotCard(accent: highlightedID == place.placeID ? accent : nil) {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    highlightedID = place.placeID
                    camera = CameraCommand(target: .center(place.coordinate, zoom: 16))
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(place.displayName, systemImage: "mappin.and.ellipse")
                            .font(.headline)
                            .foregroundStyle(TripPlotTheme.primaryText)
                        if !place.address.isEmpty {
                            Text(place.address).font(.subheadline).foregroundStyle(TripPlotTheme.secondaryText)
                        }
                        ForEach(place.attribution, id: \.self) { Text($0).font(.caption2) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("지도에서 위치 보기")
                Button("일정에 추가", systemImage: "plus.circle") {
                    saved = false
                    map.rememberResolvedPlace(place)
                    editorPlace = MapSearchPlace(placeID: place.placeID, name: place.displayName,
                                                 address: place.address, coordinate: place.coordinate)
                }
                .font(.subheadline.weight(.semibold))
                .tint(accent)
            }
        }
    }

    private func search() {
        guard searchTask == nil else { return }
        guard MapConfiguration.configure() else {
            message = "Google 지도 연결 후 주변 장소를 검색할 수 있어요."
            return
        }
        message = nil
        let choice = category
        searchTask = Task { @MainActor in
            defer { searchTask = nil }
            let outcome = await location.requestCurrent()
            guard !Task.isCancelled else { return }
            guard case .granted(let point, _) = outcome else {
                message = outcome == .denied || outcome == .restricted
                    ? "설정에서 TripPlot의 위치 접근을 허용해 주세요."
                    : "현재 위치를 찾지 못했어요. 잠시 후 다시 시도해 주세요."
                return
            }
            do {
                let results = try await GooglePlacesClient.openNearby(type: choice.rawValue, query: choice.query, around: point)
                try Task.checkCancellation()
                places = results
                highlightedID = nil
                saved = false
                let coordinates = Array(Set([point] + results.map(\.coordinate)))
                camera = CameraCommand(target: coordinates.count == 1 ? .center(point, zoom: 15) : .fit(coordinates))
                if results.isEmpty { message = "지금 영업 중인 \(choice.label) 검색 결과가 없어요." }
            } catch is GooglePlacesClient.NearbySearchError {
                message = "잠시 후 다시 검색해 주세요."
            } catch {
                if !Task.isCancelled { message = "주변 장소를 가져오지 못했어요. 잠시 후 다시 시도해 주세요." }
            }
        }
    }

    private func clearResults() {
        places = []
        camera = nil
        message = nil
        saved = false
        highlightedID = nil
    }

    private enum Category: String, CaseIterable, Identifiable {
        case restaurant, cafe, pharmacy

        var id: Self { self }
        var label: String {
            switch self {
            case .restaurant: "식당"
            case .cafe: "카페"
            case .pharmacy: "약국"
            }
        }
        var query: String {
            switch self {
            case .restaurant: "restaurants"
            case .cafe: "cafes"
            case .pharmacy: "pharmacies"
            }
        }
    }
}
