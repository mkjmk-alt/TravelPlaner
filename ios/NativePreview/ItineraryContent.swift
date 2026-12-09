import SwiftUI
import NativeCore
import QuickLook
import UIKit

struct ItineraryContent: View {
    @EnvironmentObject private var store: NativeTripStore
    let tripID: String
    @Binding var selected:Int
    @Binding var showsAllDays: Bool
    @Binding var scrollToken:String
    let groups: [ItineraryDayGroup]
    var onShowMap: (ItemKey, ScheduleSection) -> Void
    var focusedToken:String?
    let highlightedItem: ItemKey?
    @ObservedObject var map: NativeMapState
    @State private var actionTarget: ItineraryPlaceEditTarget?
    @State private var editing: ItineraryPlaceEditTarget?
    @State private var reservationTarget: ItineraryPlaceEditTarget?
    @State private var detailsTarget: ItineraryPlaceEditTarget?
    @State private var afterActionsDismiss: (() -> Void)?
    @State private var addressCopyFeedback: (id: UUID, message: String)?
    @State private var nearbyOrder: NearbyScheduleOrder?
    @State private var nearbyOrderError: String?
    private var trip: TripDocument? { store.trips.first { $0.id == tripID } }
    private let accent = TripPlotRootTab.trips.accent

    var body: some View {
        Group {
            if let trip {
                VStack(spacing: 0) {
                    dayTabs(trip)
                    if !showsAllDays, let group = groups.first {
                        sectionSummary(trip, group: group)
                    }
                    timelineList(trip)
                        .id(showsAllDays)
                        .overlay(alignment: .top) {
                            if let addressCopyFeedback {
                                Text(addressCopyFeedback.message)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(TripPlotTheme.primaryText)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(.regularMaterial, in: Capsule())
                                    .overlay(Capsule().strokeBorder(TripPlotTheme.border))
                                    .padding(.top, 6)
                                    .allowsHitTesting(false)
                            }
                        }
                }
                .background(TripPlotTheme.background)
                .tint(accent)
                .navigationTitle("여행 일정")
                .navigationBarTitleDisplayMode(.inline)
            } else { Text("여행을 찾을 수 없어요.") }
        }
        .sheet(item: $actionTarget, onDismiss: {
            let action = afterActionsDismiss
            afterActionsDismiss = nil
            action?()
        }) { target in
            if let trip {
                let isRouteOrderFixed = TripSchedule.isRouteOrderFixed(target.item)
                let mapReference = PlacePresentation.googlePlaceID(in: target.item).flatMap { map.resolved[$0] }
                ItineraryPlaceActionsSheet(
                    title: TripMapProjection.placeLabel(target.item, resolved: map.resolved),
                    icon: target.item["emoji"] as? String ?? "📍",
                    address: placeAddress(target.item),
                    storedCoordinate: PlacePresentation.googlePlaceID(in: target.item) == nil ? Coordinate.from(item: target.item) : nil,
                    googleAttributions: PlaceDraft(item: target.item).loc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? mapReference?.attribution : nil,
                    section: target.section, trip: trip,
                    isRouteOrderFixed: isRouteOrderFixed,
                    onMap: { finishActions { onShowMap(target.key, target.section) } },
                    onEdit: { finishActions { editing = target } },
                    onDetails: { finishActions { detailsTarget = target } },
                    onReservationFiles: { finishActions { reservationTarget = target } },
                    onSave: {
                        let reference = PlaceSelection(reference: .existing, originalItem: target.item,
                                                       sourceTripID: tripID, sourceItemKey: target.key)
                        _ = try store.saveFavorite(selection: reference, draft: .init(item: target.item), id: UUID().uuidString)
                    },
                    onToggleRouteOrderFixed: {
                        try store.applySchedule(tripID: tripID, change: .setRouteOrderFixed(
                            section: target.section, key: target.key, fixed: !isRouteOrderFixed
                        ))
                    },
                    onMove: { destination in
                        try store.applySchedule(tripID: tripID, change: .move(section: target.section, key: target.key, to: destination))
                    },
                    onDelete: {
                        try store.applySchedule(tripID: tripID, change: .remove(section: target.section, key: target.key))
                    }
                )
            }
        }
        .sheet(item: $editing) { target in
            ItineraryPlaceEditorView(tripID: target.tripID, mode: target.mode, map: map) {
                selected = $0
            }
        }
        .sheet(item: $reservationTarget) { target in
            if let files = store.reservationFiles {
                ItineraryReservationFilesView(
                    target: target,
                    title: TripMapProjection.placeLabel(target.item, resolved: map.resolved),
                    storage: files
                )
            }
        }
        .sheet(item: $detailsTarget) { target in
            if let trip {
                let day = target.section.token
                let visitDate = day > 0 ? TripDate.date(trip.startDate).flatMap {
                    TripDate.calendar.date(byAdding: .day, value: day - 1, to: $0)
                }.map(TripDate.string) : nil
                let draft = PlaceDraft(item: target.item)
                BusinessPlaceDetailsView(
                    title: TripMapProjection.placeLabel(target.item, resolved: map.resolved), address: placeAddress(target.item),
                    placeID: PlacePresentation.googlePlaceID(in: target.item), menuURL: draft.menuURL,
                    visitDate: visitDate, visitTime: draft.time, coordinate: Coordinate.from(item: target.item), accent: accent
                )
            }
        }
        .sheet(item: $nearbyOrder) { order in
            NearbyOrderSheet(order: order, resolved: map.resolved) {
                try store.applyNearbyOrder(order, to: tripID)
            }
        }
        .alert("일정 순서를 변경할 수 없어요", isPresented: Binding(
            get: { nearbyOrderError != nil }, set: { if !$0 { nearbyOrderError = nil } }
        )) {
            Button("확인", role: .cancel) { nearbyOrderError = nil }
        } message: { Text(nearbyOrderError ?? "") }
        .task(id: addressCopyFeedback?.id) {
            guard addressCopyFeedback != nil else { return }
            do {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                addressCopyFeedback = nil
            } catch {}
        }
    }

    private func dayTabs(_ trip: TripDocument) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                dayTab("전체", id: "section-all", isSelected: showsAllDays) {
                    guard !showsAllDays else { return }
                    scrollToken = ""
                    showsAllDays = true
                    if selected == 0 { selected = 1 }
                }
                ForEach(0...trip.dayCount, id: \.self) { number in
                    dayTab(number == 0 ? "예비 목록" : "\(number)일차",
                           id: number == 0 ? "section-reserve" : "section-day-\(number)",
                           isSelected: !showsAllDays && number == selected) {
                        if showsAllDays { scrollToken = "" }
                        selected = number
                        showsAllDays = false
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func dayTab(_ title: String, id: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.bold())
                .foregroundStyle(isSelected ? accent : TripPlotTheme.secondaryText)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(isSelected ? TripPlotRootTab.trips.selectedSurface : TripPlotTheme.softSurface, in: Capsule())
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func sectionSummary(_ trip: TripDocument, group: ItineraryDayGroup) -> some View {
        let day = group.section.token
        let date = day > 0 ? TripDate.date(trip.startDate).flatMap {
            TripDate.calendar.date(byAdding: .day, value: day - 1, to: $0)
        } : nil
        var style = Date.FormatStyle().month(.defaultDigits).day(.defaultDigits).weekday(.abbreviated)
        style.locale = Locale(identifier: "ko_KR")
        style.timeZone = TripDate.calendar.timeZone
        let title = group.section.title + (date.map { " · \($0.formatted(style))" } ?? "")
        return HStack(spacing: 8) {
            Text(title)
                .font(.subheadline.bold())
                .foregroundStyle(TripPlotTheme.primaryText)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(showsAllDays ? "itinerary-all-day-\(day)" : "itinerarySectionSummary")
            Spacer(minLength: 0)
            if let list = try? group.rows.get() {
                Text("\(list.count)곳")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(TripPlotTheme.secondaryText)
                if day > 0 {
                    nearbyOrderButtons(trip, day: day)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
    }

    @ViewBuilder
    private func nearbyOrderButtons(_ trip: TripDocument, day: Int) -> some View {
        let sorted = TripSchedule.usesDistanceOrder(in: .day(day), trip: trip)
        Button {
            do { nearbyOrder = try NearbyScheduleOrder(trip: trip, day: day, resolved: map.resolved) }
            catch { nearbyOrderError = error.localizedDescription }
        } label: {
            Label("가까운 순 정렬", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .foregroundStyle(sorted ? Color.white : accent)
                .background(sorted ? accent : TripPlotRootTab.trips.selectedSurface, in: Capsule())
                .frame(minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(day)일차 가까운 순 정렬")
        .accessibilityValue(sorted ? "거리순 적용됨" : "")
        .accessibilityIdentifier("nearbyOrder-\(day)")
        if store.canUndoNearbyOrder(in: trip, day: day) {
            Button {
                do { try store.undoNearbyOrder(in: tripID, day: day) }
                catch { nearbyOrderError = error.localizedDescription }
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .foregroundStyle(accent)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(day)일차 정렬 실행 취소")
            .accessibilityIdentifier("undoNearbyOrder-\(day)")
        }
    }

    private func timelineList(_ trip: TripDocument) -> some View {
        ScrollViewReader { proxy in
            let list = List {
                if showsAllDays {
                    ForEach(groups) { group in
                        Section {
                            timelineRows(group, trip: trip)
                        } header: {
                            sectionSummary(trip, group: group)
                                .listRowInsets(EdgeInsets())
                                .background(TripPlotTheme.softSurface)
                        }
                    }
                } else if let group = groups.first {
                    timelineRows(group, trip: trip)
                }
            }
            Group {
                if #available(iOS 17, *) {
                    list
                        .contentMargins(.top, 0, for: .scrollContent)
                        .contentMargins(.horizontal, 0, for: .scrollContent)
                } else {
                    list
                }
            }
            .listStyle(.plain)
            .coordinateSpace(name: "itinerary-list")
            .accessibilityIdentifier("itinerary-list")
            .onAppear { if !scrollToken.isEmpty { proxy.scrollTo(scrollToken, anchor: .top) } }
            .onChange(of: focusedToken) { token in if let token { proxy.scrollTo(token, anchor: .top) } }
            .onPreferenceChange(VisibleItineraryRows.self) { positions in
                if let first = positions.filter({ $0.value.maxY > 0 }).min(by: { $0.value.minY < $1.value.minY })?.key,
                   first != scrollToken {
                    scrollToken = first
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func timelineRows(_ group: ItineraryDayGroup, trip: TripDocument) -> some View {
        ForEach(TripLodging.daily(in: trip, day: group.section.token)) { stay in
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(stay.lodging.name).font(.subheadline.bold())
                    Text(stay.labels.joined(separator: " · ")).font(.footnote)
                    if !stay.lodging.address.isEmpty { Text(stay.lodging.address).font(.footnote) }
                }
            } icon: {
                Image(systemName: "bed.double").foregroundStyle(accent)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("dayLodging-\(group.section.token)-\(stay.id)")
        }
        switch group.rows {
        case .failure(let issue):
            Text(issue.localizedDescription).font(.footnote).foregroundStyle(TripPlotTheme.danger)
        case .success(let items):
            if items.isEmpty {
                Text(showsAllDays ? "등록된 일정이 없어요." : "지도에서 장소를 검색하거나 지도를 길게 눌러 위치를 추가할 수 있어요.")
                    .font(.footnote)
                    .foregroundStyle(TripPlotTheme.secondaryText)
            }
            ForEach(items) { row in
                let highlighted = row.key != nil && row.key == highlightedItem
                let scrollID = row.key?.token ?? "\(group.id):\(row.id)"
                timelineRow(row, section: group.section, highlighted: highlighted)
                    .id(scrollID)
                    .background(GeometryReader { geometry in
                        Color.clear.preference(key: VisibleItineraryRows.self,
                                               value: [scrollID: geometry.frame(in: .named("itinerary-list"))])
                    })
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(highlighted ? TripPlotRootTab.trips.selectedSurface : Color.clear)
            }
        }
    }

    private func timelineRow(_ row: ItineraryRow, section: ScheduleSection, highlighted: Bool) -> some View {
        let title = TripMapProjection.placeLabel(row.item, resolved: map.resolved)
        let address = placeAddress(row.item)
        return HStack(spacing: 0) {
            if let key = row.key {
                Button { onShowMap(key, section) } label: {
                    ItineraryTimelinePlace(row: row, title: title, address: address, highlighted: highlighted,
                                           showsOrderLock: section.token > 0 && TripSchedule.isRouteOrderFixed(row.item))
                }
                .buttonStyle(.plain)
                .highPriorityGesture(LongPressGesture().onEnded { _ in copyAddress(address) })
                .accessibilityAddTraits(highlighted ? .isSelected : [])
                .accessibilityHint("지도에서 이 장소로 이동")
                .accessibilityActions {
                    if !address.isEmpty { Button("주소 복사") { copyAddress(address) } }
                }
                .accessibilityIdentifier("show-itinerary-place-\(row.id)")
                Button {
                    detailsTarget = .init(tripID: tripID, section: section, key: key, item: row.item)
                } label: {
                    Image(systemName: "info.circle")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(accent)
                .accessibilityLabel("장소 상세")
                .accessibilityHint(title)
                .accessibilityIdentifier("itineraryBusinessDetailsQuick")
                Button { actionTarget = .init(tripID: tripID, section: section, key: key, item: row.item) } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(accent)
                .accessibilityLabel("장소 작업")
                .accessibilityHint(title)
                .accessibilityIdentifier("placeActions")
            } else {
                ItineraryTimelinePlace(row: row, title: title, address: address, highlighted: false, showsOrderLock: false)
                    .onLongPressGesture { copyAddress(address) }
                    .accessibilityActions {
                        if !address.isEmpty { Button("주소 복사") { copyAddress(address) } }
                    }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func placeAddress(_ item: [String: Any]) -> String {
        let address = (item["loc"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty { return address }
        guard let placeID = PlacePresentation.googlePlaceID(in: item) else { return "" }
        return map.resolved[placeID]?.address.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private func copyAddress(_ address: String) {
        let message = address.isEmpty ? "복사할 주소가 없어요" : "주소를 복사했어요"
        if !address.isEmpty {
            UIPasteboard.general.string = address
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        addressCopyFeedback = (UUID(), message)
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    private func finishActions(then action: @escaping () -> Void) {
        afterActionsDismiss = action
        actionTarget = nil
    }
}

private struct ItineraryTimelinePlace: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .footnote) private var timeWidth: CGFloat = 42
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth: CGFloat = 22
    let row: ItineraryRow
    let title: String
    let address: String
    let highlighted: Bool
    let showsOrderLock: Bool

    private let accent = TripPlotRootTab.trips.accent

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    number
                    VStack(alignment: .leading, spacing: 4) { time; details }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    number
                    time.frame(width: timeWidth, alignment: .leading)
                    details
                }
            }
        }
        .padding(.leading, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var time: some View {
        let value = row.item["time"] as? String ?? ""
        let hasTime = !value.isEmpty && TripSchedule.validTime(value)
        return Text(hasTime ? value : "미정")
            .font(.footnote.weight(.semibold).monospacedDigit())
            .foregroundStyle(hasTime ? accent : TripPlotTheme.secondaryText)
            .accessibilityLabel(hasTime ? value : "시간 미정")
    }

    private var number: some View {
        Text("\(row.number)")
            .font(.caption.weight(.bold).monospacedDigit())
            .foregroundStyle(highlighted ? Color.white : accent)
            .padding(.horizontal, 5)
            .frame(minWidth: 23, minHeight: 23)
            .background(highlighted ? accent : TripPlotRootTab.trips.selectedSurface, in: Capsule())
            .accessibilityLabel("\(row.number)번")
    }

    private var details: some View {
        let nameWords = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let addressWords = address.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(emoji)
                .font(.subheadline)
                .lineLimit(1)
                .frame(width: iconWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if showsOrderLock {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(accent)
                            .accessibilityLabel("거리순 정렬에서 고정됨")
                    }
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(TripPlotTheme.primaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                }
                if !address.isEmpty && nameWords.caseInsensitiveCompare(addressWords) != .orderedSame {
                    Text(address).font(.caption).foregroundStyle(TripPlotTheme.secondaryText).lineLimit(1)
                }
                if let memo = row.item["memo"] as? String, !memo.isEmpty {
                    Text(memo).font(.caption).foregroundStyle(TripPlotTheme.secondaryText).lineLimit(1)
                }
            }
        }
        .multilineTextAlignment(.leading)
    }

    private var emoji: String {
        let stored = (row.item["emoji"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !stored.isEmpty { return stored }
        let category = row.item["category"] as? String
        return ItineraryIcon.options.first { $0.category == category }?.id ?? "📍"
    }
}

private struct ItineraryPlaceActionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isExpanded = false
    @State private var fittedCompactHeight: CGFloat?
    @State private var showingDestinations = false
    @State private var showingAddress = false
    @State private var showingAddressCard = false
    @State private var confirmingDelete = false
    @State private var error: String?

    let title: String
    let icon: String
    let address: String
    let storedCoordinate: Coordinate?
    let googleAttributions: [String]?
    let section: ScheduleSection
    let trip: TripDocument
    let isRouteOrderFixed: Bool
    let onMap: () -> Void
    let onEdit: () -> Void
    let onDetails: () -> Void
    let onReservationFiles: () -> Void
    let onSave: () throws -> Void
    let onToggleRouteOrderFixed: () throws -> Void
    let onMove: (ScheduleSection) throws -> Void
    let onDelete: () throws -> Void

    private let accent = TripPlotRootTab.trips.accent
    private let cardSpacing: CGFloat = 10

    private var compactDetent: PresentationDetent {
        let base: CGFloat = address.isEmpty ? 418 : 478
        return .height(fittedCompactHeight ?? (base + (section.token > 0 ? 48 : 0)))
    }

    private var fitsCollapsedMenu: Bool {
        !dynamicTypeSize.isAccessibilitySize && !isExpanded
            && !showingDestinations && !showingAddress && !confirmingDelete && error == nil
    }

    private var detentSelection: Binding<PresentationDetent> {
        Binding {
            isExpanded ? .large : compactDetent
        } set: {
            isExpanded = $0 == .large
        }
    }

    var body: some View {
        GeometryReader { sheet in
            let bottomInset = sheet.safeAreaInsets.bottom
            menuContent
                .onGeometryChange(for: CGFloat.self) { content in
                    // The system adds the bottom safe area to a custom detent.
                    (content.size.height - bottomInset).rounded(.up)
                } action: { height in
                    guard fitsCollapsedMenu, height > 0, height < sheet.size.height else { return }
                    fittedCompactHeight = height
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea(.container, edges: fitsCollapsedMenu ? .bottom : [])
        }
        .background(TripPlotTheme.softSurface)
        .foregroundStyle(TripPlotTheme.primaryText)
        .tint(accent)
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [compactDetent, .large],
                             selection: dynamicTypeSize.isAccessibilitySize ? .constant(.large) : detentSelection)
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled()
        .sheet(isPresented: $showingAddressCard) {
            DestinationAddressCard(title: title, address: address, country: trip.country,
                                   coordinate: storedCoordinate, googleAttributions: googleAttributions)
        }
    }

    private var menuContent: some View {
        VStack(spacing: 0) {
            header
                .padding(.top, 18)
                .padding(.bottom, 12)
            ViewThatFits(in: .vertical) {
                actionCards.fixedSize(horizontal: false, vertical: true)
                ScrollView { actionCards }
            }
            .disabled(confirmingDelete)
            if confirmingDelete {
                Spacer(minLength: 0)
            }
            footer
                .layoutPriority(1)
        }
    }

    private var actionCards: some View {
        VStack(spacing: cardSpacing) {
            TripPlotCard(padding: 0) {
                VStack(spacing: 0) {
                    Button(action: onMap) { actionRow("지도에서 보기", icon: "map") }
                    Divider().padding(.horizontal, 12)
                    Button { perform(onSave) } label: { actionRow("저장 장소에 추가", icon: "heart") }
                    Divider().padding(.horizontal, 12)
                    Button(action: onEdit) { actionRow("장소 편집", icon: "pencil") }
                    Divider().padding(.horizontal, 12)
                    Button(action: onReservationFiles) { actionRow("예약 파일", icon: "paperclip", chevron: "chevron.right") }
                        .accessibilityIdentifier("itineraryReservationFiles")
                    if section.token > 0 {
                        Divider().padding(.horizontal, 12)
                        Button { perform(onToggleRouteOrderFixed) } label: {
                            actionRow(isRouteOrderFixed ? "정렬 고정 해제" : "거리순 정렬에서 고정",
                                      icon: isRouteOrderFixed ? "lock.open" : "lock")
                        }
                        .accessibilityIdentifier("toggleRouteOrderFixed")
                    }
                }
                .buttonStyle(.plain)
            }
            TripPlotCard(padding: 0) {
                VStack(spacing: 0) {
                    Button {
                        showingDestinations.toggle()
                        if showingDestinations { isExpanded = true }
                    } label: {
                        actionRow("다른 날짜로 이동", icon: "calendar", chevron: showingDestinations ? "chevron.up" : "chevron.down")
                    }
                    .accessibilityValue(showingDestinations ? "펼침" : "접힘")
                    if showingDestinations {
                        Divider().padding(.horizontal, 12)
                        destinations
                    }
                }
                .buttonStyle(.plain)
            }
            if !address.isEmpty {
                TripPlotCard(padding: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            showingAddress.toggle()
                            if showingAddress { isExpanded = true }
                        } label: {
                            actionRow("주소 보기", icon: "mappin.and.ellipse", chevron: showingAddress ? "chevron.up" : "chevron.down")
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(showingAddress ? "펼침" : "접힘")
                        if showingAddress {
                            Text(address)
                                .font(.subheadline)
                                .foregroundStyle(TripPlotTheme.secondaryText)
                                .textSelection(.enabled)
                                .padding(.horizontal, 14)
                                .padding(.bottom, 12)
                            Button("현지어 목적지 카드", systemImage: "text.viewfinder") { showingAddressCard = true }
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.bottom, 14)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, TripPlotTheme.pageInset)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(icon.isEmpty ? "📍" : icon)
                .font(.title2)
                .frame(width: 44, height: 44)
                .background(TripPlotRootTab.trips.selectedSurface, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("장소 관리 · \(section.title)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            Button(action: onDetails) {
                Text("장소 상세")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(accent.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("itineraryBusinessDetails")
            Button("닫기", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44)
                .background(TripPlotTheme.surface, in: Circle())
                .contentShape(Circle())
                .buttonStyle(.plain)
                .foregroundStyle(TripPlotTheme.slate)
                .accessibilityIdentifier("itineraryActionsClose")
        }
        .padding(.horizontal, TripPlotTheme.pageInset)
    }

    private var destinations: some View {
        let start = TripDate.date(trip.startDate)
        return LazyVStack(spacing: 0) {
            ForEach(0...trip.dayCount, id: \.self) { day in
                let destination: ScheduleSection = day == 0 ? .reserve : .day(day)
                if destination != section {
                    let date = day > 0 ? start.flatMap { TripDate.calendar.date(byAdding: .day, value: day - 1, to: $0) } : nil
                    let dateText = date.map(TripDate.string)
                    Button { perform { try onMove(destination) } } label: {
                        HStack(spacing: 8) {
                            Text(destination.title)
                            if let dateText {
                                Text(dateText)
                                    .font(.footnote.monospacedDigit())
                                    .foregroundStyle(TripPlotTheme.secondaryText)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "arrow.right").font(.caption.weight(.semibold)).foregroundStyle(accent)
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("\(destination.title)\(day == 0 ? "으로" : "로") 이동")
                    .accessibilityValue(dateText ?? "")
                    .accessibilityIdentifier("itineraryMove-\(day)")
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if confirmingDelete {
                Text("이 장소를 삭제할까요?")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text("이 장소와 연결된 예약 파일이 이 기기에서 삭제돼요. 지출 기록은 유지돼요.")
                    .font(.footnote)
                    .foregroundStyle(TripPlotTheme.secondaryText)
                HStack(spacing: 8) {
                    Button("취소", role: .cancel) { confirmingDelete = false; error = nil }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: TripPlotTheme.controlRadius))
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("itineraryDeleteCancel")
                    Button("장소 삭제", role: .destructive) { perform(onDelete) }
                        .buttonStyle(TripPlotPrimaryButtonStyle(accent: TripPlotTheme.danger))
                        .accessibilityIdentifier("itineraryDeleteConfirm")
                }
            } else {
                TripPlotCard(padding: 0) {
                    Button(role: .destructive) {
                        error = nil
                        confirmingDelete = true
                    } label: {
                        actionRow("장소 삭제", icon: "trash", color: TripPlotTheme.danger)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("itineraryDelete")
                }
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(TripPlotTheme.danger)
            }
        }
        .padding(.horizontal, TripPlotTheme.pageInset)
        .padding(.top, confirmingDelete ? 8 : cardSpacing)
        .padding(.bottom, confirmingDelete ? 8 : 16)
        .background(confirmingDelete ? TripPlotTheme.surface : TripPlotTheme.softSurface)
    }

    private func actionRow(_ title: String, icon: String, chevron: String? = nil, color: Color? = nil) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .frame(width: 32, height: 32)
                .foregroundStyle(color ?? accent)
                .background((color ?? accent).opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(color ?? TripPlotTheme.primaryText)
            Spacer(minLength: 0)
            if let chevron {
                Image(systemName: chevron)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(TripPlotTheme.secondaryText)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct NearbyOrderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    let order: NearbyScheduleOrder
    let resolved: [String: ResolvedPlace]
    let onApply: () throws -> Void
    private let accent = TripPlotRootTab.trips.accent

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TripPlotCard(accent: accent) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("첫 장소, 식사 시간, 직접 고정한 일정을 유지해요. 그 사이의 장소를 가까운 순으로 정렬해요.")
                                .font(.subheadline)
                            HStack(spacing: 12) {
                                distanceColumn("정렬 전", meters: order.beforeMeters)
                                Image(systemName: "arrow.right").foregroundStyle(accent).accessibilityHidden(true)
                                distanceColumn("정렬 후", meters: order.afterMeters)
                            }
                            Text("위치가 있는 장소 사이의 직선거리 합계예요.")
                                .font(.caption)
                                .foregroundStyle(TripPlotTheme.secondaryText)
                            if order.afterMeters > order.beforeMeters + 1 {
                                Label("이 순서로 바꾸면 전체 이동 거리가 늘어나요.", systemImage: "exclamationmark.triangle")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(TripPlotTheme.danger)
                            }
                        }
                    }
                    if let message = order.unavailable?.rawValue {
                        Text(message).font(.footnote.weight(.semibold)).foregroundStyle(TripPlotTheme.primaryText)
                    }
                    if order.missingCount > 0 {
                        Text("위치가 없는 \(order.missingCount)곳은 기존 자리에 두고 거리 합계에서 제외해요.")
                            .font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                    }
                    if order.restoredTimeSlots {
                        Text("뒤섞인 시간대를 시간순으로 복원했어요.")
                            .font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                    }
                    if !order.rows.isEmpty {
                        TripPlotCard(accent: accent) {
                            VStack(spacing: 0) {
                                ForEach(order.rows.indices, id: \.self) { index in
                                    previewRow(order.rows[index], index: index)
                                    if index + 1 < order.rows.count { Divider() }
                                }
                            }
                        }
                    }
                    if order.unavailable == nil {
                        Text("장소는 기존 시간대에 다시 배치하며, 예약 정보와 메모는 장소와 함께 유지돼요.")
                            .font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                    }
                }
                .padding(TripPlotTheme.pageInset)
            }
            .background(TripPlotTheme.softSurface)
            .navigationTitle("\(order.day)일차 가까운 순 정렬")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if order.unavailable == nil {
                    Button("이 순서로 적용") {
                        do { try onApply(); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                    .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
                    .accessibilityIdentifier("applyNearbyOrder")
                    .padding(.horizontal, TripPlotTheme.pageInset)
                    .padding(.vertical, 8)
                    .background(.regularMaterial)
                }
            }
            .alert("정렬을 적용할 수 없어요", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) {
                Button("닫기", role: .cancel) { dismiss() }
            } message: { Text(error ?? "") }
        }
        .tint(accent)
        .interactiveDismissDisabled()
    }

    private func distanceColumn(_ title: String, meters: Double) -> some View {
        let distance = meters < 1_000
            ? "\(meters.formatted(.number.precision(.fractionLength(0)))) m"
            : "\((meters / 1_000).formatted(.number.precision(.fractionLength(1)))) km"
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(TripPlotTheme.secondaryText)
            Text(distance).font(.headline.monospacedDigit()).foregroundStyle(TripPlotTheme.primaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(TripPlotRootTab.trips.selectedSurface, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private func previewRow(_ row: NearbyScheduleOrder.Row, index: Int) -> some View {
        HStack(spacing: 10) {
            Text("\(index + 1)")
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(accent)
                .frame(width: 28, height: 28)
                .background(TripPlotRootTab.trips.selectedSurface, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(TripMapProjection.placeLabel(row.item, resolved: resolved)).font(.subheadline.weight(.semibold))
                if row.isFixed {
                    Label("고정 · 순서와 시간 유지", systemImage: "lock.fill")
                        .foregroundStyle(accent)
                } else if row.isMeal {
                    Text("식사 · 기존 시간 유지")
                } else if !row.hasLocation {
                    Text("위치 없음 · 자리 유지")
                } else if index == 0 {
                    Text("출발점 유지")
                } else if row.previousIndex != index {
                    Text("기존 \(row.previousIndex + 1)번째")
                }
            }
            .font(.caption)
            .foregroundStyle(TripPlotTheme.secondaryText)
            Spacer(minLength: 0)
            let time = row.item["time"] as? String ?? ""
            Text(time.isEmpty ? "미지정" : time)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(accent)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

struct ItineraryDayGroup: Identifiable {
    let section: ScheduleSection
    let rows: Result<[ItineraryRow], Error>
    var id: Int { section.token }

    init(section: ScheduleSection, trip: TripDocument) {
        self.section = section
        rows = Result {
            try TripSchedule.itemsInVisitOrder(in: section, trip: trip).enumerated()
                .map { ItineraryRow(index: $0.offset, item: $0.element) }
        }
    }
}

struct ItineraryRow: Identifiable {
    let index: Int
    let item: [String: Any]
    let key: ItemKey?
    var number: Int { index + 1 }
    var id: String { key?.token ?? "invalid:\(index)" }

    init(index: Int, item: [String: Any]) {
        self.index = index
        self.item = item
        key = item["id"].flatMap { try? ItemKey(json: $0) }
    }
}
private struct ItineraryReservationFilesView: View {
    @EnvironmentObject private var store: NativeTripStore
    @Environment(\.dismiss) private var dismiss
    let target: ItineraryPlaceEditTarget
    let title: String
    let storage: ReservationFileStore

    @State private var files: [ReservationFile] = []
    @State private var importing = false
    @State private var working = true
    @State private var previewURL: URL?
    @State private var pendingRemoval: UUID?
    @State private var error: String?

    private let accent = TripPlotRootTab.trips.accent

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(title).font(.headline)
                    Label("파일은 이 기기에만 저장돼요. 저장한 파일은 인터넷 없이도 열 수 있어요.", systemImage: "iphone")
                        .font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                    if files.isEmpty && !working {
                        TripPlotEmptyState(title: "첨부한 파일이 없어요.",
                                           message: "예약 확인서, 승차권 PDF 또는 사진을 추가할 수 있어요.",
                                           symbol: "paperclip", accent: accent)
                    }
                    ForEach(files) { file in fileRow(file) }
                    if working { ProgressView().frame(maxWidth: .infinity) }
                    if let error { Text(error).font(.footnote).foregroundStyle(TripPlotTheme.danger) }
                }
                .padding(TripPlotTheme.pageInset)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom) {
                Button("파일 추가", systemImage: "paperclip") {
                    pendingRemoval = nil
                    importing = true
                }
                .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
                .disabled(working)
                .accessibilityIdentifier("addReservationFile")
                .padding(TripPlotTheme.pageInset)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
                .background(TripPlotTheme.softSurface)
            }
            .background(TripPlotTheme.softSurface)
            .navigationTitle("예약 파일")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("닫기") { dismiss() }.disabled(working)
                }
            }
        }
        .interactiveDismissDisabled()
        .tint(accent)
        .task {
            await reload()
            working = false
        }
        .onChange(of: store.reservationFiles?.root) { root in
            guard root != storage.root else { return }
            previewURL = nil
            dismiss()
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: ReservationFileStore.contentTypes,
                      allowsMultipleSelection: true, onCompletion: importFiles)
        .quickLookPreview($previewURL)
    }

    private func fileRow(_ file: ReservationFile) -> some View {
        TripPlotCard(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button { previewURL = file.url } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(file.name).font(.subheadline.weight(.semibold))
                                Text(ByteCountFormatter.string(fromByteCount: Int64(file.byteCount), countStyle: .file))
                                    .font(.caption).foregroundStyle(TripPlotTheme.secondaryText)
                            }
                        } icon: {
                            Image(systemName: file.url.pathExtension.lowercased() == "pdf" ? "doc.text" : "photo")
                                .foregroundStyle(accent)
                        }
                        .foregroundStyle(TripPlotTheme.primaryText)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("파일 미리보기")
                    Button {
                        pendingRemoval = file.id
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(TripPlotTheme.danger)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(file.name) 삭제")
                }
                if pendingRemoval == file.id {
                    HStack {
                        Text("이 파일을 삭제할까요?").font(.footnote)
                        Spacer()
                        Button("취소") { pendingRemoval = nil }
                        Button("삭제", role: .destructive) { remove(file) }
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                }
            }
            .disabled(working)
        }
    }

    private func reload() async {
        do { files = try await storage.files(tripID: target.tripID, item: target.key) }
        catch { self.error = "첨부 목록을 불러오지 못했어요. \(error.localizedDescription)" }
    }

    private func importFiles(_ result: Result<[URL], Error>) {
        guard storage.root == store.reservationFiles?.root else { return }
        switch result {
        case .success(let sources):
            working = true
            error = nil
            Task {
                var failures = [String]()
                for source in sources {
                    do { try await storage.add(source, tripID: target.tripID, item: target.key) }
                    catch { failures.append("\(source.lastPathComponent) · \(error.localizedDescription)") }
                }
                if !failures.isEmpty { error = failures.joined(separator: "\n") }
                await reload()
                working = false
            }
        case .failure(let failure):
            error = failure.localizedDescription
        }
    }

    private func remove(_ file: ReservationFile) {
        guard storage.root == store.reservationFiles?.root else { return }
        working = true
        pendingRemoval = nil
        error = nil
        Task {
            do { try await storage.remove(id: file.id, tripID: target.tripID, item: target.key) }
            catch { self.error = "파일을 삭제하지 못했어요. \(error.localizedDescription)" }
            await reload()
            working = false
        }
    }
}

private struct VisibleItineraryRows:PreferenceKey {
    static var defaultValue=[String:CGRect]()
    static func reduce(value:inout [String:CGRect],nextValue:()->[String:CGRect]) { value.merge(nextValue(),uniquingKeysWith:{$1}) }
}
