public enum AccountSyncDecision: Equatable {
    case matched, download, upload, review

    public static func activeRecord(
        local: String, remote: String, revision: Int, baselineHash: String?, baselineRevision: Int?
    ) -> Self {
        if local == remote { return .matched }
        guard let baselineHash, let baselineRevision else { return .review }
        if local == baselineHash { return .download }
        if revision == baselineRevision, remote == baselineHash { return .upload }
        return .review
    }
}
