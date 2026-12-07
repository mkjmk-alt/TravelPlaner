public enum ExpenseCategories {
    public struct Option: Identifiable {
        public let id: String
        public let label: String
        public let emoji: String
    }

    // Match the order, labels and storage codes in src/expenseCategories.js.
    public static let all: [Option] = [
        .init(id: "food", label: "식비", emoji: "🍽️"),
        .init(id: "cafe", label: "카페·간식", emoji: "☕"),
        .init(id: "transport", label: "교통", emoji: "🚕"),
        .init(id: "lodging", label: "숙박", emoji: "🛏️"),
        .init(id: "flight", label: "항공", emoji: "✈️"),
        .init(id: "sightseeing", label: "관광", emoji: "🎟️"),
        .init(id: "activity", label: "액티비티·체험", emoji: "🎢"),
        .init(id: "shopping", label: "쇼핑", emoji: "🛍️"),
        .init(id: "essentials", label: "생활·편의", emoji: "🧴"),
        .init(id: "medical", label: "의료·약국", emoji: "💊"),
        .init(id: "communication", label: "통신", emoji: "📶"),
        .init(id: "insurance", label: "보험", emoji: "🛡️"),
        .init(id: "other", label: "기타", emoji: "🧾")
    ]

    public static func normalize(_ value: String) -> String { value == "stay" ? "lodging" : (value.isEmpty ? "other" : value) }

    public static func option(for value: String) -> Option {
        let id = normalize(value)
        return all.first { $0.id == id } ?? .init(id: id, label: "기존 분류", emoji: "🧾")
    }
}
