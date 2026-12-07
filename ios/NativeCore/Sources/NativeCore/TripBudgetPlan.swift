import Foundation
import CoreFoundation

public struct TripBudgetPlan {
    public enum LimitMode: String, CaseIterable {
        case direct, categories
    }

    public let mode: LimitMode
    public let directLimitKRW: Int
    public let categoryLimits: [String: Int]
    public let localCurrencyCategories: Set<String>
    public let fixedRates: BudgetExchangeRates?

    public init(settings: [String: Any]) {
        mode = LimitMode(rawValue: settings["budgetLimitMode"] as? String ?? "") ?? .direct
        directLimitKRW = Self.nonnegativeWon(settings["limitKRW"]) ?? 0
        let rawLimits = settings["categoryBudgets"] as? [String: Any] ?? [:]
        var limits: [String: Int] = [:]
        for (category, raw) in rawLimits where category != "stay" {
            limits[category] = Self.nonnegativeWon(raw)
        }
        if limits["lodging"] == nil {
            limits["lodging"] = Self.nonnegativeWon(rawLimits["stay"])
        }
        categoryLimits = limits
        localCurrencyCategories = Set(settings["budgetLocalCurrencyCategories"] as? [String] ?? [])
        fixedRates = BudgetExchangeRates(saved: settings["budgetExchangeRates"])
    }

    public var allocatedKRW: Int { Self.total(categoryLimits.values) }
    public var limitKRW: Int { mode == .categories ? allocatedKRW : directLimitKRW }

    public static func total(_ amounts: some Sequence<Int>) -> Int {
        amounts.reduce(0) { total, amount in total + min(Int.max - total, max(0, amount)) }
    }

    public static func nonnegativeWon(_ value: Any?) -> Int? {
        if let string = value as? String, let amount = Int(string), amount >= 0 { return amount }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let amount = Int(number.stringValue) ?? Int(exactly: number.doubleValue),
              amount >= 0 else { return nil }
        return amount
    }
}

public struct TripSpendingAverages {
    public let days: Int
    public let people: Int
    public let perPerson: Int?
    public let daily: Int?
    public let dailyPerPerson: Int?

    public init(total: Int?, preparation: Int, days: Int, people: Int) {
        self.days = days
        self.people = max(1, people)
        func roundedShare(_ amount: Int, _ count: Int) -> Int {
            let remainder = amount % count
            return amount / count + (remainder >= count - remainder ? 1 : 0)
        }
        perPerson = total.map { roundedShare($0, max(1, people)) }
        let travel = total.map { max(0, $0 - preparation) }
        daily = days > 0 ? travel.map { roundedShare($0, days) } : nil
        let (divisor, overflow) = days.multipliedReportingOverflow(by: max(1, people))
        dailyPerPerson = days > 0 ? travel.map { amount in
            if overflow { return Int((Double(amount) / Double(days) / Double(max(1, people))).rounded()) }
            return roundedShare(amount, divisor)
        } : nil
    }
}

public struct ExpenseConversion {
    public let won: Int?
    public let fields: [String: Any]
    public var preservesOriginal: Bool { fields.isEmpty }

    public static func resolve(amount: Double, currency: String, original: [String: Any]?,
                               manualWon: String, manualRate: String, quote: Double?,
                               quoteDate: String?) -> ExpenseConversion? {
        guard amount.isFinite, amount > 0 else { return nil }
        if let original, manualWon.isEmpty, manualRate.isEmpty,
           currency == (CurrencyCatalog.normalizedCode(original["currency"] as? String) ?? "KRW"),
           BudgetExchangeRates.nonnegativeNumber(original["amount"]) == amount {
            return .init(won: BudgetExchangeRates.recordedWon(for: original), fields: [:])
        }
        let won: Int?
        let rate: Double?
        let mode: String
        if !manualWon.isEmpty {
            guard let entered = Int(manualWon), entered >= 0 else { return nil }
            won = entered
            rate = nil
            mode = "manual"
        } else {
            if !manualRate.isEmpty {
                guard let entered = Double(manualRate), entered.isFinite, entered > 0 else { return nil }
                rate = entered
                mode = "manual"
            } else {
                rate = currency == "KRW" ? 1 : quote
                mode = "auto"
            }
            won = rate.flatMap { BudgetExchangeRates.convertToWon(amount: amount, rate: $0) }
            if rate != nil && won == nil { return nil }
        }
        return .init(won: won, fields: [
            "amountKRW": won.map { $0 as Any } ?? NSNull(),
            "exchangeRate": rate.map { $0 as Any } ?? NSNull(),
            "exchangeRateMode": mode,
            "exchangeRateReferenceDate": manualWon.isEmpty && manualRate.isEmpty ? quoteDate ?? "" : ""
        ])
    }
}

public struct BudgetExchangeRates {
    public let rates: [String: Double]
    public let date: String

    public init?(rates: [String: Double], date: String) {
        let validRates = rates.filter { code, rate in
            rate.isFinite && rate > 0 && code != "KRW" && CurrencyCatalog.normalizedCode(code) == code
        }
        guard !validRates.isEmpty, TripDate.date(date) != nil else { return nil }
        self.rates = validRates
        self.date = date
    }

    public init?(saved: Any?) {
        guard let saved = saved as? [String: Any], let date = saved["date"] as? String,
              let rates = saved["rates"] as? [String: Any] else { return nil }
        self.init(rates: rates.compactMapValues(Self.positiveNumber), date: date)
    }

    public var storedValue: [String: Any] { ["date": date, "rates": rates] }

    public func amountKRW(for expense: [String: Any]) -> Int? {
        let code = CurrencyCatalog.normalizedCode(expense["currency"] as? String) ?? "KRW"
        let amount = Self.positiveNumber(expense["amount"])
        if code != "KRW", let amount, let rate = rates[code],
           let won = Self.convertToWon(amount: amount, rate: rate) { return won }
        return Self.recordedWon(for: expense)
    }

    public static func recordedWon(for expense: [String: Any]) -> Int? {
        if let stored = TripBudgetPlan.nonnegativeWon(expense["amountKRW"]) { return stored }
        if let stored = nonnegativeNumber(expense["amountKRW"]), let won = convertToWon(amount: stored, rate: 1) {
            return won
        }
        guard let amount = nonnegativeNumber(expense["amount"]) else { return nil }
        let code = CurrencyCatalog.normalizedCode(expense["currency"] as? String) ?? "KRW"
        guard let rate = code == "KRW" ? 1 : positiveNumber(expense["exchangeRate"]) else { return nil }
        return convertToWon(amount: amount, rate: rate)
    }

    public static func convertToWon(amount: Double, rate: Double) -> Int? {
        guard amount.isFinite, amount >= 0, rate.isFinite, rate > 0,
              let original = Decimal(string: String(amount), locale: Locale(identifier: "en_US_POSIX")),
              let quote = Decimal(string: String(rate), locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        var product = original * quote
        var rounded = Decimal()
        NSDecimalRound(&rounded, &product, 0, .plain)
        return Int(NSDecimalNumber(decimal: rounded).stringValue)
    }

    private static func positiveNumber(_ value: Any?) -> Double? {
        nonnegativeNumber(value).flatMap { $0 > 0 ? $0 : nil }
    }

    fileprivate static func nonnegativeNumber(_ value: Any?) -> Double? {
        let amount: Double
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            amount = number.doubleValue
        } else if let text = value as? String, let parsed = Double(text) {
            amount = parsed
        } else {
            return nil
        }
        return amount.isFinite && amount >= 0 ? amount : nil
    }
}
