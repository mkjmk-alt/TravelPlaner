import AuthenticationServices
import CryptoKit
import Foundation
import NativeCore
import Security
import UIKit

struct NativeAuthSession: Codable, Equatable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: TimeInterval
    let userID: String
    let email: String
}

struct NativeSupabaseConfiguration {
    let baseURL: URL
    let anonKey: String
}

enum NativeAccountError: LocalizedError {
    case configurationMissing
    case teamNotReady
    case invalidResponse
    case signInFailed(String)
    case callbackMissingCode
    case callbackVerifierMissing
    case unavailable(String)
    case reauthenticationRequired

    var errorDescription: String? {
        switch self {
        case .teamNotReady: return "공동 여행을 준비 중입니다. 기존 공유 링크는 계속 사용할 수 있습니다."
        case .configurationMissing: return "서버 연결 설정을 불러오지 못했습니다. 네트워크 연결을 확인해주세요."
        case .invalidResponse: return "서버 응답을 확인하지 못했습니다. 잠시 후 다시 시도해주세요."
        case .signInFailed(let message): return message
        case .callbackMissingCode: return "로그인 응답에 인증 코드가 없습니다. 다시 로그인해주세요."
        case .callbackVerifierMissing: return "인증을 이어갈 정보가 만료되었습니다. 다시 로그인해주세요."
        case .unavailable(let message): return message
        case .reauthenticationRequired: return "로그인 연결이 만료됐어요. 같은 계정으로 다시 로그인하면 동기화가 이어집니다."
        }
    }
}

final class NativeSupabaseClient {
    private var cachedConfiguration: NativeSupabaseConfiguration?
    private let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    func configuration() async throws -> NativeSupabaseConfiguration {
        if let cachedConfiguration { return cachedConfiguration }
        guard let webURLString = Bundle.main.object(forInfoDictionaryKey: "TripPlotWebURL") as? String,
              let webURL = URL(string: webURLString),
              var components = URLComponents(url: webURL, resolvingAgainstBaseURL: false) else {
            throw NativeAccountError.configurationMissing
        }
        components.path = "/api/config"
        guard let url = components.url else { throw NativeAccountError.configurationMissing }
        let data = try await send(URLRequest(url: url))
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let supabaseURL = json["supabaseUrl"] as? String,
              let baseURL = URL(string: supabaseURL),
              let anonKey = json["supabaseAnonKey"] as? String,
              !anonKey.isEmpty else { throw NativeAccountError.configurationMissing }
        let configuration = NativeSupabaseConfiguration(baseURL: baseURL, anonKey: anonKey)
        cachedConfiguration = configuration
        return configuration
    }

    func authRequest(path: String, query: [URLQueryItem] = [], body: [String: Any], accessToken: String? = nil) async throws -> Data {
        let config = try await configuration()
        let url = try makeURL(base: config.baseURL, path: path, query: query)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken ?? config.anonKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return try await send(request)
    }

    func dataRequest(path: String, query: [URLQueryItem], method: String = "GET", body: [String: Any]? = nil, accessToken: String) async throws -> Data {
        let config = try await configuration()
        let url = try makeURL(base: config.baseURL, path: path, query: query)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) }
        return try await send(request)
    }

    private func makeURL(base: URL, path: String, query: [URLQueryItem]) throws -> URL {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw NativeAccountError.configurationMissing
        }
        let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let requestPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.path = "/" + [basePath, requestPath].filter { !$0.isEmpty }.joined(separator: "/")
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { throw NativeAccountError.configurationMissing }
        return url
    }

    private func send(_ request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw NativeAccountError.invalidResponse }
            guard (200..<300).contains(response.statusCode) else {
                if let url = request.url, url.path.hasSuffix("/auth/v1/token"),
                   URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(
                       URLQueryItem(name: "grant_type", value: "refresh_token")
                   ) == true,
                   let error = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   AccountSessionRecovery.requiresSignIn(
                       status: response.statusCode,
                       code: error["error_code"] as? String ?? error["code"] as? String,
                       message: error["msg"] as? String ?? error["message"] as? String ?? error["error_description"] as? String
                   ) {
                    throw NativeAccountError.reauthenticationRequired
                }
                if response.statusCode == 404, request.url?.path.hasSuffix("/rpc/tripplot_team") == true,
                   let error = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   error["code"] as? String == "PGRST202" {
                    throw NativeAccountError.teamNotReady
                }
                let message = Self.localizedError(from: data, statusCode: response.statusCode)
                throw NativeAccountError.signInFailed(message)
            }
            return data
        } catch let error as NativeAccountError {
            throw error
        } catch {
            throw NativeAccountError.unavailable("서버에 연결하지 못했습니다. 네트워크 상태를 확인해주세요.")
        }
    }

    private static func localizedError(from data: Data, statusCode: Int) -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return "요청을 완료하지 못했습니다. (\(statusCode))"
        }
        for key in ["msg", "message", "error_description", "error"] {
            guard let value = json[key] as? String, !value.isEmpty else { continue }
            let normalized = value.lowercased()
            if normalized.contains("invalid login credentials") { return "이메일 또는 비밀번호를 확인해주세요." }
            if normalized.contains("email not confirmed") { return "이메일 인증을 완료한 뒤 로그인해주세요." }
            if normalized.contains("user already registered") { return "이미 가입된 이메일입니다. 로그인해주세요." }
            if normalized.contains("password should be at least") { return "비밀번호는 6자 이상 입력해주세요." }
            if normalized.contains("rate limit") { return "요청이 잠시 많습니다. 조금 뒤 다시 시도해주세요." }
            return value
        }
        return "요청을 완료하지 못했습니다. (\(statusCode))"
    }
}

@MainActor
final class NativeAccountStore: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published private(set) var session: NativeAuthSession?
    @Published private(set) var hasRestoredSession = false
    @Published private(set) var isWorking = false
    private(set) var isDeletingAccount = false
    private var shareOperations: Set<String> = []
    @Published var isSyncing = false
    @Published var lastSync: (summary: NativeSyncSummary, completedAt: Date)?
    @Published private(set) var recoveryPending = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    var userID: String? { session?.userID }
    var email: String? { session?.email }
    var dataAccountID: String? { userID ?? reconnectAccountID }

    let client = NativeSupabaseClient()
    private let vault = NativeCredentialVault()
    private var webAuthenticationSession: ASWebAuthenticationSession?
    private var reconnectAccountID: String?
    var sessionRefresh: (id: UUID, token: String, task: Task<NativeAuthSession, Error>)?
    var autoSyncTask: Task<Void, Never>?
    var syncAgain = false
    var remoteSyncProbe: (userID: String, fingerprint: String?, checkedAt: Date)?

    func restoreSession() async {
        defer { hasRestoredSession = true }
        guard !hasRestoredSession else { return }
        session = vault.loadSession()
    }

    func signIn(email: String, password: String) async {
        await runAccountAction {
            let data = try await client.authRequest(
                path: "auth/v1/token",
                query: [URLQueryItem(name: "grant_type", value: "password")],
                body: ["email": email.trimmingCharacters(in: .whitespacesAndNewlines), "password": password]
            )
            try self.acceptSession(data)
            self.statusMessage = "로그인되었습니다. 계정 여행을 확인하고 있습니다."
        }
    }

    func signUp(email: String, password: String) async {
        await runAccountAction {
            let verifier = try Self.makeVerifier()
            try vault.savePendingVerifier(verifier)
            let challenge = Self.challenge(for: verifier)
            let redirect = Self.callbackURL.absoluteString
            let data = try await client.authRequest(
                path: "auth/v1/signup",
                query: [URLQueryItem(name: "redirect_to", value: redirect)],
                body: ["email": email.trimmingCharacters(in: .whitespacesAndNewlines), "password": password,
                       "code_challenge": challenge, "code_challenge_method": "s256"]
            )
            if try self.acceptSessionIfPresent(data) {
                self.statusMessage = "계정이 만들어졌습니다."
            } else {
                self.statusMessage = "인증 메일을 보냈습니다. 메일의 확인 링크를 눌러 가입을 마무리해주세요."
            }
        }
    }

    func sendPasswordReset(email: String) async {
        await runAccountAction {
            let verifier = try Self.makeVerifier()
            try vault.savePendingVerifier(verifier)
            let data = try await client.authRequest(
                path: "auth/v1/recover",
                query: [URLQueryItem(name: "redirect_to", value: Self.callbackURL.absoluteString)],
                body: ["email": email.trimmingCharacters(in: .whitespacesAndNewlines),
                       "code_challenge": Self.challenge(for: verifier), "code_challenge_method": "s256"]
            )
            _ = data
            self.statusMessage = "비밀번호 재설정 메일을 보냈습니다. 메일의 링크를 눌러 앱으로 돌아와주세요."
        }
    }

    func updateRecoveredPassword(_ password: String) async {
        guard let session else { return }
        await runAccountAction {
            _ = try await client.dataRequest(path: "auth/v1/user", query: [], method: "PUT",
                                             body: ["password": password], accessToken: session.accessToken)
            self.recoveryPending = false
            self.statusMessage = "비밀번호를 변경했습니다."
        }
    }

    func signInWithGoogle() async {
        await runAccountAction {
            let config = try await client.configuration()
            let verifier = try Self.makeVerifier()
            try vault.savePendingVerifier(verifier)
            var components = URLComponents(url: config.baseURL.appendingPathComponent("auth/v1/authorize"), resolvingAgainstBaseURL: false)
            components?.queryItems = [
                URLQueryItem(name: "provider", value: "google"),
                URLQueryItem(name: "redirect_to", value: Self.callbackURL.absoluteString),
                URLQueryItem(name: "code_challenge", value: Self.challenge(for: verifier)),
                URLQueryItem(name: "code_challenge_method", value: "s256"),
                URLQueryItem(name: "prompt", value: "select_account")
            ]
            guard let authURL = components?.url else { throw NativeAccountError.configurationMissing }
            let callback = try await self.openAuthenticationSession(url: authURL)
            try await self.completeCallback(callback)
        }
    }

    func handleAuthenticationCallback(_ url: URL) async {
        guard url.scheme == Self.callbackURL.scheme, url.host == Self.callbackURL.host else { return }
        do {
            try await completeCallback(url)
            if recoveryPending {
                statusMessage = "새 비밀번호를 입력해주세요."
            } else {
                statusMessage = "이메일 인증이 완료되었습니다."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() async {
        guard !isWorking else { return }
        let departing = session
        if let departing {
            _ = try? await client.authRequest(
                path: "auth/v1/logout", query: [URLQueryItem(name: "scope", value: "local")],
                body: [:], accessToken: departing.accessToken
            )
        }
        guard session == departing else { return }
        clearLocalSession(retainingAccount: nil, message: "로그아웃했습니다. 이 계정의 기기 데이터는 보존됩니다.")
    }

    func deleteAccount(confirmedUserID: String) async {
        guard !isWorking, !isSyncing, shareOperations.isEmpty,
              let current = session, current.userID == confirmedUserID else { return }
        isDeletingAccount = true
        defer { isDeletingAccount = false }
        await runAccountAction {
            let valid = try await sessionForRequest(current)
            guard userID == confirmedUserID else { throw CancellationError() }
            try await sharingAPI().deleteAccount(accessToken: valid.accessToken)
            guard userID == confirmedUserID else { return }
            vault.clearPublishedShares(scope: confirmedUserID)
            clearLocalSession(retainingAccount: nil, message: "계정을 삭제했습니다.")
        }
    }

    func sharingAPI() throws -> SharedTripAPI {
        let address = Bundle.main.object(forInfoDictionaryKey: "TripPlotWebURL") as? String
        return try SharedTripAPI(baseURL: address.flatMap(URL.init(string:)))
    }

    func publishedShares(scope: String) throws -> [String: PublishedTripLink] {
        try vault.publishedShares(scope: scope)
    }

    func publish(_ trip: TripDocument, scope: String, collaborative: Bool = false) async throws -> PublishedTripLink {
        guard !isDeletingAccount, scope == (dataAccountID ?? "guest"), hasRestoredSession else { throw CancellationError() }
        let key = "\(scope):\(trip.id)"
        guard shareOperations.insert(key).inserted else { throw NativeAccountError.unavailable("공유 요청을 처리하고 있어요.") }
        defer { shareOperations.remove(key) }
        if let existing = try publishedShares(scope: scope)[trip.id] { return existing }
        let api = try sharingAPI()
        let token: String?
        if let session { token = try await sessionForRequest(session).accessToken }
        else if dataAccountID == nil { token = nil }
        else { throw NativeAccountError.reauthenticationRequired }
        guard scope == (dataAccountID ?? "guest") else { throw CancellationError() }
        let receipt = try await api.create(trip, accessToken: token, collaborative: collaborative)
        let link = PublishedTripLink(name: trip.name, receipt: receipt)
        do {
            try vault.updatePublishedShare(link, tripID: trip.id, scope: scope)
        } catch {
            try await api.revoke(receipt)
            throw error
        }
        return link
    }

    func revokePublishedShare(tripID: String, scope: String) async throws {
        guard !isDeletingAccount, scope == (dataAccountID ?? "guest"),
              let link = try publishedShares(scope: scope)[tripID] else { throw CancellationError() }
        let key = "\(scope):\(tripID)"
        guard shareOperations.insert(key).inserted else { throw NativeAccountError.unavailable("공유 요청을 처리하고 있어요.") }
        defer { shareOperations.remove(key) }
        try await sharingAPI().revoke(link.receipt)
        try vault.updatePublishedShare(nil, tripID: tripID, scope: scope)
    }

    func requireSignIn(for previous: NativeAuthSession) {
        guard session == previous else { return }
        clearLocalSession(retainingAccount: previous.userID,
                          message: NativeAccountError.reauthenticationRequired.localizedDescription)
    }

    private func clearLocalSession(retainingAccount accountID: String?, message: String) {
        vault.clearSession()
        vault.clearPendingVerifier()
        reconnectAccountID = accountID
        session = nil
        autoSyncTask?.cancel()
        autoSyncTask = nil
        syncAgain = false
        remoteSyncProbe = nil
        recoveryPending = false
        lastSync = nil
        statusMessage = message
        errorMessage = nil
    }

    private func acceptSession(_ data: Data) throws {
        guard try acceptSessionIfPresent(data), session != nil else { throw NativeAccountError.invalidResponse }
    }

    func acceptRefreshedSession(_ next: NativeAuthSession) {
        vault.saveSession(next)
        session = next
    }

    @discardableResult
    private func acceptSessionIfPresent(_ data: Data) throws -> Bool {
        guard let next = try Self.decodeSessionIfPresent(data) else { return false }
        vault.saveSession(next)
        if session?.userID != next.userID { lastSync = nil }
        reconnectAccountID = nil
        session = next
        recoveryPending = false
        return true
    }

    private func completeCallback(_ url: URL) async throws {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw NativeAccountError.invalidResponse }
        if let message = components.queryItems?.first(where: { $0.name == "error_description" })?.value {
            throw NativeAccountError.signInFailed(message)
        }
        guard let code = components.queryItems?.first(where: { $0.name == "code" })?.value else {
            throw NativeAccountError.callbackMissingCode
        }
        guard let verifier = vault.loadPendingVerifier() else { throw NativeAccountError.callbackVerifierMissing }
        let isRecovery = components.queryItems?.first(where: { $0.name == "type" })?.value == "recovery"
        let data = try await client.authRequest(
            path: "auth/v1/token",
            query: [URLQueryItem(name: "grant_type", value: "pkce")],
            body: ["auth_code": code, "code_verifier": verifier]
        )
        try acceptSession(data)
        vault.clearPendingVerifier()
        recoveryPending = isRecovery
    }

    private func runAccountAction(_ operation: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }
        do { try await operation() }
        catch { errorMessage = error.localizedDescription }
    }

    private func openAuthenticationSession(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let authSession = ASWebAuthenticationSession(url: url, callbackURLScheme: Self.callbackURL.scheme) { [weak self] callback, error in
                Task { @MainActor in
                    self?.webAuthenticationSession = nil
                    if let callback { continuation.resume(returning: callback) }
                    else { continuation.resume(throwing: error ?? NativeAccountError.invalidResponse) }
                }
            }
            authSession.presentationContextProvider = self
            authSession.prefersEphemeralWebBrowserSession = false
            webAuthenticationSession = authSession
            if !authSession.start() {
                webAuthenticationSession = nil
                continuation.resume(throwing: NativeAccountError.unavailable("로그인 창을 열지 못했습니다."))
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }

    private static let callbackURL = URL(string: "travelplaner://auth/callback")!

    private static func decodeSessionIfPresent(_ data: Data) throws -> NativeAuthSession? {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = json["access_token"] as? String,
              let refreshToken = json["refresh_token"] as? String,
              let user = json["user"] as? [String: Any],
              let userID = user["id"] as? String else { return nil }
        let email = user["email"] as? String ?? ""
        let now = Date().timeIntervalSince1970
        let expiresAt = (json["expires_at"] as? NSNumber)?.doubleValue
            ?? now + ((json["expires_in"] as? NSNumber)?.doubleValue ?? 3600)
        return NativeAuthSession(accessToken: accessToken, refreshToken: refreshToken, expiresAt: expiresAt, userID: userID, email: email)
    }

    static func decodeSession(_ data: Data, fallbackUserID: String, fallbackEmail: String) throws -> NativeAuthSession {
        if let session = try decodeSessionIfPresent(data) { return session }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = json["access_token"] as? String,
              let refreshToken = json["refresh_token"] as? String else { throw NativeAccountError.invalidResponse }
        let expiresAt = (json["expires_at"] as? NSNumber)?.doubleValue
            ?? Date().timeIntervalSince1970 + ((json["expires_in"] as? NSNumber)?.doubleValue ?? 3600)
        return NativeAuthSession(accessToken: accessToken, refreshToken: refreshToken, expiresAt: expiresAt,
                                 userID: fallbackUserID, email: fallbackEmail)
    }

    private static func makeVerifier() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw NativeAccountError.unavailable("보안 로그인 코드를 만들지 못했습니다.")
        }
        return Data(bytes).base64URLEncodedString()
    }

    private static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

private final class NativeCredentialVault {
    private let service = "com.travelplaner.app.nativepreview.auth"
    private let sessionAccount = "supabase-session"
    private let verifierAccount = "pkce-verifier"

    func loadSession() -> NativeAuthSession? {
        guard let data = read(account: sessionAccount) else { return nil }
        return try? JSONDecoder().decode(NativeAuthSession.self, from: data)
    }
    func saveSession(_ session: NativeAuthSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        save(data, account: sessionAccount)
    }
    func clearSession() { delete(account: sessionAccount) }
    func savePendingVerifier(_ verifier: String) throws {
        guard let data = verifier.data(using: .utf8) else { throw NativeAccountError.invalidResponse }
        save(data, account: verifierAccount)
    }
    func loadPendingVerifier() -> String? {
        guard let data = read(account: verifierAccount) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    func clearPendingVerifier() { delete(account: verifierAccount) }

    func publishedShares(scope: String) throws -> [String: PublishedTripLink] {
        guard let data = try checkedRead(account: "published:" + scope) else { return [:] }
        return try JSONDecoder().decode([String: PublishedTripLink].self, from: data)
    }

    func updatePublishedShare(_ link: PublishedTripLink?, tripID: String, scope: String) throws {
        var shares = try publishedShares(scope: scope)
        shares[tripID] = link
        let status = save(try JSONEncoder().encode(shares), account: "published:" + scope)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    func clearPublishedShares(scope: String) { delete(account: "published:" + scope) }

    private func read(account: String) -> Data? { try? checkedRead(account: account) }

    private func checkedRead(account: String) throws -> Data? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return result as? Data
    }
    @discardableResult
    private func save(_ data: Data, account: String) -> OSStatus {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        let attributes: [String: Any] = [kSecValueData as String: data,
                                         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            attributes.forEach { item[$0.key] = $0.value }
            return SecItemAdd(item as CFDictionary, nil)
        }
        return status
    }
    private func delete(account: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }
}
