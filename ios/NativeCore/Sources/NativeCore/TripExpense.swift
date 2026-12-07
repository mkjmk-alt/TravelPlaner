import Foundation
import CoreFoundation

public enum TripExpense {
    public static func day(_ row: [String: Any]) -> Int {
        if let number = row["day"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
           let day = Int(exactly: number.doubleValue), day >= 0 { return day }
        guard var text = (row["day"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return 1 }
        if text.hasPrefix("day") { text.removeFirst(3) }
        else if text.hasSuffix("일차") { text.removeLast(2) }
        guard let day = Int(text.trimmingCharacters(in: .whitespaces)), day >= 0 else { return 1 }
        return day
    }

    public static func normalizedPreparationLabel(_ value: Any?) -> String? {
        guard let name = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, name.count <= 32, !name.contains(where: \.isNewline),
              name != "여행 전 준비", name != "기타 준비 지출" else { return nil }
        return name
    }

    public static func preparationLabel(_ row: [String: Any]) -> String? {
        guard day(row) == 0 else { return nil }
        return normalizedPreparationLabel(row["preTripExpenseLabel"])
    }

    public static func preparationLabels(in trip: TripDocument) -> [String] {
        let settings = trip.raw["budgetSettings"] as? [String: Any]
        let custom = (settings?["preTripExpenseLabels"] as? [Any] ?? []).compactMap(normalizedPreparationLabel)
        let referenced = (trip.raw["expenses"] as? [[String: Any]] ?? []).compactMap(preparationLabel)
        var seen = Set<String>()
        return (["항공비", "숙박비"] + custom + referenced).filter { seen.insert($0).inserted }
    }

    public static func participantID(_ raw: Any?) -> String {
        switch raw.flatMap({ try? ItemKey(json: $0) }) {
        case .string(let id): return id.trimmingCharacters(in: .whitespacesAndNewlines)
        case .integer(let id): return String(id)
        case nil: return ""
        }
    }

    public static func settlementParticipants(in trip: TripDocument) -> [SettlementParticipant] {
        let rows = trip.raw["settlementParticipants"] as? [[String: Any]] ?? []
        return ExpenseSettlement.normalizeParticipants(rows.compactMap { row in
            guard let name = row["name"] as? String else { return nil }
            return SettlementParticipant(id: participantID(row["id"]), name: name)
        })
    }

    public static func split(in row: [String: Any], participants: [SettlementParticipant]) -> ExpenseSplit {
        let ids = (row["participantIds"] as? [Any] ?? []).map(participantID)
        return ExpenseSettlement.normalizeSplit(
            payerID: participantID(row["payerId"]), participantIDs: ids,
            explicit: row["participantIdsExplicit"] as? Bool == true, participants: participants
        )
    }
}

public enum ExpenseChange {
    case upsert(ItemKey, fields: [String: Any], insertIfMissing: Bool)
    case updateSplit(ItemKey, ExpenseSplitAction)
    case delete(ItemKey)
    case move(ItemKey, offset: Int)
}

public struct ExpenseUndo {
    fileprivate let previous: Data
    fileprivate let changed: Data

    init(previous: Data, changed: Data) {
        self.previous = previous
        self.changed = changed
    }

    func restore(current: Data) throws -> [[String: Any]] {
        guard current == changed else { throw ExpenseChangeError.staleUndo }
        guard let rows = try JSONSerialization.jsonObject(with: previous) as? [[String: Any]] else {
            throw TripError.invalidDocument
        }
        return rows
    }
}

public enum ExpenseChangeError: LocalizedError {
    case missingExpense, missingParticipant, staleUndo, invalidPreparationLabel

    public var errorDescription: String? {
        switch self {
        case .missingExpense: return "지출 내역이 바뀌었어요. 목록을 다시 확인해주세요."
        case .missingParticipant: return "정산 참여자가 바뀌었어요. 목록을 다시 확인해주세요."
        case .staleUndo: return "지출이 다른 곳에서 변경되어 실행 취소할 수 없어요."
        case .invalidPreparationLabel: return "여행 전 지출에 사용할 항목 이름을 32자 이내로 입력해주세요."
        }
    }
}
