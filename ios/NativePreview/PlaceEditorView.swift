import SwiftUI
import NativeCore

enum ItineraryPlaceSource {
    case google(MapSearchPlace)
    case pin(Coordinate)
    case saved(SavedPlaceDocument)

    var selection: PlaceSelection {
        switch self {
        case .google(let place): return .init(reference: .google(placeID: place.placeID))
        case .pin(let point): return .init(reference: .manual(point))
        case .saved(let place): return place.selection
        }
    }
}

enum ItineraryPlaceEditorMode {
    case add(source: ItineraryPlaceSource, day: Int)
    case edit(section: ScheduleSection, key: ItemKey, item: [String: Any])

    var day: Int {
        switch self {
        case .add(_, let day): return day
        case .edit(let section, _, _): return section.token
        }
    }
}

struct ItineraryPlaceEditTarget: Identifiable {
    let id = UUID()
    let tripID: String
    let section: ScheduleSection
    let key: ItemKey
    let item: [String: Any]

    var mode: ItineraryPlaceEditorMode { .edit(section: section, key: key, item: item) }

    init(tripID: String, section: ScheduleSection, key: ItemKey, item: [String: Any]) {
        self.tripID = tripID
        self.section = section
        self.key = key
        self.item = item
    }

    init?(marker: MapMarker, trip: TripDocument) {
        guard marker.tripID == trip.id, let key = marker.itemKey else { return nil }
        let section: ScheduleSection
        switch marker.kind {
        case .day(let day): section = .day(day)
        case .reserve: section = .reserve
        case .saved, .search: return nil
        }
        guard let items = try? TripSchedule.items(in: section, trip: trip),
              let item = items.first(where: { $0["id"].flatMap { try? ItemKey(json: $0) } == key }) else { return nil }
        self.init(tripID: trip.id, section: section, key: key, item: item)
    }
}

struct ItineraryPlaceEditorView: View {
    @EnvironmentObject private var store: NativeTripStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("native.activeTrip") private var activeTrip = ""
    @ObservedObject var map: NativeMapState
    let mode: ItineraryPlaceEditorMode
    let onSaved: (Int) -> Void
    private let initial: PlaceDraft
    private let initialTripID: String

    @State private var tripID: String
    @State private var day: Int
    @State private var draft: PlaceDraft
    @State private var time: Date
    @State private var editingTime = false
    @State private var discarding = false
    @State private var creatingTrip = false
    @State private var showsBusinessDetails = false
    @State private var error: String?
    @State private var operationID = UUID().uuidString

    private static let timeZone = TimeZone(secondsFromGMT: 0)!
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }()
    private static let defaultTime = Date(timeIntervalSince1970: 9 * 3600)
    private let blue = Color(tripPlotHex: 0x2563EB)
    private let selectedBackground = Color(tripPlotHex: 0xEFF6FF)

    init(tripID: String, mode: ItineraryPlaceEditorMode, map: NativeMapState, onSaved: @escaping (Int) -> Void = { _ in }) {
        initialTripID = tripID
        _tripID = State(initialValue: tripID)
        self.mode = mode
        self.map = map
        self.onSaved = onSaved
        switch mode {
        case .add(.saved(let place), _): initial = place.draft
        case .add: initial = PlaceDraft(time: "09:00", category: ItineraryIcon.options[0].category)
        case .edit(_, _, let item): initial = PlaceDraft(item: item)
        }
        _day = State(initialValue: mode.day)
        _draft = State(initialValue: initial)
        _time = State(initialValue: Self.clockTime(initial.time))
    }

    private var trip: TripDocument? { store.trips.first { $0.id == tripID } }
    private var addSource: ItineraryPlaceSource? {
        if case .add(let source, _) = mode { return source }
        return nil
    }
    private var originalItem: [String: Any]? {
        if case .edit(_, _, let item) = mode { return item }
        return nil
    }
    private var savedSource: SavedPlaceDocument? {
        if case .saved(let place)? = addSource { return place }
        return nil
    }
    private var sourceItem: [String: Any]? { originalItem ?? savedSource?.payload }
    private var googleID: String? {
        if case .google(let place)? = addSource { return place.placeID }
        guard let sourceItem, sourceItem["nativePlaceSource"] as? String == "google" else { return nil }
        return PlacePresentation.googlePlaceID(in: sourceItem)
    }
    private var googlePlace: MapSearchPlace? {
        let fallback: MapSearchPlace?
        if case .google(let place)? = addSource { fallback = place } else { fallback = nil }
        guard let id = googleID, let details = map.resolved[id] else { return fallback }
        return .init(placeID: id, name: details.displayName.isEmpty ? fallback?.name ?? initial.name : details.displayName,
                     address: details.address, coordinate: details.coordinate)
    }
    private var mainFieldIsAlias: Bool {
        sourceItem != nil && (!initial.displayName.isEmpty || googleID != nil)
    }
    private var headerName: String {
        if let sourceItem { return TripMapProjection.placeLabel(sourceItem, resolved: map.resolved) }
        return googlePlace?.name ?? "지도에서 선택한 위치"
    }
    private var pinCoordinate: Coordinate? {
        if case .pin(let point)? = addSource { return point }
        return sourceItem.flatMap { Coordinate.from(item: $0) }
    }
    private var savedPlace: SavedPlaceDocument? {
        guard let googlePlace else { return nil }
        return store.savedPlaces.first { $0.sourceKey == "google:" + googlePlace.placeID }
    }
    private static func clockTime(_ text: String) -> Date {
        guard !text.isEmpty, TripSchedule.validTime(text),
              let hour = Int(text.prefix(2)), let minute = Int(text.suffix(2)) else { return defaultTime }
        return Date(timeIntervalSince1970: TimeInterval(hour * 3600 + minute * 60))
    }
    private static func timeText(_ time: Date) -> String {
        let values = Self.calendar.dateComponents([.hour, .minute], from: time)
        return String(format: "%02d:%02d", values.hour ?? 0, values.minute ?? 0)
    }
    private var icon: ItineraryIcon { ItineraryIcon.matching(draft.emoji) }
    private var hasChanges: Bool {
        tripID != initialTripID || day != mode.day || draft != initial
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                Button { showsBusinessDetails = true } label: {
                    Label("장소 상세", systemImage: "info.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(blue)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityIdentifier("placeEditorBusinessDetails")
                VStack(alignment: .leading, spacing: 14) {
                    if savedSource != nil { tripSelector }
                    if savedSource == nil || trip != nil { daySelector }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(mainFieldIsAlias || googleID != nil ? "일정 표시 이름 (선택)" : "장소 이름").font(.subheadline.weight(.semibold))
                        TextField(mainFieldIsAlias ? headerName : (googlePlace?.name ?? (initial.name.isEmpty ? "예: 전망 좋은 산책로" : initial.name)),
                                  text: mainFieldIsAlias ? $draft.displayName : $draft.name)
                            .padding(10)
                            .background(TripPlotTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(TripPlotTheme.border))
                            .accessibilityIdentifier("placeName")
                    }
                    iconPicker
                    timePicker
                    DisclosureGroup("추가 정보 (선택)") {
                        VStack(spacing: 8) {
                            if sourceItem != nil {
                                TextField(mainFieldIsAlias ? "장소 이름" : "일정 표시 이름 (선택)",
                                          text: mainFieldIsAlias ? $draft.name : $draft.displayName)
                                TextField("직접 입력한 아이콘", text: $draft.emoji)
                            }
                            TextField("직접 입력한 주소", text: $draft.loc)
                            TextField("메모", text: $draft.memo, axis: .vertical)
                                .lineLimit(2...5)
                                .accessibilityIdentifier("placeMemo")
                            TextField("메뉴 링크 (선택)", text: Binding(
                                get: { draft.menuURL ?? "" }, set: { draft.menuURL = $0 }
                            ))
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("placeMenuURL")
                        }
                        .textFieldStyle(.roundedBorder)
                        .padding(.top, 8)
                    }
                    .font(.subheadline)
                }
                .padding(14)
                .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(TripPlotTheme.border))
                if let error {
                    Text(error).font(.footnote).foregroundStyle(TripPlotTheme.danger)
                        .accessibilityIdentifier("place-error")
                }
            }
            .padding(16)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Button(action: save) {
                Label(originalItem != nil ? "변경사항 저장" : (day == 0 ? "예비 목록에 추가" : "\(day)일차 일정에 추가"),
                      systemImage: originalItem != nil ? "checkmark.circle" : "plus.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(TripPlotPrimaryButtonStyle(accent: blue))
            .disabled(trip.map { !(0...$0.dayCount).contains(day) } ?? true)
            .accessibilityIdentifier("savePlace")
            .frame(maxWidth: 448)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(TripPlotTheme.surface)
        }
        .foregroundStyle(TripPlotTheme.primaryText)
        .tint(blue)
        .background(TripPlotTheme.surface)
        .presentationDetents([.fraction(0.78), .large])
        .presentationDragIndicator(.visible)
        .task(id: googleID) {
            guard addSource != nil, let placeID = googleID, map.resolved[placeID] == nil else { return }
            if savedSource != nil { await map.resolveReferences([placeID]) }
            else { await map.select(placeID: placeID) }
        }
        .onChange(of: tripID) { _ in
            day = 0
            error = nil
        }
        .sheet(isPresented: $creatingTrip) {
            TripEditorView(original: nil) { tripID = $0 }
        }
        .sheet(isPresented: $showsBusinessDetails) {
            businessDetails
        }
        .interactiveDismissDisabled()
        .confirmationDialog("작성 중인 내용을 버릴까요?", isPresented: $discarding, titleVisibility: .visible) {
            Button("작성 내용 버리기", role: .destructive) { dismiss() }
            Button("계속 작성", role: .cancel) {}
        }
    }

    private var businessDetails: some View {
        let displayName = draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = draft.loc.trimmingCharacters(in: .whitespacesAndNewlines)
        let placeID = googleID ?? sourceItem.flatMap(PlacePresentation.googlePlaceID(in:))
        let visitDate = day > 0 ? trip.flatMap { TripDate.date($0.startDate) }.flatMap {
            TripDate.calendar.date(byAdding: .day, value: day - 1, to: $0)
        }.map(TripDate.string) : nil
        return BusinessPlaceDetailsView(
            title: !displayName.isEmpty ? displayName : name.isEmpty ? headerName : name,
            address: address.isEmpty ? googlePlace?.address ?? "" : address,
            placeID: placeID, menuURL: draft.menuURL,
            visitDate: visitDate, visitTime: draft.time, coordinate: pinCoordinate, accent: blue
        )
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(draft.emoji.isEmpty ? "📍" : draft.emoji)
                .font(.title2)
                .frame(width: 44, height: 44)
                .background(selectedBackground, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(headerName)
                    .font(.headline).accessibilityAddTraits(.isHeader)
                if let googlePlace {
                    if !googlePlace.address.isEmpty {
                        Label(googlePlace.address, systemImage: "mappin")
                            .font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                    }
                    GooglePlacesAttribution()
                } else if !initial.loc.isEmpty {
                    Label(initial.loc, systemImage: "mappin").font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                } else if let point = pinCoordinate {
                    Text(String(format: "%.5f, %.5f", point.latitude, point.longitude))
                        .font(.footnote.monospaced()).foregroundStyle(TripPlotTheme.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if addSource != nil && savedSource == nil && googlePlace != nil {
                let isSaved = savedPlace != nil
                Button(action: toggleSavedPlace) {
                    Image(systemName: isSaved ? "heart.fill" : "heart").foregroundStyle(TripPlotTheme.rose)
                        .frame(width: 44, height: 44)
                        .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSaved ? "저장 장소에서 제거" : "저장 장소에 추가")
            }
            Button {
                if hasChanges { discarding = true } else { dismiss() }
            } label: {
                Image(systemName: "xmark").foregroundStyle(TripPlotTheme.secondaryText)
                    .frame(width: 44, height: 44)
                    .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(originalItem != nil ? "장소 편집 닫기" : "일정 추가 닫기")
        }
    }

    private var tripSelector: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("여행 선택").font(.subheadline.weight(.semibold))
            HStack(spacing: 8) {
                Menu {
                    Picker("여행 선택", selection: $tripID) {
                        Text("여행을 선택해주세요").tag("")
                        ForEach(store.trips) { Text($0.name).tag($0.id) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(trip?.name ?? "여행을 선택해주세요").lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(TripPlotTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(TripPlotTheme.border).allowsHitTesting(false))
                }
                .accessibilityLabel("여행 선택")
                .accessibilityValue(trip?.name ?? "미선택")
                .accessibilityIdentifier("destinationTrip")

                Button { creatingTrip = true } label: {
                    Label("새 여행", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("destinationCreateTrip")
            }
        }
    }

    private var daySelector: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("일차 선택").font(.subheadline.weight(.semibold))
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(0...(trip?.dayCount ?? 0), id: \.self) { number in
                            Button { day = number } label: {
                                Text(number == 0 ? "예비 목록" : "\(number)일차")
                                    .font(.subheadline.weight(.semibold))
                                    .fixedSize()
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 44)
                                    .foregroundStyle(day == number ? blue : TripPlotTheme.secondaryText)
                                    .background(day == number ? selectedBackground : TripPlotTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(day == number ? blue : TripPlotTheme.border))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(day == number ? .isSelected : [])
                            .id(number)
                        }
                    }
                }
                .onAppear { proxy.scrollTo(day) }
                .onChange(of: day) { proxy.scrollTo($0) }
            }
        }
    }

    private var iconPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("일정 아이콘").font(.subheadline.weight(.semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
                ForEach(ItineraryIcon.options) { option in
                    let isSelected = draft.emoji.replacingOccurrences(of: "\u{FE0F}", with: "") ==
                        option.id.replacingOccurrences(of: "\u{FE0F}", with: "")
                    Button { draft.emoji = option.id } label: {
                        Text(option.id)
                            .font(.title3)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(isSelected ? selectedBackground : TripPlotTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isSelected ? blue : TripPlotTheme.border))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(option.id) \(option.label)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            Text("카테고리 · \(icon.label)").font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
        }
    }

    private var timePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("도착 시간").font(.subheadline.weight(.semibold))
            Button {
                if draft.time.isEmpty || !TripSchedule.validTime(draft.time) {
                    draft.time = Self.timeText(time)
                    editingTime = true
                } else {
                    editingTime.toggle()
                }
            } label: {
                HStack {
                    Label(draft.time.isEmpty ? "미정" : draft.time, systemImage: "clock")
                    Spacer()
                    Image(systemName: editingTime ? "chevron.up" : "chevron.down")
                }
                .font(.subheadline.weight(.semibold))
                .padding(12)
                .frame(minHeight: 44)
                .background(TripPlotTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(editingTime ? blue : TripPlotTheme.border))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("도착 시간 \(draft.time.isEmpty ? "미정" : draft.time)")
            .accessibilityIdentifier("placeTime")
            if editingTime {
                DatePicker("도착 시간", selection: Binding(get: { time }, set: {
                    time = $0
                    draft.time = Self.timeText($0)
                }), displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .datePickerStyle(.wheel)
                    .environment(\.calendar, Self.calendar)
                    .environment(\.timeZone, Self.timeZone)
                    .frame(maxWidth: .infinity)
                HStack {
                    Button("시간 미정") { draft.time = ""; editingTime = false }
                    Spacer()
                    Button("완료") { editingTime = false }.fontWeight(.semibold)
                }
                .frame(minHeight: 44)
            }
        }
    }

    private func save() {
        let section: ScheduleSection = day == 0 ? .reserve : .day(day)
        let change: ScheduleChange
        switch mode {
        case .add(let source, _):
            var created = draft
            let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            created.name = name.isEmpty && savedSource == nil ? PlaceDraft.mapSelectionName : name
            if savedSource == nil || draft.emoji != initial.emoji { created.category = icon.category }
            change = .addPlace(section: section, id: operationID, draft: created, selection: source.selection)
        case .edit(let originalSection, let key, _):
            change = .edit(section: originalSection, key: key, draft: draft, destination: section)
        }
        do {
            try store.applySchedule(tripID: tripID, change: change)
            if savedSource != nil { activeTrip = tripID }
            onSaved(day)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func toggleSavedPlace() {
        guard let source = addSource else { return }
        do {
            if let savedPlace {
                try store.deleteFavorite(id: savedPlace.id)
            } else {
                _ = try store.saveFavorite(
                    selection: source.selection,
                    draft: .init(name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                 displayName: draft.displayName, loc: draft.loc, memo: draft.memo,
                                 emoji: draft.emoji, category: icon.category),
                    id: UUID().uuidString
                )
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
