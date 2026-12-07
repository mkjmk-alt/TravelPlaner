import XCTest
@testable import NativeCore

final class TripBudgetPlanTests: XCTestCase {
    func testDirectAmountAndLegacyLodgingArePreservedInCategoryMode() {
        var settings: [String: Any] = [
            "limitKRW": 650000,
            "categoryBudgets": ["stay": 320000, "food": "130000", "transport": 80000.0, "invalid": true]
        ]
        let legacy = TripBudgetPlan(settings: settings)
        XCTAssertEqual(legacy.mode, .direct)
        XCTAssertEqual(legacy.limitKRW, 650000)
        XCTAssertEqual(legacy.allocatedKRW, 530000)
        XCTAssertEqual(legacy.categoryLimits["lodging"], 320000)
        XCTAssertNil(legacy.categoryLimits["invalid"])

        settings["budgetLimitMode"] = "categories"
        settings["categoryBudgets"] = ["stay": 320000, "lodging": 270000, "food": 130000]
        settings["budgetLocalCurrencyCategories"] = ["food"]
        let summed = TripBudgetPlan(settings: settings)
        XCTAssertEqual(summed.limitKRW, 400000)
        XCTAssertEqual(summed.directLimitKRW, 650000)
        XCTAssertEqual(summed.localCurrencyCategories, ["food"])
    }

    func testFixedRatesRoundTripAndUseRecordedAmountForMissingCurrencies() throws {
        let rate = try XCTUnwrap(BudgetExchangeRates(rates: ["JPY": 9.18, "USD": 1450], date: "2026-11-16"))
        let stored = try JSONSerialization.data(withJSONObject: ["budgetExchangeRates": rate.storedValue])
        var settings = try XCTUnwrap(JSONSerialization.jsonObject(with: stored) as? [String: Any])
        let original = try XCTUnwrap(TripBudgetPlan(settings: settings).fixedRates)

        let yen: [String: Any] = ["amount": 10540, "currency": "JPY", "amountKRW": 110000]
        XCTAssertEqual(original.amountKRW(for: yen), 96757)
        XCTAssertEqual(original.amountKRW(for: ["amount": 20, "currency": "USD"]), 29000)
        XCTAssertEqual(original.amountKRW(for: ["amount": 1600, "currency": "KRW"]), 1600)
        XCTAssertEqual(original.amountKRW(for: ["amount": 35, "currency": "EUR", "amountKRW": 53000.0]), 53000)
        XCTAssertEqual(original.amountKRW(for: ["amount": 10, "currency": "GBP", "exchangeRate": 1900]), 19000)
        XCTAssertNil(original.amountKRW(for: ["amount": 5, "currency": "CAD"]))

        settings["exchangeRates"] = ["JPY": ["krwPerUnit": 11.5]]
        let afterLiveRateChange = try XCTUnwrap(TripBudgetPlan(settings: settings).fixedRates)
        XCTAssertEqual(afterLiveRateChange.amountKRW(for: yen), original.amountKRW(for: yen))
        XCTAssertEqual(afterLiveRateChange.date, "2026-11-16")
    }
    func testRecordedActualsStayIndependentOfFixedBudget() throws {
        let fixed = try XCTUnwrap(BudgetExchangeRates(rates: ["USD": 150], date: "2026-11-16"))
        var row: [String: Any] = ["currency": "USD", "amount": "1.005", "exchangeRate": "100"]
        XCTAssertEqual(BudgetExchangeRates.recordedWon(for: row), 101)
        XCTAssertEqual(fixed.amountKRW(for: row), 151)
        row["amountKRW"] = 0
        XCTAssertEqual(BudgetExchangeRates.recordedWon(for: row), 0)
        XCTAssertEqual(fixed.amountKRW(for: row), 151)
        XCTAssertNil(BudgetExchangeRates.recordedWon(for: ["currency": "USD", "amount": 2]))
        XCTAssertEqual(BudgetExchangeRates.recordedWon(for: ["amount": 12.5]), 13)
        XCTAssertEqual(BudgetExchangeRates.recordedWon(for: ["currency": "USD", "amountKRW": "37.5"]), 38)
        XCTAssertEqual(TripExpense.day(["day": "Day 2"]), 2)
        XCTAssertEqual(TripExpense.day(["day": "0일차"]), 0)
    }

    func testSaveWithoutQuoteAndPreserveConversionOnMemoEdit() throws {
        func resolve(_ amount: Double = 12, original: [String: Any]? = nil, rate: String = "",
                     won: String = "", quote: Double? = nil) -> ExpenseConversion? {
            ExpenseConversion.resolve(amount: amount, currency: "USD", original: original, manualWon: won,
                                      manualRate: rate, quote: quote, quoteDate: nil)
        }
        let missing = try XCTUnwrap(resolve())
        XCTAssertNil(missing.won)
        XCTAssertTrue(missing.fields["exchangeRate"] is NSNull)
        XCTAssertTrue(missing.fields["amountKRW"] is NSNull)
        let original = missing.fields.merging(["currency": "USD", "amount": "12"]) { _, new in new }
        let preserved = try XCTUnwrap(resolve(original: original, quote: 1500))
        XCTAssertTrue(preserved.fields.isEmpty)
        XCTAssertNil(preserved.won)
        XCTAssertEqual(resolve(13, original: original, quote: 1500)?.won, 19500)
        XCTAssertEqual(resolve(original: original, won: "0", quote: 1500)?.won, 0)
        XCTAssertEqual(resolve(original: original, rate: "10")?.won, 120)
        XCTAssertNil(resolve(rate: "0"))
        XCTAssertNil(resolve(won: "1.5"))
        XCTAssertNil(resolve(0))
    }

    func testTravelDailyAndPerPersonAveragesRoundIndependently() {
        let summary = TripSpendingAverages(total: 1206, preparation: 905, days: 3, people: 2)
        XCTAssertEqual(summary.daily, 100)
        XCTAssertEqual(summary.dailyPerPerson, 50)
        XCTAssertEqual(summary.perPerson, 603)
        let tie = TripSpendingAverages(total: 5, preparation: 0, days: 2, people: 2)
        XCTAssertEqual(tie.daily, 3)
        XCTAssertEqual(tie.dailyPerPerson, 1)
        XCTAssertNil(TripSpendingAverages(total: nil, preparation: 0, days: 1, people: 1).daily)
    }

}
