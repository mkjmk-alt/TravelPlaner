public enum AccountSessionRecovery {
    public static func requiresSignIn(status: Int, code: String?, message: String?) -> Bool {
        guard [400, 401, 403].contains(status) else { return false }
        switch code {
        case "refresh_token_not_found", "refresh_token_already_used", "session_not_found", "session_expired":
            return true
        case nil:
            return message?.lowercased().hasPrefix("invalid refresh token") == true
        default:
            return false
        }
    }
}
