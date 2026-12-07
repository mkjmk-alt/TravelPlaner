import SwiftUI
import NativeCore

struct MapSearchPlace:Identifiable,Equatable {
    let placeID:String
    let name:String
    let address:String
    let coordinate:Coordinate
    var id:String { placeID }
}

struct MapPlaceAction:Identifiable {
    let placeID:String
    let toItinerary:Bool
    var id:String { "\(placeID)-\(toItinerary)" }
}
enum MapPlaceSheet: Identifiable {
    case savedPlace(String)
    case editPlace(ItineraryPlaceEditTarget)
    case placeAction(MapPlaceAction)

    var id: String {
        switch self {
        case .savedPlace(let id): "saved-\(id)"
        case .editPlace(let target): "edit-place-\(target.id)"
        case .placeAction(let action): "place-action-\(action.id)"
        }
    }

    init?(marker: MapMarker, trips: [TripDocument]) {
        if let savedID = marker.favoriteID {
            self = .savedPlace(savedID)
        } else if let trip = trips.first(where: { $0.id == marker.tripID }),
                  let target = ItineraryPlaceEditTarget(marker: marker, trip: trip) {
            self = .editPlace(target)
        } else {
            return nil
        }
    }
}

struct MapPlaceSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let destination: MapPlaceSheet
    let map: NativeMapState

    var body: some View {
        switch destination {
        case .savedPlace(let id):
            NavigationStack {
                PlaceDetailView(savedID: id)
                    .toolbar { Button("닫기") { dismiss() } }
            }
            .interactiveDismissDisabled()
        case .editPlace(let target):
            ItineraryPlaceEditorView(tripID: target.tripID, mode: target.mode, map: map)
        case .placeAction(let action):
            SavedPlaceEditorView(googlePlaceID: action.placeID, toItinerary: action.toItinerary)
        }
    }
}

struct MapSearchOverlay:View {
    @Binding var query:String
    let results:[PlacePrediction]
    let loading:Bool
    let error:String?
    let selectedPlaceName:String?
    var onSearch:()->Void
    let onSelect:(PlacePrediction)->Void

    private var trimmed:String { query.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var showSuggestions:Bool { !trimmed.isEmpty && trimmed != selectedPlaceName }

    var body:some View {
        VStack(spacing:7) {
            HStack(spacing:9) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("어디로 떠나시나요?",text:$query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit(submitSearch)
                    .accessibilityIdentifier("mapPlaceSearchField")
                if !query.isEmpty {
                    Button { query="" } label:{ Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }
                        .accessibilityLabel("검색어 지우기")
                }
                Button(action: submitSearch) {
                    Image(systemName:"arrow.right").font(.headline.weight(.semibold))
                        .foregroundStyle(.white).frame(width:38,height:38)
                        .background(Color.accentColor,in:Circle())
                }
                .accessibilityLabel("장소 검색")
            }
            .padding(.leading,14).padding(.trailing,7).padding(.vertical,7)
            .background(.regularMaterial,in:Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.06)))

            if showSuggestions {
                VStack(alignment:.leading,spacing:0) {
                    if loading {
                        HStack(spacing:9) { ProgressView(); Text("장소를 찾고 있어요…").font(.subheadline).foregroundStyle(.secondary) }
                            .padding(14)
                    } else if let error {
                        Text(error).font(.footnote).foregroundStyle(.red).padding(14)
                    } else if trimmed.unicodeScalars.count < 2 {
                        Text("두 글자 이상 입력해주세요.").font(.footnote).foregroundStyle(.secondary).padding(14)
                    } else if results.isEmpty {
                        Text("검색 결과가 없습니다.").font(.footnote).foregroundStyle(.secondary).padding(14)
                    } else {
                        ScrollView {
                            LazyVStack(spacing:0) {
                                ForEach(results) { prediction in
                                    Button {
                                        dismissEditingKeyboard()
                                        onSelect(prediction)
                                    } label:{
                                        HStack(alignment:.top,spacing:11) {
                                            Image(systemName:"mappin.and.ellipse").foregroundStyle(.tint).padding(.top,2)
                                            Text(prediction.text).font(.subheadline).multilineTextAlignment(.leading)
                                            Spacer(minLength:0)
                                        }
                                        .frame(maxWidth:.infinity,alignment:.leading)
                                        .contentShape(Rectangle()).padding(.horizontal,14).padding(.vertical,12)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(loading)
                                    .accessibilityIdentifier("mapPlaceSuggestion")
                                    if prediction.id != results.last?.id { Divider().padding(.leading,40) }
                                }
                                GooglePlacesAttribution().frame(maxWidth:.infinity,alignment:.trailing).padding(10)
                            }
                        }
                        .frame(maxHeight:280)
                    }
                }
                .background(.regularMaterial,in:RoundedRectangle(cornerRadius:18))
                .overlay(RoundedRectangle(cornerRadius:18).stroke(Color.primary.opacity(0.06)))
                .shadow(color:.black.opacity(0.10),radius:12,y:5)
                .accessibilityIdentifier("mapPlaceSuggestions")
            }
        }
    }

    private func submitSearch() {
        dismissEditingKeyboard()
        onSearch()
    }
}

struct MapPlaceSelectionCard:View {
    let place:MapSearchPlace
    let context:String
    var onSave:(()->Void)?=nil
    let onAdd:()->Void
    let onClose:()->Void

    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.top,spacing:10) {
                Image(systemName:"mappin.circle.fill").font(.title2).foregroundStyle(.blue)
                VStack(alignment:.leading,spacing:3) {
                    Text(place.name).font(.headline).lineLimit(2)
                    if !place.address.isEmpty { Text(place.address).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer(minLength:0)
                Button(action:onClose) { Image(systemName:"xmark").font(.caption.weight(.semibold)).padding(8).background(.thinMaterial,in:Circle()) }
                    .accessibilityLabel("장소 선택 닫기")
            }
            GooglePlacesAttribution().frame(maxWidth:.infinity,alignment:.trailing)
            HStack(spacing:9) {
                if let onSave {
                    Button(action:onSave) { Label("저장 장소",systemImage:"heart") }
                        .buttonStyle(.bordered).controlSize(.regular)
                }
                Button(action:onAdd) { Label(context,systemImage:"plus") }
                    .buttonStyle(.borderedProminent).controlSize(.regular).frame(maxWidth:.infinity)
                    .accessibilityIdentifier("addSelectedMapPlace")
            }
        }
        .padding(14)
        .background(.regularMaterial,in:RoundedRectangle(cornerRadius:20))
        .overlay(RoundedRectangle(cornerRadius:20).stroke(Color.primary.opacity(0.08)))
        .shadow(color:.black.opacity(0.16),radius:14,y:6)
    }
}

struct PlaceSearchView:View {
    @EnvironmentObject private var store:NativeTripStore
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @Binding var activeTrip:String
    @StateObject private var map=MapConfiguration.makeState()
    @State private var query=""
    @State private var selectedPlace:MapSearchPlace?
    @State private var sheet: MapPlaceSheet?

    private var trip:TripDocument? { store.trips.first(where:{$0.id==activeTrip}) ?? store.trips.first }
    private var projection:MapProjection { TripMapProjection.make(trip:trip,saved:store.savedPlaces,resolved:map.resolved) }
    private var referenceIDs:[String] { TripMapProjection.googlePlaceIDs(trip:trip,saved:store.savedPlaces) }

    var body:some View {
        NavigationStack {
            ZStack {
                NativeMapPane(projection:projection,command:map.cameraCommand,searchPlace:selectedPlace,active:phase == .active,onSelect:selectMarker,onSelectPOI:selectMapPOI)
                    .ignoresSafeArea()
                VStack(spacing:10) {
                    MapSearchOverlay(query:$query,results:map.results,loading:map.loading,error:map.error,selectedPlaceName:selectedPlace?.name,onSearch:{map.search(query) },onSelect:selectPrediction)
                    HStack(spacing:8) {
                        Menu {
                            ForEach(store.trips) { candidate in
                                Button { activeTrip=candidate.id } label: {
                                    if candidate.id == trip?.id { Label(candidate.name,systemImage:"checkmark") } else { Text(candidate.name) }
                                }
                            }
                        } label: {
                            Label(trip?.name ?? "여행 선택",systemImage:"suitcase.rolling.fill")
                                .font(.caption.weight(.semibold)).lineLimit(1).padding(.horizontal,12).padding(.vertical,9)
                                .background(.regularMaterial,in:Capsule())
                        }.accessibilityLabel("지도에 표시할 여행 선택")
                        Spacer(minLength:0)
                        mapButton("전체 장소 보기",systemImage:"arrow.up.left.and.arrow.down.right") { map.fit(projection.markers.map(\.coordinate)) }
                        mapButton("현재 위치",systemImage:"location.fill") { Task { await map.locate() } }
                        mapButton("지도 닫기",systemImage:"xmark") { dismiss() }
                    }
                    if let error=map.error,query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        Text(error).font(.caption).foregroundStyle(.red).frame(maxWidth:.infinity,alignment:.leading)
                            .padding(10).background(.regularMaterial,in:RoundedRectangle(cornerRadius:12))
                    }
                    if projection.unlocatedItemCount>0 {
                        Button { Task { await map.resolveReferences(referenceIDs) } } label:{ Label("위치를 확인하지 못한 장소 \(projection.unlocatedItemCount)곳 · 다시 조회",systemImage:"mappin.and.ellipse") }
                            .font(.caption).padding(9).background(.regularMaterial,in:Capsule())
                    }
                    Spacer(minLength:0)
                    if let selectedPlace {
                        MapPlaceSelectionCard(place:selectedPlace,context:"일정에 추가",onSave:{ sheet = .placeAction(.init(placeID:selectedPlace.placeID,toItinerary:false)) },onAdd:{ sheet = .placeAction(.init(placeID:selectedPlace.placeID,toItinerary:true)) },onClose:clearSelection)
                    }
                }
                .padding(.horizontal,12).padding(.top,8).padding(.bottom,10)
            }
            .toolbar(.hidden,for:.navigationBar)
            .sheet(item:$sheet) { destination in
                MapPlaceSheetView(destination: destination, map: map)
            }
            .task(id:"\(phase == .active)|\(referenceIDs.joined(separator:","))") {
                guard phase == .active else { return }
                await map.resolveReferences(referenceIDs)
                guard !Task.isCancelled else { return }
                let coordinates=projection.markers.map(\.coordinate)
                if !coordinates.isEmpty { map.fit(coordinates) }
            }
            .onChange(of:query) { value in
                guard value != selectedPlace?.name else { return }
                if selectedPlace != nil { selectedPlace=nil }
                map.search(value)
            }
            .onChange(of:phase) { if $0 == .background { map.deactivate() } }
            .onDisappear { map.deactivate() }
        }
        .interactiveDismissDisabled()
    }

    @ViewBuilder private func mapButton(_ title:String,systemImage:String,action:@escaping()->Void)->some View {
        Button(action:action) { Image(systemName:systemImage).font(.system(size:15,weight:.semibold)).frame(width:38,height:38).background(.regularMaterial,in:Circle()) }
            .accessibilityLabel(title)
    }
    private func selectMarker(_ marker: MapMarker) {
        guard sheet == nil, let destination = MapPlaceSheet(marker: marker, trips: store.trips) else { return }
        dismissEditingKeyboard()
        sheet = destination
    }
    private func selectPrediction(_ prediction:PlacePrediction) {
        Task {
            await map.select(placeID:prediction.placeID)
            guard let details=map.selected,details.placeID==prediction.placeID else { return }
            let place=MapSearchPlace(placeID:details.placeID,name:details.displayName.isEmpty ? prediction.text:details.displayName,address:details.address,coordinate:details.coordinate)
            selectedPlace=place;query=place.name;map.focus(place.coordinate)
        }
    }
    private func selectMapPOI(_ place:MapSearchPlace) {
        dismissEditingKeyboard()
        selectedPlace=place;query=place.name;map.focus(place.coordinate)
        map.cancelSearch()
        Task {
            await map.select(placeID:place.placeID)
            guard selectedPlace?.placeID==place.placeID,let details=map.selected,details.placeID==place.placeID else { return }
            selectedPlace=MapSearchPlace(placeID:details.placeID,name:details.displayName.isEmpty ? place.name:details.displayName,address:details.address,coordinate:details.coordinate)
        }
    }
    private func clearSelection() { selectedPlace=nil;query="";map.cancelSearch() }
}
