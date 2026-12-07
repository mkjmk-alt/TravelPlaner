import SwiftUI
import NativeCore
import UIKit

struct TravelDetailsView: View {
    @EnvironmentObject private var store: NativeTripStore
    @EnvironmentObject private var account: NativeAccountStore
    @EnvironmentObject private var monitor: FlightStatusMonitor
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let tripID: String
    @State private var draft: [String: String] = [:]
    @State private var original: [String: String]?
    @State private var editorAccountID: String?
    @State private var error: String?
    @State private var isEnabling = false
    @State private var notificationResult: FlightStatusMonitor.OptInResult?
    @State private var editingTime: FlightTimeField?
    @State private var timeDraft = Date()

    private static let flightKeys = [
        "flightNumber", "departure", "arrival",
        "flightDepartureDate", "flightDepartureTime", "flightArrivalDate", "flightArrivalTime",
        "flightBoardingDate", "flightBoardingTime"
    ]
    private static let detailKeys = flightKeys + ["stayName", "stayAddress"]
    private let accent = TripPlotTheme.sky

    private var trip: TripDocument? { store.trips.first { $0.id == tripID } }
    private var canSave: Bool {
        original != nil && savedDetails != nil && editorAccountID == account.userID && draft != original
    }

    private var savedDetails: [String: String]? {
        if let userID = account.dataAccountID, !store.canSync(accountID: userID) { return nil }
        guard let details = trip?.raw["travelDetails"] as? [String: Any] else { return nil }
        return Dictionary(uniqueKeysWithValues: Self.detailKeys.map { ($0, details[$0] as? String ?? "") })
    }

    private var hasSavedFlight: Bool {
        guard editorAccountID == account.userID, let savedDetails else { return false }
        return Self.flightKeys.allSatisfy { draft[$0] == savedDetails[$0] } && monitor.hasSavedFlight(tripID)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: TripPlotTheme.sectionSpacing) {
                if let trip {
                    Text(trip.name)
                        .font(.title3.bold())
                        .foregroundStyle(TripPlotTheme.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    flightCard
                    lodgingCard(trip)
                    flightStatusSection
                } else {
                    TripPlotEmptyState(title: "여행을 찾을 수 없어요", message: "내 여행에서 예약 정보를 확인할 여행을 열어주세요.",
                                       symbol: "airplane", accent: accent)
                }
            }
            .frame(maxWidth: 620)
            .padding(TripPlotTheme.pageInset)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if trip != nil { saveBar }
        }
        .background(TripPlotTheme.softSurface)
        .tint(accent)
        .navigationTitle("항공·숙소 정보")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingTime) { time in
            flightTimeSheet(time)
        }
        .onAppear(perform: load)
        .onChange(of: account.userID) { _ in load() }
        .onChange(of: savedDetails) { _ in
            if original == nil || draft == original { load() }
        }
    }

    private var fieldLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
    }

    private var flightCard: some View {
        TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 14) {
                TripPlotCardHeading(title: "항공", symbol: "airplane", accent: accent)
                detailsField("항공편 번호", key: "flightNumber", placeholder: "예: KE765")
                    .keyboardType(.asciiCapable)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                fieldLayout {
                    detailsField("출발지", key: "departure", placeholder: "예: 인천")
                    detailsField("도착지", key: "arrival", placeholder: "예: 삿포로")
                }
                fieldLayout {
                    datePicker("현지 출발일", key: "flightDepartureDate")
                    timePicker(.departure)
                }
                fieldLayout {
                    datePicker("현지 도착일", key: "flightArrivalDate")
                    timePicker(.arrival)
                }
                Text("날짜와 시각은 각 공항의 현지 기준으로 입력해 주세요.")
                    .font(.footnote)
                    .foregroundStyle(TripPlotTheme.secondaryText)
                DisclosureGroup("탑승 정보") {
                    fieldLayout {
                        datePicker("탑승일", key: "flightBoardingDate")
                        timePicker(.boarding)
                    }
                    .padding(.top, 8)
                }
                .font(.subheadline)
            }
        }
    }

    private func datePicker(_ title: String, key: String) -> some View {
        let selected = TripDate.date(draft[key] ?? "")
        let selection = Binding(
            get: {
                TripDate.date(draft[key] ?? "") ?? TripDate.date(draft["flightDepartureDate"] ?? "")
                    ?? trip.flatMap { TripDate.date($0.startDate) } ?? Date()
            },
            set: { draft[key] = TripDate.string($0) }
        )
        return TripPlotDateField(
            selection: selection, title: title, theme: .memory, centered: true,
            emptyLabel: selected == nil ? "날짜 미정" : nil,
            onClear: selected == nil ? nil : { draft[key] = "" }
        )
        .accessibilityIdentifier(key)
    }

    private func timePicker(_ time: FlightTimeField) -> some View {
        let value = draft[time.rawValue] ?? ""
        return TripPlotPickerField(title: time.title, value: value.isEmpty ? "시간 미정" : value,
                                   symbol: "clock", theme: .memory, centered: true) {
            dismissEditingKeyboard()
            let seconds = TripSchedule.validTime(value) && !value.isEmpty
                ? (Int(value.prefix(2)) ?? 0) * 3600 + (Int(value.suffix(2)) ?? 0) * 60
                : 9 * 3600
            timeDraft = Date(timeIntervalSince1970: TimeInterval(seconds))
            editingTime = time
        }
        .accessibilityIdentifier(time.rawValue)
    }

    private func flightTimeSheet(_ time: FlightTimeField) -> some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    TripPlotCard(padding: 0, accent: accent) {
                        DatePicker(time.title, selection: $timeDraft, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.wheel)
                            .labelsHidden()
                            .frame(maxWidth: .infinity)
                    }
                    Button("시간 미정") {
                        draft[time.rawValue] = ""
                        editingTime = nil
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: 520)
                .padding(TripPlotTheme.pageInset)
                .frame(maxWidth: .infinity)
            }
            .background(TripPlotTheme.softSurface)
            .navigationTitle("\(time.title) 선택")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { editingTime = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") {
                        let clock = TripDate.calendar.dateComponents([.hour, .minute], from: timeDraft)
                        draft[time.rawValue] = String(format: "%02d:%02d", clock.hour ?? 0, clock.minute ?? 0)
                        editingTime = nil
                    }
                }
            }
        }
        .tint(accent)
        .environment(\.locale, Locale(identifier: "ko_KR"))
        .environment(\.calendar, TripDate.calendar)
        .environment(\.timeZone, TripDate.calendar.timeZone)
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .interactiveDismissDisabled()
    }

    private func lodgingCard(_ trip: TripDocument) -> some View {
        TripPlotCard {
            VStack(alignment: .leading, spacing: 12) {
                TripPlotCardHeading(title: "숙소", symbol: "bed.double", accent: accent)
                if account.dataAccountID.map({ store.canSync(accountID: $0) }) ?? true {
                    LodgingList(trip: trip)
                        .id(account.userID)
                }
                if !(original?["stayName"] ?? "").isEmpty || !(original?["stayAddress"] ?? "").isEmpty {
                    DisclosureGroup("기존 숙소 정보") {
                        detailsField("숙소 이름", key: "stayName", placeholder: "예: 삿포로 호텔")
                        detailsField("숙소 주소", key: "stayAddress", placeholder: "숙소의 도로명 주소", multiline: true)
                    }
                }
            }
        }
    }

    private func detailsField(_ title: String, key: String, placeholder: String, multiline: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TripPlotTheme.primaryText)
                .accessibilityHidden(true)
            TextField(title, text: field(key), prompt: Text(placeholder).foregroundColor(TripPlotTheme.secondaryText),
                      axis: multiline ? .vertical : .horizontal)
                .lineLimit(multiline ? 2...4 : 1...1)
                .modifier(TripPlotInputStyle())
                .accessibilityIdentifier("travelDetails-\(key)")
        }
    }

    private var flightStatusSection: some View {
        TripPlotCard {
            VStack(alignment: .leading, spacing: 12) {
                TripPlotCardHeading(title: "항공편 상태", symbol: "bell.badge", accent: accent)
                if hasSavedFlight, let status = monitor.snapshot(for: tripID) {
                    FlightStatusSummary(status: status)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(TripPlotRootTab.memory.selectedSurface, in: RoundedRectangle(cornerRadius: 12))
                }
                Toggle("항공편 변경 알림", isOn: Binding(
                    get: { monitor.isWatching(tripID) },
                    set: setTracking
                ))
                .font(.body.weight(.medium))
                .tint(TripPlotTheme.sky)
                .disabled(isEnabling || (!monitor.isWatching(tripID) && (!hasSavedFlight || !monitor.canWatch(tripID))))
                Text(trackingHelp)
                    .font(.footnote)
                    .foregroundStyle(TripPlotTheme.secondaryText)
                if hasSavedFlight && monitor.canLookUp(tripID) { flightLookup }
                if notificationResult == .permissionDenied {
                    Button("iPhone 알림 설정 열기") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    private var flightLookup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Task { await monitor.refresh(tripID) }
            } label: {
                if monitor.isChecking(tripID) {
                    ProgressView("항공편 조회 중").tint(.white)
                } else {
                    Label("항공편 상태 조회", systemImage: "arrow.clockwise")
                }
            }
            .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
            .disabled(monitor.isChecking(tripID))
            if let issue = monitor.error(for: tripID) {
                Label(issue, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(TripPlotTheme.secondaryText)
            }
        }
    }

    private var saveBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(TripPlotTheme.danger)
            }
            Button("변경사항 저장", systemImage: "checkmark.circle", action: save)
                .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
                .opacity(canSave ? 1 : 0.45)
                .disabled(!canSave)
                .accessibilityIdentifier("saveTravelDetails")
        }
        .frame(maxWidth: 620)
        .padding(.horizontal, TripPlotTheme.pageInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
    }

    private var trackingHelp: String {
        if account.userID == nil { return "로그인하면 저장한 항공편의 상태를 조회할 수 있어요." }
        if !hasSavedFlight { return "항공편 번호와 현지 출발일을 저장하면 조회할 수 있어요." }
        if notificationResult == .permissionDenied { return "TripPlot 알림을 허용한 뒤 변경 알림을 켜주세요." }
        if notificationResult == .unavailable { return "변경 알림을 켜지 못했어요. 잠시 후 다시 시도해주세요." }
        if !monitor.canLookUp(tripID) {
            return monitor.canWatch(tripID) ? "출발일이 가까워지면 항공편 상태를 조회할 수 있어요." : "항공편 상태 조회 기간이 지났어요."
        }
        if !monitor.canWatch(tripID) { return "지난 항공편은 상태 조회만 할 수 있어요." }
        return "게이트, 출발·도착 시간, 지연, 취소, 우회 운항이 바뀌면 알려드려요. 백그라운드 확인 시점은 iOS가 정해요."
    }

    private func field(_ key: String) -> Binding<String> {
        Binding(get: { draft[key] ?? "" }, set: { draft[key] = $0 })
    }

    private func setTracking(_ enabled: Bool) {
        notificationResult = nil
        guard enabled else {
            monitor.disable(tripID)
            return
        }
        guard hasSavedFlight else { return }
        let userID = account.userID
        isEnabling = true
        Task {
            let result = await monitor.enable(tripID)
            isEnabling = false
            guard account.userID == userID else { return }
            notificationResult = result
            if result == .enabled, monitor.canLookUp(tripID) { await monitor.refresh(tripID) }
        }
    }

    private func load() {
        editingTime = nil
        original = savedDetails
        editorAccountID = account.userID
        draft = savedDetails ?? [:]
        notificationResult = nil
        error = nil
    }

    private func save() {
        guard let original, savedDetails != nil, editorAccountID == account.userID else { return }
        do {
            try store.applyMemoryChange(tripID: tripID, change: .setTravelDetails(values: draft, expected: original))
            dismissEditingKeyboard()
            monitor.reconcile()
            load()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct LodgingList: View {
    let trip: TripDocument
    @EnvironmentObject private var store: NativeTripStore
    @State private var editing: TripLodging?
    @State private var deleting: TripLodging?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let stays = try? TripLodging.list(in: trip) {
                ForEach(stays) { stay in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(stay.name).font(.headline)
                        Text("체크인 \(stay.checkIn) \(stay.checkInTime) · 체크아웃 \(stay.checkOut) \(stay.checkOutTime)")
                            .font(.subheadline)
                        if !stay.address.isEmpty { Text(stay.address) }
                        if !stay.memo.isEmpty { Text(stay.memo) }
                        HStack {
                            Button("수정") { editing = stay }
                                .accessibilityLabel("\(stay.name) 수정")
                            Button("삭제", role: .destructive) { deleting = stay }
                                .accessibilityLabel("\(stay.name) 삭제")
                        }
                        .buttonStyle(.bordered)
                    }
                    Divider()
                }
                Button("숙소 추가", systemImage: "plus") { editing = TripLodging(trip: trip) }
            } else {
                Text("숙소 목록을 읽을 수 없습니다. 여행 백업을 확인해주세요.")
            }
            if let error { Text(error).foregroundStyle(TripPlotTheme.danger) }
        }
        .sheet(item: $editing) { stay in
            LodgingEditor(draft: stay) { updated in
                try store.applyMemoryChange(tripID: trip.id, change: .saveLodging(updated))
                error = nil
                editing = nil
            }
        }
        .alert("숙소를 삭제할까요?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { stay in
            Button("삭제", role: .destructive) {
                do {
                    try store.applyMemoryChange(tripID: trip.id, change: .deleteLodging(stay))
                    error = nil
                } catch { self.error = error.localizedDescription }
            }
            Button("취소", role: .cancel) {}
        } message: { stay in Text(stay.name) }
    }
}

private struct LodgingEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: TripLodging
    let save: (TripLodging) throws -> Void
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("숙소") {
                    TextField("숙소 이름", text: $draft.name)
                    TextField("주소 (선택)", text: $draft.address)
                    TextField("예약 메모 (선택)", text: $draft.memo, axis: .vertical)
                }
                Section("체크인") {
                    dateField("체크인 날짜", $draft.checkIn)
                    TextField("체크인 시간 (선택, HH:mm)", text: $draft.checkInTime)
                        .keyboardType(.numbersAndPunctuation)
                }
                Section("체크아웃") {
                    dateField("체크아웃 날짜", $draft.checkOut)
                    TextField("체크아웃 시간 (선택, HH:mm)", text: $draft.checkOutTime)
                        .keyboardType(.numbersAndPunctuation)
                }
                if let error { Text(error).foregroundStyle(TripPlotTheme.danger) }
            }
            .navigationTitle("숙소 편집")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("숙소 저장") {
                        do { try save(draft) } catch { self.error = error.localizedDescription }
                    }
                }
            }
        }
    }

    private func dateField(_ title: String, _ text: Binding<String>) -> some View {
        TripPlotDateField(selection: Binding(get: { TripDate.date(text.wrappedValue) ?? Date() },
                                             set: { text.wrappedValue = TripDate.string($0) }),
                          title: title, theme: .memory, emptyLabel: TripDate.date(text.wrappedValue) == nil ? "선택" : nil)
    }
}

private enum FlightTimeField: String, Identifiable {
    case departure = "flightDepartureTime"
    case arrival = "flightArrivalTime"
    case boarding = "flightBoardingTime"

    var id: Self { self }

    var title: String {
        switch self {
        case .departure: "출발 시각"
        case .arrival: "도착 시각"
        case .boarding: "탑승 시각"
        }
    }
}

private struct FlightStatusSummary: View {
    let status: FlightStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(statusTitle, systemImage: status.cancelled || status.diverted ? "exclamationmark.circle" : "airplane")
                .font(.subheadline.weight(.semibold))
            timing("출발", actual: status.actualDeparture, estimated: status.estimatedDeparture,
                   scheduled: status.scheduledDeparture, gate: status.departureGate)
            timing("도착", actual: status.actualArrival, estimated: status.estimatedArrival,
                   scheduled: status.scheduledArrival, gate: status.arrivalGate)
            Text("정보 기준 \(status.updatedAt.formatted(.dateTime.month().day().hour().minute())) · 기기 현지 시간")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }

    private var statusTitle: String {
        if status.cancelled { return "운항 취소" }
        if status.diverted { return "우회 운항" }
        if status.isDelayed { return "지연" }
        switch status.status.lowercased() {
        case "scheduled": return "운항 예정"
        case "active", "en_route", "en route": return "운항 중"
        case "departed": return "출발"
        case "landed", "arrived": return "도착"
        case "cancelled", "canceled": return "운항 취소"
        case "diverted": return "우회 운항"
        default: return status.status
        }
    }

    @ViewBuilder
    private func timing(_ title: String, actual: Date?, estimated: Date?, scheduled: Date?, gate: String?) -> some View {
        let time = actual ?? estimated ?? scheduled
        let gate = gate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if time != nil || !gate.isEmpty {
            LabeledContent(title) {
                VStack(alignment: .trailing, spacing: 2) {
                    if let time {
                        let kind = actual != nil ? "실제" : (estimated != nil ? "예상" : "예정")
                        Text("\(kind) \(time.formatted(.dateTime.month().day().hour().minute()))")
                    }
                    if let scheduled, scheduled != time {
                        Text("원래 예정 \(scheduled.formatted(.dateTime.month().day().hour().minute()))")
                            .foregroundStyle(.secondary)
                    }
                    if !gate.isEmpty { Text("게이트 \(gate)") }
                }
                .multilineTextAlignment(.trailing)
            }
            .font(.footnote)
        }
    }
}
