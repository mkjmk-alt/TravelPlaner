import Foundation

public enum ExpensePaymentMethod: String, CaseIterable, Identifiable {
    case cash, card, transfer

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .cash: return "현금"
        case .card: return "카드"
        case .transfer: return "계좌이체"
        }
    }
}

public struct CashBalance {
    public let currency: String
    public let walletCount: Int
    public let spent: Decimal
    public let expected: Decimal
    public let difference: Decimal?
}

public enum CashReconciliation {
    public static func wallets(settings: [String: Any], defaultCurrency: String) -> [[String: Any]] {
        if let rows = settings["cashWallets"] as? [[String: Any]] {
            return rows.enumerated().map { index, row in
                var wallet = row
                let currency = CurrencyCatalog.normalizedCode(row["currency"] as? String) ?? defaultCurrency
                let id = row["id"] as? String
                wallet["currency"] = currency
                wallet["id"] = id.map { $0.isEmpty ? "\(currency)-\(index)" : $0 } ?? "\(currency)-\(index)"
                return wallet
            }
        }
        let ledgers = settings["cashLedgers"] as? [String: [String: Any]] ?? [:]
        return ledgers.keys.sorted().compactMap { key in
            guard let currency = CurrencyCatalog.normalizedCode(key), var wallet = ledgers[key] else { return nil }
            wallet["id"] = key
            wallet["currency"] = currency
            return wallet
        }
    }

    public static func balance(currency: String, wallets: [[String: Any]], expenses: [[String: Any]]) -> CashBalance {
        let matching = wallets.filter { $0["currency"] as? String == currency }
        let funded = matching.reduce(Decimal.zero) { sum, row in
            sum + (amount(row["initial"]) ?? 0) + (amount(row["additional"]) ?? 0)
        }
        let spent = expenses.reduce(Decimal.zero) { sum, row in
            guard row["paymentMethod"] as? String == ExpensePaymentMethod.cash.rawValue,
                  (CurrencyCatalog.normalizedCode(row["currency"] as? String) ?? "KRW") == currency else { return sum }
            return sum + (amount(row["amount"]) ?? 0)
        }
        let expected = funded - spent
        let actual = matching.compactMap { amount($0["actualRemaining"]) }
        let difference = !matching.isEmpty && actual.count == matching.count ? actual.reduce(0, +) - expected : nil
        return CashBalance(currency: currency, walletCount: matching.count, spent: spent, expected: expected, difference: difference)
    }

    private static func amount(_ raw: Any?) -> Decimal? {
        let text = (raw as? NSNumber)?.stringValue ?? (raw as? String)
        guard let text, Double(text)?.isFinite == true,
              let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), !value.isNaN else { return nil }
        return value
    }
}
