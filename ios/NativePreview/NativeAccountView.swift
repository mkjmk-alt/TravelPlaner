import SwiftUI

struct NativeAccountView: View {
    @EnvironmentObject private var store: NativeTripStore
    @EnvironmentObject private var account: NativeAccountStore
    @State private var requestedMode: FormMode = .login
    @State private var email = ""
    @State private var password = ""
    @State private var passwordConfirmation = ""
    @State private var isPasswordVisible = false
    @State private var isSigningOut = false
    @State private var deletionUserID: String?
    @State private var roadAllowance: RoadRouteAllowance?
    @State private var isUpdatingTestPlan = false
    @State private var testPlanError: String?
    @State private var reviewedConflict: NativeSyncConflict?
    private let accent = TripPlotTheme.purpleTab

    private enum FormMode {
        case login, signup, reset, newPassword
    }

    private var mode: FormMode { account.recoveryPending ? .newPassword : requestedMode }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let email = account.email, !account.recoveryPending {
                    signedInContent(email: email)
                } else {
                    loginContent
                }
            }
            .frame(maxWidth: 520)
            .padding(TripPlotTheme.pageInset)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(TripPlotTheme.softSurface)
        .tint(accent)
        .navigationTitle("계정 및 동기화")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: account.userID) {
            roadAllowance = nil
            testPlanError = nil
            guard account.userID != nil else { return }
            let value = try? await GoogleRoutesClient.shared.allowance(account: account)
            if !Task.isCancelled { roadAllowance = value }
        }
        .onChange(of: account.userID) { _ in
            deletionUserID = nil
            resetPasswordFields()
        }
        .onChange(of: account.recoveryPending) { _ in resetPasswordFields() }
        .confirmationDialog(
            "어떤 내용을 사용할까요?",
            isPresented: Binding(get: { reviewedConflict != nil }, set: { if !$0 { reviewedConflict = nil } }),
            titleVisibility: .visible,
            presenting: reviewedConflict
        ) { entry in
            Button(entry.localDeleted ? "iPhone의 삭제 반영" : "iPhone 내용 사용") {
                Task { await account.resolveSyncConflict(entry, useDevice: true, store: store) }
            }
            Button(entry.cloudDeleted ? "계정의 삭제 반영" : "계정 내용 사용") {
                Task { await account.resolveSyncConflict(entry, useDevice: false, store: store) }
            }
            Button("취소", role: .cancel) {}
        } message: { entry in
            Text("\(entry.title) · 두 내용을 iPhone에 백업한 뒤 선택한 내용을 동기화해요.")
        }
    }

    @ViewBuilder
    private var loginContent: some View {
        if !account.hasRestoredSession {
            TripPlotCard { ProgressView("로그인 정보를 확인하고 있어요.") }
        } else {
            if mode == .login {
                TripPlotCard(accent: accent) {
                    VStack(alignment: .leading, spacing: 12) {
                        accountHeading("계정 연결", icon: "person.crop.circle")
                        Text("같은 계정으로 로그인한 웹과 여행 데이터를 동기화해요.")
                            .font(.subheadline).foregroundStyle(TripPlotTheme.secondaryText)
                        Button {
                            Task { await account.signInWithGoogle() }
                        } label: {
                            Label("Google로 계속하기", systemImage: "g.circle.fill")
                        }
                        .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
                        .disabled(account.isWorking)
                        .opacity(account.isWorking ? 0.55 : 1)
                    }
                }
            }

            TripPlotCard {
                VStack(alignment: .leading, spacing: 12) {
                    accountHeading(modeTitle, icon: mode == .login ? "envelope" : "person.badge.key")
                    if mode != .newPassword {
                        field("이메일") {
                            TextField("이메일 주소", text: $email)
                                .textContentType(.emailAddress)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("nativeAccountEmail")
                        }
                    }

                    if mode != .reset {
                        field(passwordTitle, trailingInset: mode == .newPassword ? 12 : 0) {
                            HStack(spacing: 4) {
                                Group {
                                    if isPasswordVisible {
                                        TextField(passwordTitle, text: $password)
                                    } else {
                                        SecureField(passwordTitle, text: $password)
                                    }
                                }
                                .textContentType(mode == .login ? .password : .newPassword)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("nativeAccountPassword")
                                if mode != .newPassword {
                                    Button { isPasswordVisible.toggle() } label: {
                                        Image(systemName: isPasswordVisible ? "eye.slash" : "eye")
                                            .foregroundStyle(TripPlotTheme.secondaryText)
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(isPasswordVisible ? "비밀번호 가리기" : "비밀번호 표시")
                                }
                            }
                        }
                    }
                    if mode == .signup || mode == .newPassword {
                        field("비밀번호 확인") {
                            SecureField("비밀번호 다시 입력", text: $passwordConfirmation)
                                .textContentType(.newPassword)
                        }
                    }

                    if let error = account.errorMessage {
                        accountNotice("확인해주세요", message: error, symbol: "exclamationmark.circle.fill", color: TripPlotTheme.danger)
                            .accessibilityIdentifier("nativeAccountError")
                    } else if let message = account.statusMessage {
                        accountNotice(nil, message: message, symbol: "info.circle.fill", color: accent)
                            .accessibilityIdentifier("nativeAccountStatus")
                    }

                    Button(action: submit) {
                        if account.isWorking { ProgressView().tint(.white).accessibilityLabel("처리 중") }
                        else { Text(primaryActionTitle) }
                    }
                    .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
                    .disabled(account.isWorking)
                    .accessibilityIdentifier("nativeAccountSubmit")

                    if mode == .login {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 12) {
                                signUpLink.fixedSize()
                                Spacer(minLength: 0)
                                resetLink.fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 2) { signUpLink; resetLink }
                        }
                    } else if mode != .newPassword {
                        Button("로그인으로 돌아가기") { switchMode(to: .login) }
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                }
            }
        }
    }

    private var signUpLink: some View {
        Button("계정 만들기") { switchMode(to: .signup) }
            .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
    }

    private var resetLink: some View {
        Button("비밀번호를 잊으셨나요?") { switchMode(to: .reset) }
            .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
    }

    private func testPlanButton(_ title: String, plan: String, current: String) -> some View {
        Button(title) {
            Task {
                let userID = account.userID
                isUpdatingTestPlan = true
                testPlanError = nil
                defer { isUpdatingTestPlan = false }
                do {
                    let usage = try await GoogleRoutesClient.shared.setTestPlan(plan, account: account)
                    if account.userID == userID { roadAllowance = usage }
                } catch {
                    if account.userID == userID { testPlanError = "테스트 상태를 바꾸지 못했어요. 다시 시도해주세요." }
                }
            }
        }
        .buttonStyle(.bordered)
        .disabled(isUpdatingTestPlan || plan == current)
        .accessibilityAddTraits(plan == current ? [.isSelected] : [])
    }

    @ViewBuilder
    private func signedInContent(email: String) -> some View {
        TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.title2)
                        .foregroundStyle(accent)
                        .frame(width: 48, height: 48)
                        .background(TripPlotRootTab.trips.selectedSurface, in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("로그인 계정").font(.subheadline.weight(.semibold)).foregroundStyle(TripPlotTheme.secondaryText)
                        Text(email.isEmpty ? "TripPlot 계정" : email)
                            .font(.headline)
                            .foregroundStyle(TripPlotTheme.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                Text("같은 계정으로 로그인한 웹과 여행 데이터를 동기화해요.")
                    .font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                if !account.isSyncing, let message = account.statusMessage, message != account.lastSync?.summary.message {
                    accountNotice(nil, message: message, symbol: "info.circle.fill", color: accent)
                        .accessibilityIdentifier("nativeAccountStatus")
                }
            }
        }

        if let usage = roadAllowance {
            TripPlotCard {
                VStack(alignment: .leading, spacing: 12) {
                    accountHeading(usage.canTest ? "이용권 테스트" : "도로 경로 사용량", icon: "point.topleft.down.to.point.bottomright.curvepath")
                    Text("남은 도로 경로 \(usage.remaining)/\(usage.limit)구간 · \(usage.resetsOn) 갱신")
                        .font(.subheadline)
                    if usage.canTest {
                        Text("실제 결제 없이 이용권 상태를 바꿔볼 수 있어요.")
                            .font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                        HStack {
                            testPlanButton("구매 전", plan: "free", current: usage.plan)
                            testPlanButton("구매 후 · Pro", plan: "pro", current: usage.plan)
                        }
                        if let testPlanError {
                            Text(testPlanError).font(.footnote).foregroundStyle(TripPlotTheme.danger)
                        }
                    }
                }
            }
        }

        TripPlotCard {
            VStack(alignment: .leading, spacing: 12) {
                accountHeading("동기화", icon: "arrow.triangle.2.circlepath")
                syncStatus
                ForEach(account.lastSync?.summary.review ?? []) { entry in
                    Button {
                        reviewedConflict = entry
                    } label: {
                        HStack {
                            Label(entry.title, systemImage: entry.type == .trip ? "airplane" : "heart")
                            Spacer(minLength: 8)
                            Text("내용 선택")
                                .font(.caption.weight(.semibold))
                                .fixedSize()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                        }
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    .disabled(account.isSyncing || isSigningOut)
                }
                if let lastSync = account.lastSync {
                    let date = lastSync.completedAt.formatted(
                        .dateTime.year().month(.defaultDigits).day().hour().minute().locale(Locale(identifier: "ko_KR"))
                    )
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            Text("마지막 동기화").fixedSize()
                            Spacer(minLength: 0)
                            Text(date).fontWeight(.semibold).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("마지막 동기화")
                            Text(date).fontWeight(.semibold)
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(TripPlotTheme.secondaryText)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("nativeSyncLastDate")
                }

                Button {
                    Task { await account.syncNow(store: store) }
                } label: {
                    if account.isSyncing {
                        HStack(spacing: 8) {
                            ProgressView().tint(.white).accessibilityHidden(true)
                            Text("동기화 중…")
                        }
                    } else {
                        Label("지금 동기화", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
                .disabled(account.isSyncing || isSigningOut)
                .accessibilityIdentifier("nativeSyncNow")
            }
        }

        TripPlotCard {
            VStack(alignment: .leading, spacing: 4) {
                Button(role: .destructive) {
                    isSigningOut = true
                    Task {
                        await account.signOut()
                        requestedMode = .login
                        isSigningOut = false
                    }
                } label: {
                    HStack {
                        Label(isSigningOut ? "로그아웃 중…" : "로그아웃", systemImage: "rectangle.portrait.and.arrow.right")
                        Spacer()
                        if isSigningOut { ProgressView().accessibilityHidden(true) }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TripPlotTheme.danger)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isSigningOut || account.isSyncing)
                .accessibilityIdentifier("nativeAccountSignOut")
                Text("로그아웃 후에도 기기에 저장된 여행 데이터는 보관돼요.")
                    .font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                Divider()
                Button("계정 삭제", role: .destructive) { deletionUserID = account.userID }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("nativeAccountDelete")
                    .alert("이 계정을 영구 삭제할까요?", isPresented: Binding(
                        get: { deletionUserID != nil }, set: { if !$0 { deletionUserID = nil } }
                    ), presenting: deletionUserID) { id in
                        Button("영구 삭제", role: .destructive) {
                            Task { await account.deleteAccount(confirmedUserID: id) }
                        }
                        Button("취소", role: .cancel) {}
                    } message: { _ in
                        Text("\(email) 계정과 서버의 여행 데이터, 이 계정으로 만든 공유 링크가 삭제됩니다. 삭제 후에는 계정 여행을 다시 열 수 없어요. 보관할 여행은 먼저 백업해주세요.")
                    }
            }
        }
        .disabled(account.isWorking || account.isSyncing || isSigningOut)
    }

    @ViewBuilder
    private var syncStatus: some View {
        if account.isSyncing {
            accountNotice("동기화 중", message: "여행과 저장 장소를 확인하고 있어요.", symbol: "arrow.triangle.2.circlepath", color: accent)
        } else if let error = account.errorMessage {
            accountNotice("동기화 확인 필요", message: error, symbol: "exclamationmark.circle.fill", color: TripPlotTheme.danger)
                .accessibilityIdentifier("nativeAccountError")
        } else if let result = account.lastSync?.summary {
            if result.conflicts > 0 {
                let changes = result.changes.joined(separator: " · ")
                let message = result.review.isEmpty
                    ? "일부 항목은 저장 형식을 확인해야 해요."
                    : "다른 내용이 있는 항목을 눌러 동기화할 내용을 선택하세요."
                accountNotice("충돌 \(result.conflicts)개 보존", message: changes.isEmpty ? message : "\(message)\n\(changes)",
                              symbol: "exclamationmark.triangle.fill", color: Color(tripPlotHex: 0x92400E))
                    .accessibilityIdentifier("nativeSyncConflict")
            } else {
                accountNotice("동기화 완료", message: result.changes.isEmpty ? "최신 상태" : result.changes.joined(separator: " · "),
                              symbol: "checkmark.circle.fill", color: TripPlotTheme.teal)
                    .accessibilityIdentifier("nativeAccountStatus")
            }
        } else {
            accountNotice("첫 동기화 대기", message: nil, symbol: "clock", color: TripPlotTheme.slate)
        }
    }

    private func accountHeading(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.headline)
            .foregroundStyle(TripPlotTheme.primaryText)
            .accessibilityAddTraits(.isHeader)
    }

    private func field<Content: View>(_ title: String, trailingInset: CGFloat = 12, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(TripPlotTheme.slate)
            content()
                .foregroundStyle(TripPlotTheme.primaryText)
                .padding(.leading, 12)
                .padding(.trailing, trailingInset)
                .frame(minHeight: 48)
                .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(TripPlotTheme.border).allowsHitTesting(false))
        }
    }

    private func accountNotice(_ title: String?, message: String?, symbol: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                if let title { Text(title).font(.subheadline.weight(.bold)).foregroundStyle(color) }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(TripPlotTheme.slate)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private var modeTitle: String {
        switch mode {
        case .login: return "이메일 로그인"
        case .signup: return "계정 만들기"
        case .reset: return "비밀번호 재설정"
        case .newPassword: return "새 비밀번호 설정"
        }
    }

    private var passwordTitle: String { mode == .newPassword ? "새 비밀번호" : "비밀번호" }

    private var primaryActionTitle: String {
        switch mode {
        case .login: return "로그인"
        case .signup: return "가입하고 로그인"
        case .reset: return "재설정 메일 보내기"
        case .newPassword: return "비밀번호 저장"
        }
    }

    private func submit() {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let looksLikeEmail = cleanEmail.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
        switch mode {
        case .login:
            guard looksLikeEmail, !password.isEmpty else {
                account.errorMessage = "이메일 주소와 비밀번호를 입력해주세요."
                return
            }
            Task { await account.signIn(email: cleanEmail, password: password) }
        case .signup:
            guard looksLikeEmail else { account.errorMessage = "올바른 이메일 주소를 입력해주세요."; return }
            guard password.count >= 6 else { account.errorMessage = "비밀번호는 6자 이상 입력해주세요."; return }
            guard password == passwordConfirmation else { account.errorMessage = "비밀번호가 서로 일치하지 않습니다."; return }
            Task { await account.signUp(email: cleanEmail, password: password) }
        case .reset:
            guard looksLikeEmail else { account.errorMessage = "올바른 이메일 주소를 입력해주세요."; return }
            Task { await account.sendPasswordReset(email: cleanEmail) }
        case .newPassword:
            guard password.count >= 6 else { account.errorMessage = "비밀번호는 6자 이상 입력해주세요."; return }
            guard password == passwordConfirmation else { account.errorMessage = "비밀번호가 서로 일치하지 않습니다."; return }
            Task { await account.updateRecoveredPassword(password) }
        }
    }

    private func switchMode(to next: FormMode) {
        requestedMode = next
        resetPasswordFields()
        account.errorMessage = nil
        account.statusMessage = nil
    }

    private func resetPasswordFields() {
        password = ""
        passwordConfirmation = ""
        isPasswordVisible = false
    }
}
