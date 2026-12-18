import SwiftUI
import NativeCore

struct PublishedTripLink: Codable {
    let name: String
    let receipt: ShareReceipt
}

private struct JoinedItinerary: Identifiable {
    let id: UUID
    let itinerary: SharedItinerary
}

struct NativeTripSharingView: View {
    @EnvironmentObject private var account: NativeAccountStore
    @EnvironmentObject private var store: NativeTripStore
    let scope: String
    let tripID: String?
    @AppStorage private var bookmarks: Data
    @State private var showTeam = false
    @State private var input = ""
    @State private var links: [String: PublishedTripLink] = [:]
    @State private var joined: JoinedItinerary?
    @State private var confirmingRevoke: String?
    @State private var working = false
    @State private var message: String?

    init(scope: String, tripID: String? = nil) {
        self.scope = scope
        self.tripID = tripID
        _bookmarks = AppStorage(wrappedValue: Data(), "native.sharedTripBookmarks." + scope)
    }

    private var joinedNames: [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: bookmarks)) ?? [:]
    }

    var body: some View {
        Form {
            if account.userID == scope {
                Section("공동 여행") {
                    Button("공동 여행 열기") { showTeam = true }
                        .accessibilityIdentifier("openTeamTrip")
                    Text("초대 코드로 참여하고, 일정과 공동 경비를 함께 관리하세요. 내 메모와 내 지출은 나만 볼 수 있어요.").font(.footnote)
                }
            }
            if let tripID, let trip = store.trips.first(where: { $0.id == tripID }) {
                Section("일정 공유") {
                    Text(trip.name)
                    if let link = links[tripID] {
                        ownerActions(tripID, link: link)
                    } else {
                        Text("링크를 가진 사람은 현재 여행 날짜와 장소·시간·주소를 볼 수 있어요. 지출, 메모, 예약 파일과 추억은 비공개로 유지돼요.")
                            .font(.footnote)
                        Button("현재 일정 공유 링크 만들기") {
                            publish(trip, collaborative: false)
                        }
                        .disabled(trip.raw["localOnly"] as? Bool == true)
                        Button("기존 방식으로 공동 편집 링크 만들기") { publish(trip, collaborative: true) }
                            .disabled(trip.raw["localOnly"] as? Bool == true)
                        Text("공동 편집 링크를 가진 사람은 공유된 일정의 장소와 시간을 편집할 수 있어요.")
                            .font(.footnote)
                    }
                }
            } else if tripID == nil {
                Section("공유 여행 참여") {
                    TextField("공유 링크 또는 코드", text: $input)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("sharedTripInput")
                    Button("일정 열기") { open(input) }
                        .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("openSharedTrip")
                }
                if !joinedNames.isEmpty {
                    Section("참여한 일정") {
                        ForEach(joinedNames.keys.sorted(), id: \.self) { id in
                            Button(joinedNames[id] ?? id) { open(id) }
                                .swipeActions {
                                    Button("목록에서 제거", role: .destructive) {
                                        var updated = joinedNames
                                        updated[id] = nil
                                        do { bookmarks = try JSONEncoder().encode(updated) }
                                        catch { message = error.localizedDescription }
                                    }
                                }
                        }
                    }
                }
                if !links.isEmpty {
                    Section("내가 만든 공유 링크") {
                        ForEach(links.keys.sorted(), id: \.self) { key in
                            if let link = links[key] {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(link.name).font(.headline)
                                    ownerActions(key, link: link)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            if working { ProgressView("요청 중…") }
            if let message { Text(message).foregroundStyle(.red).accessibilityIdentifier("sharingError") }
        }
        .disabled(working || !account.hasRestoredSession || scope != (account.dataAccountID ?? "guest"))
        .navigationTitle(tripID == nil ? "공유 여행" : "일정 공유")
        .task(id: scope) {
            do { links = try account.publishedShares(scope: scope) }
            catch { message = error.localizedDescription }
        }
        .confirmationDialog("공유 링크를 해제할까요?", isPresented: Binding(
            get: { confirmingRevoke != nil }, set: { if !$0 { confirmingRevoke = nil } }
        ), titleVisibility: .visible, presenting: confirmingRevoke) { key in
            Button("공유 해제", role: .destructive) {
                perform {
                    try await account.revokePublishedShare(tripID: key, scope: scope)
                    links[key] = nil
                }
            }
            Button("취소", role: .cancel) {}
        } message: { _ in Text("서버의 공유 사본이 삭제됩니다. 내 여행은 보관돼요.") }
        .sheet(isPresented: $showTeam) {
            NativeTeamTripView(scope: scope, source: store.trips.first(where: { $0.id == tripID }))
        }
        .sheet(item: $joined) { value in
            SharedScheduleView(initial: value.itinerary, scope: scope)
        }
    }

    @ViewBuilder private func ownerActions(_ key: String, link: PublishedTripLink) -> some View {
        Button("공유 일정 열기") { open(link.receipt.id.uuidString) }
        if let api = try? account.sharingAPI() {
            ShareLink(item: api.publicLink(link.receipt.id)) {
                Label("공유 링크 보내기", systemImage: "square.and.arrow.up")
            }
        }
        Button("공유 해제", role: .destructive) { confirmingRevoke = key }
    }

    private func publish(_ trip: TripDocument, collaborative: Bool) {
        perform {
            links[trip.id] = try await account.publish(trip, scope: scope, collaborative: collaborative)
        }
    }

    private func open(_ input: String) {
        perform {
            let api = try account.sharingAPI()
            let id = try api.code(input)
            let itinerary = try await api.open(id)
            guard scope == (account.dataAccountID ?? "guest") else { return }
            var updated = joinedNames
            updated[id.uuidString] = itinerary.name
            bookmarks = try JSONEncoder().encode(updated)
            joined = JoinedItinerary(id: id, itinerary: itinerary)
        }
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        working = true
        message = nil
        Task { @MainActor in
            defer { working = false }
            do { try await operation() }
            catch { message = error.localizedDescription }
        }
    }
}

private struct SharedPlaceEditing: Identifiable {
    let id = UUID()
    let section: ScheduleSection
    let key: ItemKey?
    let draft: PlaceDraft
}

private struct SharedScheduleView: View {
    @EnvironmentObject private var account: NativeAccountStore
    @Environment(\.dismiss) private var dismiss
    let scope: String
    @State private var trip: SharedItinerary
    @StateObject private var map = MapConfiguration.makeState()
    @State private var editor: SharedPlaceEditing?
    @State private var pendingDelete: SharedPlaceEditing?
    @State private var busy = false
    @State private var error: String?

    init(initial: SharedItinerary, scope: String) {
        self.scope = scope
        _trip = State(initialValue: initial)
    }

    private var sections: [ScheduleSection] { trip.days.indices.map { .day($0 + 1) } + [.reserve] }
    private var validScope: Bool { scope == (account.dataAccountID ?? "guest") }

    var body: some View {
        NavigationStack {
            List {
                Section(trip.canEdit ? "공동 편집 일정" : "읽기 전용 일정") {
                    Text(trip.name).font(.headline)
                    if !trip.country.isEmpty { Text(trip.country) }
                    if !trip.dates.isEmpty { Text(trip.dates) }
                    if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("sharedScheduleError") }
                }
                ForEach(sections, id: \.self) { section in
                    if section != .reserve || !trip.reserve.isEmpty || trip.canEdit {
                        places(in: section)
                    }
                }
            }
            .disabled(busy || !validScope)
            .navigationTitle("공유 일정")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("새로고침", systemImage: "arrow.clockwise") {
                        Task { await reload() }
                    }
                    .disabled(busy || !validScope)
                }
            }
            .refreshable { await reload() }
            .task(id: validScope ? trip.placeReferenceIDs : []) {
                guard validScope else { map.deactivate(); return }
                await map.resolveReferences(trip.placeReferenceIDs, prioritizeItinerary: true)
            }
            .onDisappear { map.deactivate() }
            .sheet(item: $editor) { selection in
                SharedPlaceEditor(selection: selection, sections: sections) { change in
                    try await save(change)
                }
            }
            .confirmationDialog("공유 일정에서 이 장소를 삭제할까요?", isPresented: Binding(
                get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
            ), titleVisibility: .visible, presenting: pendingDelete) { selection in
                if let key = selection.key {
                    Button("장소 삭제", role: .destructive) { run(.remove(section: selection.section, key: key)) }
                }
                Button("취소", role: .cancel) {}
            }
        }
    }

    private func places(in section: ScheduleSection) -> some View {
        let items = section == .reserve ? trip.reserve : trip.days[section.token - 1]
        let keys = trip.itemKeys(in: section)
        let presentations = trip.placePresentations(in: section, resolved: map.resolved)
        return Section(section.title) {
            if items.isEmpty { Text("등록된 장소가 없어요.").foregroundStyle(.secondary) }
            ForEach(items.indices, id: \.self) { index in
                let draft = items[index]
                let presentation = presentations[index]
                if trip.canEdit, let key = keys[index] {
                    let selection = SharedPlaceEditing(section: section, key: key, draft: draft)
                    Button { editor = selection } label: { placeLabel(presentation, time: draft.time) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("장소 편집", systemImage: "pencil") { editor = selection }
                            if index > 0 { Button("위로 이동") { run(.shift(section: section, key: key, offset: -1)) } }
                            if index + 1 < items.count { Button("아래로 이동") { run(.shift(section: section, key: key, offset: 1)) } }
                            Button("장소 삭제", systemImage: "trash", role: .destructive) { pendingDelete = selection }
                        }
                } else {
                    placeLabel(presentation, time: draft.time)
                }
            }
            if trip.canEdit {
                Button("장소 추가", systemImage: "plus.circle") {
                    editor = SharedPlaceEditing(section: section, key: nil, draft: PlaceDraft())
                }
            }
        }
    }

    private func placeLabel(_ presentation: PlacePresentation, time: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text([time, presentation.name].filter { !$0.isEmpty }.joined(separator: " · "))
            if !presentation.address.isEmpty {
                Text(presentation.address).font(.footnote).foregroundStyle(.secondary)
            }
            if let reference = presentation.reference {
                GooglePlacesAttribution()
                ForEach(reference.attribution, id: \.self) { Text($0).font(.caption) }
            }
        }
    }

    private func save(_ change: ScheduleChange) async throws {
        guard !busy, validScope else { throw CancellationError() }
        busy = true
        error = nil
        defer { busy = false }
        let updated = try await account.sharingAPI().apply(change, to: trip)
        guard validScope else { throw CancellationError() }
        trip = updated
    }

    private func run(_ change: ScheduleChange) {
        Task {
            do { try await save(change) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func reload() async {
        guard !busy, validScope else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let latest = try await account.sharingAPI().open(trip.id)
            if validScope {
                let previousIDs = trip.placeReferenceIDs
                trip = latest
                if latest.placeReferenceIDs == previousIDs {
                    await map.resolveReferences(previousIDs, prioritizeItinerary: true)
                }
            }
        } catch { self.error = error.localizedDescription }
    }
}

private struct SharedPlaceEditor: View {
    @Environment(\.dismiss) private var dismiss
    let selection: SharedPlaceEditing
    let sections: [ScheduleSection]
    let onSave: (ScheduleChange) async throws -> Void
    @State private var draft: PlaceDraft
    @State private var section: ScheduleSection
    @State private var saving = false
    @State private var error: String?

    init(selection: SharedPlaceEditing, sections: [ScheduleSection], onSave: @escaping (ScheduleChange) async throws -> Void) {
        self.selection = selection
        self.sections = sections
        self.onSave = onSave
        _draft = State(initialValue: selection.draft)
        _section = State(initialValue: selection.section)
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("일차", selection: $section) {
                    ForEach(sections, id: \.self) { Text($0.title).tag($0) }
                }
                TextField("장소 이름", text: $draft.name)
                TextField("일정 표시 이름", text: $draft.displayName)
                TextField("주소", text: $draft.loc)
                TextField("도착 시간 (HH:mm)", text: $draft.time).keyboardType(.numbersAndPunctuation)
                Text("개인 메모는 내 여행에서 작성할 수 있어요. 공유 일정에는 저장되지 않아요.").font(.footnote).foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .disabled(saving)
            .navigationTitle(selection.key == nil ? "공유 장소 추가" : "공유 장소 편집")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") { Task { await commit() } }
                        .disabled(saving || !draft.hasValidName(whenEditing: selection.draft))
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private func commit() async {
        guard !saving else { return }
        saving = true
        error = nil
        defer { saving = false }
        let change: ScheduleChange
        if let key = selection.key {
            change = .edit(section: selection.section, key: key, draft: draft, destination: section)
        } else {
            change = .add(section: section, id: selection.id.uuidString, draft: draft)
        }
        do { try await onSave(change); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}
