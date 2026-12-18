import NativeCore
import SwiftUI

private let teamRoles = ["owner": "소유자", "editor": "편집자", "viewer": "열람자"]
private let teamTypes = ["place": "일정", "expense": "공동 경비", "check": "체크리스트", "note": "내 메모", "personal": "내 지출"]

private func parameters<T: Encodable>(_ value: T) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any] ?? [:]
}

extension NativeAccountStore {
    fileprivate func team(_ scope: String, _ action: String, _ input: [String: Any] = [:]) async throws
        -> TeamResponse
    {
        guard let session, session.userID == scope else { throw NativeAccountError.reauthenticationRequired }
        let valid = try await sessionForRequest(session)
        guard valid.userID == scope, userID == scope else { throw NativeAccountError.reauthenticationRequired }
        var payload = input
        payload["actor"] = scope
        let data = try await client.dataRequest(
            path: "rest/v1/rpc/tripplot_team", query: [], method: "POST",
            body: ["p_action": action, "p_input": payload], accessToken: valid.accessToken)
        guard userID == scope else { throw NativeAccountError.reauthenticationRequired }
        return try JSONDecoder().decode(TeamResponse.self, from: data)
    }
}

struct NativeTeamTripView: View {
    @EnvironmentObject private var account: NativeAccountStore
    @Environment(\.dismiss) private var dismiss
    let scope: String
    let source: TripDocument?
    @State private var trips: [TeamSummary] = []
    @State private var selected: String?
    @State private var listVersion = 0
    @State private var teamNotReady = false
    @State private var name = ""
    @State private var code = ""
    @State private var nickname = ""
    @State private var busy = false
    @State private var message: String?
    @State private var createID = UUID().uuidString.lowercased()
    private var listKey: String { "tripplot.team.list." + scope }

    var body: some View {
        NavigationStack {
            Group {
                if let selected {
                    TeamRoom(scope: scope, id: selected, leave: { self.selected = nil }) { snapshot in
                        guard self.selected == selected else { return }
                        if let snapshot {
                            saveList(snapshot.updatingList(trips))
                        } else {
                            saveList(trips.filter { $0.id != selected })
                        }
                    }.id(selected)
                } else {
                    Form {
                        if let message { Text(message).foregroundStyle(.red) }
                        if !trips.isEmpty {
                            Section("참여 중인 여행") {
                                ForEach(trips) { trip in
                                    Button {
                                        listVersion += 1
                                        selected = trip.id
                                    } label: {
                                        HStack {
                                            Text(trip.name ?? "여행")
                                            Spacer()
                                            Text(teamRoles[trip.role] ?? "").foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                        if teamNotReady {
                            Button("기존 공유 링크로 돌아가기") { dismiss() }
                        } else {
                            Section(source == nil ? "새 공동 여행" : "내 일정으로 공동 여행 시작") {
                                TextField("여행 이름", text: $name)
                                if source != nil {
                                    Text("날짜별 장소, 시간, 주소만 가져옵니다. 이후 개인 여행과 공동 여행은 따로 저장됩니다.").font(.footnote)
                                }
                                Button("공동 여행 만들기") { enter(join: false) }
                                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                            Section("초대받은 여행") {
                                TextField("일회용 초대 코드", text: $code).textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                TextField("소유자에게 보일 이름", text: $nickname)
                                Button("코드로 참여") { enter(join: true) }.disabled(code.isEmpty)
                            }
                        }
                    }
                    .disabled(busy)
                    .task {
                        if let data = UserDefaults.standard.data(forKey: listKey),
                            let local = try? JSONDecoder().decode([TeamSummary].self, from: data)
                        {
                            trips = local
                        }
                        while !Task.isCancelled && selected == nil {
                            if await reloadList() { break }
                            do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { break }
                        }
                    }
                    .refreshable {
                        _ = await reloadList()
                    }
                }
            }
            .disabled(account.userID != scope)
            .navigationTitle("공동 여행")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
            .onAppear { if name.isEmpty { name = source?.name ?? "" } }
            .onChange(of: account.userID) { if $0 != scope { dismiss() } }
        }
    }

    private func saveList(_ next: [TeamSummary]) {
        guard account.userID == scope else { return }
        listVersion += 1
        trips = next
        do { UserDefaults.standard.set(try JSONEncoder().encode(next), forKey: listKey) }
        catch { message = error.localizedDescription }
    }

    @MainActor private func reloadList() async -> Bool {
        let version = listVersion
        do {
            let result = try await account.team(scope, "list")
            guard !Task.isCancelled, version == listVersion, selected == nil else { return true }
            guard result.status == "ok", let list = result.trips else { throw NativeAccountError.invalidResponse }
            teamNotReady = false
            message = nil
            saveList(list)
            return true
        } catch NativeAccountError.teamNotReady {
            guard !Task.isCancelled, version == listVersion, selected == nil else { return true }
            teamNotReady = true
            message = NativeAccountError.teamNotReady.localizedDescription
            return true
        } catch {
            guard !Task.isCancelled, version == listVersion, selected == nil else { return true }
            message = "목록을 불러오지 못했습니다. 연결되면 다시 확인합니다."
            return false
        }
    }

    private func enter(join: Bool) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let result: TeamResponse
                if join {
                    result = try await account.team(
                        scope, "join",
                        ["code": code.trimmingCharacters(in: .whitespacesAndNewlines), "name": nickname])
                } else {
                    let items = try source.map { try TeamItem.seed($0) } ?? []
                    result = try await account.team(
                        scope, "create",
                        ["id": createID, "name": name, "items": try items.map { try parameters($0) }])
                }
                guard let id = result.id, result.status == "ok" else {
                    throw NativeAccountError.unavailable(join ? "초대 코드가 만료됐거나 올바르지 않습니다." : "이름과 일정을 확인해 주세요.")
                }
                saveList(result.updatingList(trips, createdName: join ? nil : name))
                selected = id
                code = ""
                createID = UUID().uuidString.lowercased()
            } catch { message = error.localizedDescription }
        }
    }
}

private struct TeamRoom: View {
    @EnvironmentObject private var account: NativeAccountStore
    @Environment(\.scenePhase) private var phase
    let scope: String
    let id: String
    let leave: () -> Void
    let updateList: (TeamResponse?) -> Void
    @State private var room: TeamResponse?
    @State private var busy = false
    @State private var kind = "place"
    @State private var draft: TeamItem?
    @State private var queue: [TeamWrite] = []
    @State private var message: String?
    @State private var invite: String?
    @State private var inviteExpiresAt: Int64?
    @State private var undoTarget: TeamUndo?
    @State private var deleting = false
    @State private var memberToRemove: TeamSummary?
    private var key: String { "tripplot.team." + scope + "." + id }
    private var own: Bool { room?.role == "owner" }
    private var editable: Bool { room?.role != "viewer" || kind == "note" || kind == "personal" }

    var body: some View {
        List {
            HStack {
                Button("목록") { leave() }.accessibilityIdentifier("teamTripList")
                Spacer()
                Button("새로고침") { run() }.disabled(busy)
            }.buttonStyle(.borderless)
            if let message { Text(message).foregroundStyle(.orange) }
            if let room {
                Section {
                    Text(room.name ?? "공동 여행").font(.headline)
                    Text((teamRoles[room.role ?? ""] ?? "") + " · 5초마다 변경 사항 확인").font(.caption)
                }
                pending
                if let undo = room.undo, queue.isEmpty {
                    Button("내 마지막 변경 되돌리기 · " + undo.name) { undoTarget = undo }.disabled(busy)
                }
                if own { members }
                Section {
                    Picker("항목", selection: $kind) {
                        ForEach(["place", "expense", "check", "note", "personal"], id: \.self) { key in
                            Text(teamTypes[key] ?? key).tag(key)
                        }
                    }
                    Text(kind == "note" || kind == "personal" ? "나만 볼 수 있어요" : "모든 참여자가 볼 수 있어요").font(.caption)
                    if editable {
                        Button((teamTypes[kind] ?? "") + " 추가") {
                            var fields = TeamFields(name: "")
                            if kind == "place" { fields.day = 1 }
                            if ["expense", "personal"].contains(kind) { fields.currency = "KRW" }
                            draft = TeamItem(kind: kind, data: fields)
                        }
                    }
                    ForEach((room.items ?? []).filter { $0.kind == kind }) { entry in
                        Button(entry.data.summary) { draft = entry }
                            .disabled(!editable || queue.contains(where: { $0.item.id == entry.id }))
                            .foregroundStyle(.primary)
                    }
                }
                if own { Button("공동 여행 삭제", role: .destructive) { deleting = true }.disabled(busy) }
            }
        }
        .task {
            let defaults = UserDefaults.standard
            if let data = defaults.data(forKey: key + ".cache") {
                room = try? JSONDecoder().decode(TeamResponse.self, from: data)
            }
            if let data = defaults.data(forKey: key + ".outbox") {
                do { queue = try JSONDecoder().decode([TeamWrite].self, from: data) } catch {
                    message = "보관된 변경을 읽지 못했어요."
                    room = nil
                    return
                }
            }
            while !Task.isCancelled {
                if phase == .active { await refresh() }
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            }
        }
        .sheet(item: $draft) { entry in
            TeamEditor(item: entry) { change in
                guard account.userID == scope, !queue.contains(where: { $0.item.id == change.item.id }) else {
                    return
                }
                if persist(queue + [change]) {
                    draft = nil
                    run()
                }
            }
        }
        .confirmationDialog(
            "마지막 변경을 되돌릴까요?",
            isPresented: Binding(
                get: { undoTarget != nil },
                set: { if !$0 { undoTarget = nil } }), titleVisibility: .visible, presenting: undoTarget
        ) { undo in
            Button("되돌리기") { run("undo", ["operation": undo.operation]) }
        }
        .confirmationDialog("모든 참여자의 공동 여행과 개인 기록을 삭제할까요?", isPresented: $deleting, titleVisibility: .visible) {
            Button("공동 여행 삭제", role: .destructive) { run("delete") }
        }
        .confirmationDialog(
            "이 참여자의 접근을 해제할까요?",
            isPresented: Binding(
                get: { memberToRemove != nil },
                set: { if !$0 { memberToRemove = nil } }), titleVisibility: .visible, presenting: memberToRemove
        ) { member in
            Button("참여 해제", role: .destructive) { run("role", ["member": member.id, "role": "remove"]) }
        }
    }

    private var members: some View {
        DisclosureGroup("참여자 관리 · \(room?.members?.count ?? 1)명") {
            Text("한 번만 사용할 수 있는 24시간 초대 코드입니다. 같은 권한의 이전 코드는 만료됩니다.").font(.caption)
            Button("편집자 초대") { run("invite", ["role": "editor"]) }
            Button("열람자 초대") { run("invite", ["role": "viewer"]) }
            if let invite {
                Text(invite)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("teamInviteCode")
                ShareLink(item: invite) { Text("초대 코드 보내기") }
                    .accessibilityIdentifier("sendTeamInvite")
            }
            Button("미사용 코드 취소") { run("cancel") }
            ForEach((room?.members ?? []).filter { $0.role != "owner" }) { member in
                Menu((member.name ?? String(member.id.prefix(8))) + " · " + (teamRoles[member.role] ?? "")) {
                    Button("편집자") { run("role", ["member": member.id, "role": "editor"]) }
                    Button("열람자") { run("role", ["member": member.id, "role": "viewer"]) }
                    Button("참여 해제", role: .destructive) { memberToRemove = member }
                }
            }
        }.buttonStyle(.borderless).disabled(busy)
    }

    private var pending: some View {
        ForEach(queue) { change in
            Section("기기 보관 중") {
                Text("내 변경 · " + (change.remove ? "삭제" : change.item.data.summary))
                if let result = change.rejection {
                    if result.status == "conflict" {
                        Text("현재 내용 · " + (result.current?.data.summary ?? "삭제됨"))
                        if result.current != nil || !change.remove {
                            Button(result.current == nil ? "새 항목으로 복구" : "내 변경 적용") {
                                replace(change, with: change.rebased(on: result.current))
                            }
                        }
                    } else {
                        Text("입력 내용을 확인하세요.")
                    }
                    Button("내 변경 취소", role: .destructive) { replace(change, with: nil) }
                } else if !change.canAutoSend {
                    if room?.role == "editor" || own || change.item.personal {
                        Text("권한이 없어 저장하지 못한 변경입니다. 직접 보내기 전까지 기기에만 보관합니다.")
                        if change.revision > 0 {
                            let latest = room?.items?.first(where: { $0.id == change.item.id })
                            Text("현재 일정 · " + (latest?.data.summary ?? "삭제됨"))
                        }
                        Button("다시 보내기") { replace(change, with: change.approved()) }
                            .accessibilityIdentifier("resendTeamChange")
                    } else {
                        Text("편집 권한이 없습니다. 변경 내용은 기기에 보관합니다.")
                    }
                    Button("내 변경 취소", role: .destructive) { replace(change, with: nil) }
                }
            }.disabled(busy)
        }
    }

    @discardableResult private func persist(_ items: [TeamWrite]) -> Bool {
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(items), forKey: key + ".outbox")
            queue = items
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    private func replace(_ change: TeamWrite, with replacement: TeamWrite?) {
        var next = queue.filter { $0.id != change.id }
        if let replacement { next.append(replacement) }
        if persist(next) {
            run()
        }
    }

    private func run(_ action: String? = nil, _ payload: [String: Any] = [:]) {
        Task { @MainActor in await refresh(action, payload) }
    }

    @MainActor private func refresh(_ action: String? = nil, _ payload: [String: Any] = [:]) async {
        guard !busy, account.userID == scope else { return }
        busy = true
        defer { busy = false }
        if let inviteExpiresAt, Double(inviteExpiresAt) <= Date().timeIntervalSince1970 * 1000 {
            invite = nil
        }
        do {
            if let action {
                let result = try await account.team(scope, action, payload.merging(["id": id]) { _, new in new })
                guard result.status == "ok" else { throw NativeAccountError.unavailable("권한과 입력 내용을 확인해 주세요.") }
                if action == "invite" {
                    invite = result.code
                    inviteExpiresAt = result.expiresAt
                } else if action == "role" || action == "cancel" {
                    invite = nil
                }
                if action == "delete" {
                    UserDefaults.standard.removeObject(forKey: key + ".cache")
                    persist([])
                    updateList(nil)
                    leave()
                    return
                }
            }
            for change in queue where change.canAutoSend {
                var values = try parameters(change)
                values["id"] = id
                let result = try await account.team(scope, "write", values)
                if result.status == "ok" {
                    persist(queue.filter { $0.id != change.id })
                } else if result.status == "forbidden" {
                    // Preserve the operation and revision, including across restarts.
                    persist(queue.map { $0.id == change.id ? change.awaitingApproval() : $0 })
                } else {
                    persist(queue.map { $0.id == change.id ? change.holding(result) : $0 })
                }
            }
            var input: [String: Any] = ["id": id]
            if let cursor = room?.cursor { input["since"] = cursor }
            if let invite { input["inviteCode"] = invite }
            let result = try await account.team(scope, "open", input)
            if result.inviteActive == false { invite = nil }
            switch result.status {
            case "ok":
                room = result
                updateList(result)
                UserDefaults.standard.set(try JSONEncoder().encode(result), forKey: key + ".cache")
            case "unchanged": break
            default:
                room = nil
                updateList(nil)
                draft = nil
                UserDefaults.standard.removeObject(forKey: key + ".cache")
                throw NativeAccountError.unavailable("접근 권한이 없거나 삭제된 여행입니다.")
            }
            message = nil
        } catch { if !Task.isCancelled { message = error.localizedDescription } }
    }
}

private struct TeamEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var item: TeamItem
    let save: (TeamWrite) -> Void
    @State private var deleting = false

    private func text(_ key: WritableKeyPath<TeamFields, String?>) -> Binding<String> {
        Binding(get: { item.data[keyPath: key] ?? "" }, set: { item.data[keyPath: key] = $0 })
    }
    private var valid: Bool {
        let data = item.data
        guard !data.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, data.name.count <= 1000 else {
            return false
        }
        if item.kind == "place", let time = data.time, !time.isEmpty {
            return time.range(of: "^([01][0-9]|2[0-3]):[0-5][0-9]$", options: .regularExpression) != nil
        }
        if ["expense", "personal"].contains(item.kind) {
            return data.amount?.range(of: "^[0-9]{1,12}([.][0-9]{1,2})?$", options: .regularExpression) != nil
                && data.currency?.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil
        }
        return true
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(item.kind == "place" ? "장소 이름" : "내용", text: $item.data.name, axis: .vertical)
                if item.kind == "place" {
                    Stepper(
                        "\(item.data.day ?? 1)일차",
                        value: Binding(get: { item.data.day ?? 1 }, set: { item.data.day = $0 }), in: 1...100)
                    TextField("방문 시간 (HH:mm)", text: text(\.time)).keyboardType(.numbersAndPunctuation)
                    TextField("주소", text: text(\.loc))
                }
                if item.kind == "check" {
                    Toggle(
                        "완료", isOn: Binding(get: { item.data.checked ?? false }, set: { item.data.checked = $0 }))
                }
                if ["expense", "personal"].contains(item.kind) {
                    TextField("금액", text: text(\.amount)).keyboardType(.decimalPad)
                    TextField("통화 (KRW, JPY 등)", text: text(\.currency)).textInputAutocapitalization(.characters)
                }
                if item.revision > 0 { Button("항목 삭제", role: .destructive) { deleting = true } }
            }
            .navigationTitle(teamTypes[item.kind] ?? "항목")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") { save(TeamWrite(item: item)) }.accessibilityIdentifier("saveTeamEntry").disabled(
                        !valid)
                }
            }
            .confirmationDialog("이 항목을 삭제할까요?", isPresented: $deleting, titleVisibility: .visible) {
                Button("항목 삭제", role: .destructive) { save(TeamWrite(item: item, remove: true)) }
            }
        }.interactiveDismissDisabled()
    }
}
