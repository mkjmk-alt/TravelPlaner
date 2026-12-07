import SwiftUI
import UniformTypeIdentifiers
import NativeCore

func expenseKey(_ row: [String: Any]) -> ItemKey? {
    row["id"].flatMap { try? ItemKey(json: $0) }
}

func expenseTitle(_ row: [String: Any]) -> String {
    let title = rawString(row["desc"]).trimmingCharacters(in: .whitespacesAndNewlines)
    if !title.isEmpty { return title }
    let memo = rawString(row["memo"]).trimmingCharacters(in: .whitespacesAndNewlines)
    return memo.isEmpty ? ExpenseCategories.option(for: rawString(row["category"])).label : memo
}

func expenseCalendarDate(_ day: Int, trip: TripDocument) -> Date? {
    guard day > 0, day <= trip.dayCount, let start = TripDate.date(trip.startDate) else { return nil }
    return TripDate.calendar.date(byAdding: .day, value: day - 1, to: start)
}

private func expenseDate(_ day: Int, trip: TripDocument) -> String? {
    expenseCalendarDate(day, trip: trip).map(TripDate.string)
}

func expenseDayLabel(_ day: Int, trip: TripDocument) -> String {
    guard day > 0 else { return "여행 전 준비" }
    return "\(day)일차" + (expenseDate(day, trip: trip).map { " · \($0)" } ?? "")
}

private let localExpenseCalendar = Calendar(identifier: .gregorian)

private func expenseLocalDate(_ date: Date) -> String {
    let parts = localExpenseCalendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
}

func todayExpenseDay(_ trip: TripDocument, now: Date = Date()) -> Int {
    guard let start = TripDate.date(trip.startDate), let today = TripDate.date(expenseLocalDate(now)),
          let distance = TripDate.calendar.dateComponents([.day], from: start, to: today).day,
          (0..<trip.dayCount).contains(distance) else { return 1 }
    return distance + 1
}

func expenseTimeDate(_ time: String) -> Date? {
    let parts = time.split(separator: ":").compactMap { Int($0) }
    guard parts.count == 2 && TripSchedule.validTime(time) else { return nil }
    return localExpenseCalendar.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
}

func expenseTimeString(_ date: Date) -> String {
    let parts = localExpenseCalendar.dateComponents([.hour, .minute], from: date)
    return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
}

private func uniqueCurrencies(_ codes: [String]) -> [String] {
    var seen = Set<String>()
    return codes.compactMap(CurrencyCatalog.normalizedCode).filter { seen.insert($0).inserted }
}

private func favoriteCodes(_ storage: String) -> [String] {
    uniqueCurrencies(storage.split(separator: ",").map(String.init))
}

func expenseQuickCurrencies(travel: String, favorites: String, additional: [String] = []) -> [String] {
    uniqueCurrencies(["KRW", travel] + favoriteCodes(favorites) + additional)
}

func expenseMoney(_ amount: Decimal, currency: String) -> String {
    amount.formatted(.number.precision(.fractionLength(0...16))) + " " + currency
}

func budgetExportName(_ name: String, suffix: String) -> String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " _-"))
    let safe = name.components(separatedBy: allowed.inverted).joined(separator: "_")
    let stem = safe.trimmingCharacters(in: .whitespacesAndNewlines)
    return "\(stem.isEmpty ? "여행" : String(stem.prefix(80)))-\(suffix)"
}

struct BudgetExportFile: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText, .png]
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct BudgetExpense {
    let raw: [String: Any]
    let won: Int?
    var currency: String { CurrencyCatalog.normalizedCode(raw["currency"] as? String) ?? "KRW" }
    var original: Decimal {
        let amount = rawDouble(raw["amount"])
        guard amount.isFinite else { return 0 }
        let value = Decimal(string: String(amount), locale: Locale(identifier: "en_US_POSIX"))
        return value ?? 0
    }
}

struct BudgetCurrencyTotal: Identifiable {
    let id: String
    let original: Decimal
    let won: Int
    let missingRates: Int
}

struct BudgetDayTotal: Identifiable {
    let id: Int
    let rows: [BudgetExpense]
    var amount: Int { BudgetOverview.total(rows) }
    var currencies: [BudgetCurrencyTotal] { BudgetOverview.currencyTotals(rows) }
}

private enum BudgetAmountDisplay {
    case won
    case local(code: String, rate: Double?)
    case dual(code: String, rate: Double?)

    func amount(_ won: Int) -> String {
        let korean = "₩\(won.formatted())"
        switch self {
        case .won:
            return korean
        case .local(let code, let rate):
            return Self.localAmount(won, code: code, rate: rate) ?? "환율 확인 필요"
        case .dual(let code, let rate):
            let local = Self.localAmount(won, code: code, rate: rate)
            return korean + (local.map { " · \($0)" } ?? "")
        }
    }

    static func localAmount(_ won: Int, code: String, rate: Double?) -> String? {
        guard code != "KRW", let rate else { return nil }
        let value = Double(won) / rate
        guard value.isFinite else { return nil }
        return "약 \(value.formatted(.currency(code: code)))"
    }
}

struct BudgetOverview {
    let trip: TripDocument
    let rows: [BudgetExpense]
    let plan: TripBudgetPlan
    let localRate: Double?
    let budgetRateLabel: String?
    var limit: Int { plan.limitKRW }
    let amount: Int
    let missingRates: Int
    let days: [BudgetDayTotal]
    let currencies: [BudgetCurrencyTotal]
    let categories: [String: Int]
    let payments: [String: Int]
    let budgetAmount: Int
    let budgetCategories: [String: Int]
    let averages: TripSpendingAverages

    init(trip: TripDocument, rates: BudgetRates, plan: TripBudgetPlan? = nil) {
        self.trip = trip
        let plan = plan ?? TripBudgetPlan(settings: rates.settings)
        self.plan = plan
        let currency = trip.travelCurrency
        let quote = rates.quote(for: currency)
        if currency == "KRW" {
            localRate = nil
            budgetRateLabel = plan.fixedRates.map { "예산 기준 환율 · \($0.date)" }
        } else if let fixed = plan.fixedRates {
            localRate = fixed.rates[currency]
            budgetRateLabel = localRate.map { budgetRateLabelFor("예산 기준 환율", code: currency, rate: $0, date: fixed.date) }
                ?? "\(currency) 예산 기준 환율을 설정해주세요."
        } else {
            localRate = quote?.krwPerUnit
            budgetRateLabel = quote.map {
                budgetRateLabelFor("현재 환율", code: currency, rate: $0.krwPerUnit, date: $0.date)
            } ?? "\(currency) 환율을 확인하고 있어요."
        }
        let rows = (trip.raw["expenses"] as? [[String: Any]] ?? []).map { row in
            BudgetExpense(raw: row, won: BudgetExchangeRates.recordedWon(for: row))
        }
        self.rows = rows
        self.amount = Self.total(rows)
        self.missingRates = rows.count { $0.won == nil }
        self.days = Dictionary(grouping: rows) { TripExpense.day($0.raw) }
            .map { BudgetDayTotal(id: $0.key, rows: $0.value) }.sorted { $0.id < $1.id }
        self.currencies = Self.currencyTotals(rows)
        let knownCategories = Set(ExpenseCategories.all.map(\.id))
        let groupedCategories = Dictionary(grouping: rows) {
            let category = ExpenseCategories.normalize(rawString($0.raw["category"]))
            return knownCategories.contains(category) ? category : "other"
        }
        categories = groupedCategories.mapValues(Self.total)
        if let fixed = plan.fixedRates {
            budgetCategories = groupedCategories.mapValues { rows in
                TripBudgetPlan.total(rows.compactMap { fixed.amountKRW(for: $0.raw) })
            }
            budgetAmount = TripBudgetPlan.total(budgetCategories.values)
        } else {
            budgetCategories = categories
            budgetAmount = amount
        }
        averages = TripSpendingAverages(total: !rows.isEmpty && missingRates == rows.count ? nil : amount,
                                         preparation: days.first(where: { $0.id == 0 })?.amount ?? 0,
                                         days: max(trip.dayCount, days.last?.id ?? 0),
                                         people: TripExpense.settlementParticipants(in: trip).count)
        self.payments = Dictionary(grouping: rows) {
            ExpensePaymentMethod(rawValue: rawString($0.raw["paymentMethod"]))?.rawValue ?? ""
        }.mapValues(Self.total)
    }

    static func total(_ rows: [BudgetExpense]) -> Int {
        TripBudgetPlan.total(rows.compactMap(\.won))
    }

    static func currencyTotals(_ rows: [BudgetExpense]) -> [BudgetCurrencyTotal] {
        Dictionary(grouping: rows, by: \.currency).map { code, rows in
            BudgetCurrencyTotal(id: code, original: rows.reduce(Decimal.zero) { $0 + $1.original },
                                won: total(rows), missingRates: rows.count { $0.won == nil })
        }.sorted { $0.id < $1.id }
    }

    func csv() -> Data {
        let header = ["일차", "날짜", "지출 내용", "카테고리", "메모", "금액", "통화", "결제 수단", "원화 환산", "소비 시간"]
        let lines = rows.map { row in
            let day = TripExpense.day(row.raw)
            let payment = ExpensePaymentMethod(rawValue: rawString(row.raw["paymentMethod"]))
            return [
                day == 0 ? "여행 전 준비" : "\(day)일차", expenseDate(day, trip: trip) ?? "",
                csvText(expenseTitle(row.raw)), ExpenseCategories.option(for: rawString(row.raw["category"])).label,
                csvText(rawString(row.raw["memo"])), NSDecimalNumber(decimal: row.original).stringValue, row.currency,
                payment?.label ?? "미지정", row.won.map(String.init) ?? "", csvText(rawString(row.raw["time"]))
            ]
        }
        let csv = ([header] + lines).map { columns in
            columns.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ",")
        }.joined(separator: "\r\n")
        return Data(("\u{FEFF}" + csv + "\r\n").utf8)
    }

    private func csvText(_ value: String) -> String {
        let first = value.drop(while: \.isWhitespace).first
        if let first, "=+-@".contains(first) { return "'" + value }
        return value
    }
}

struct BudgetSummaryCard: View {
    let overview: BudgetOverview
    private let accent = TripPlotRootTab.budget.accent

    var body: some View {
        TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 10) {
                Text("총 지출 · 기록된 원화 환산액")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(accent)
                Text("₩\(overview.amount.formatted())")
                    .font(.title.bold().monospacedDigit())
                    .foregroundStyle(TripPlotTheme.primaryText)
                    .accessibilityIdentifier("expenseTotal")
                if overview.plan.mode == .categories {
                    Text("카테고리 한도 합산").font(.caption).foregroundStyle(TripPlotTheme.secondaryText)
                }
                BudgetLimitStatus(spent: overview.budgetAmount, limit: overview.limit,
                                  display: .dual(code: overview.trip.travelCurrency, rate: overview.localRate))
                if let rate = overview.budgetRateLabel {
                    Text(rate).font(.caption).foregroundStyle(TripPlotTheme.secondaryText)
                }
                if overview.missingRates > 0 {
                    Label("환율 미확인 \(overview.missingRates)건은 원화 합계에서 제외했어요.", systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(TripPlotTheme.secondaryText)
                }
                if !overview.currencies.isEmpty {
                    Divider()
                    ForEach(overview.currencies) { entry in
                        LabeledContent {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(expenseMoney(entry.original, currency: entry.id)).fontWeight(.semibold)
                                if entry.id != "KRW" {
                                    Text(entry.missingRates > 0 ? "₩\(entry.won.formatted()) · 일부 환율 미확인" : "₩\(entry.won.formatted())")
                                        .font(.caption).foregroundStyle(TripPlotTheme.secondaryText)
                                }
                            }
                        } label: {
                            Text(currencyName(entry.id)).foregroundStyle(TripPlotTheme.slate)
                        }
                        .font(.subheadline)
                    }
                }
            }
        }
    }
}

private struct ExpenseProgressBar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.15))
                Capsule().fill(color)
                    .frame(width: geometry.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 7)
    }
}

private struct BudgetLimitStatus: View {
    let spent: Int
    let limit: Int
    var display: BudgetAmountDisplay = .won

    var body: some View {
        if limit > 0 {
            let used = Double(spent) / Double(limit)
            let over = spent > limit
            let balance = over ? spent - limit : limit - spent
            let color = over ? TripPlotTheme.danger : TripPlotRootTab.budget.accent
            VStack(alignment: .leading, spacing: 5) {
                ExpenseProgressBar(fraction: used, color: color)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("예산 사용률")
                    .accessibilityValue(used.formatted(.percent.precision(.fractionLength(1))))
                Text("한도 \(display.amount(limit)) · \(used.formatted(.percent.precision(.fractionLength(1)))) 사용")
                    .foregroundStyle(TripPlotTheme.secondaryText)
                Text("\(over ? "예산 초과" : "남은 예산") \(display.amount(balance))")
                    .fontWeight(.semibold).foregroundStyle(color)
            }
            .font(.caption)
        } else {
            Text("예산 한도 없음").font(.caption).foregroundStyle(TripPlotTheme.secondaryText)
        }
    }
}

private func budgetRateLabelFor(_ title: String, code: String, rate: Double, date: String?) -> String {
    let value = rate.formatted(.number.precision(.significantDigits(1...8)))
    return "\(title) · 1 \(code) = ₩\(value)" + (date.map { " · \($0)" } ?? "")
}

struct ExpenseBudgetSettingsView: View {
    @EnvironmentObject private var store: NativeTripStore
    @Environment(\.dismiss) private var dismiss
    let trip: TripDocument
    @ObservedObject var rateStore: BudgetRateStore
    @State private var limitDraft: String?
    @State private var modeDraft: TripBudgetPlan.LimitMode?
    @State private var categoryDrafts: [String: String] = [:]
    @State private var displayDrafts: [String: Bool] = [:]
    @State private var rateDraft: BudgetExchangeRates?
    @State private var editingRate = false
    @State private var error: String?
    private let accent = TripPlotRootTab.budget.accent

    var body: some View {
        NavigationStack {
            if let current = store.trips.first(where: { $0.id == trip.id }) {
                let rates = rateStore.rates(for: current)
                let settings = rates.settings.merging(changes(from: rates.settings)) { _, new in new }
                let overview = BudgetOverview(trip: current, rates: rates, plan: TripBudgetPlan(settings: settings))
                let currency = current.travelCurrency
                let foreignCodes = uniqueCurrencies([currency] + overview.currencies.map(\.id)).filter { $0 != "KRW" }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        budgetSummary(overview)
                        overallBudget(overview)
                        if !foreignCodes.isEmpty { budgetRateSection(overview) }
                        VStack(alignment: .leading, spacing: 4) {
                            TripPlotSectionHeading(title: "카테고리별 예산")
                            if currency != "KRW" {
                                Text("한도는 원화로 입력하고, 사용액과 남은 금액의 표시 통화를 고를 수 있어요.")
                                    .font(.footnote)
                                    .foregroundStyle(TripPlotTheme.secondaryText)
                            }
                        }
                        .padding(.top, 6)
                        ForEach(ExpenseCategories.all) { categoryBudget($0, overview: overview) }
                    }
                    .frame(maxWidth: 560)
                    .padding(.horizontal, TripPlotTheme.pageInset)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .background(TripPlotTheme.softSurface)
                .navigationTitle("예산 설정")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("저장", action: save) }
                }
                .sheet(isPresented: $editingRate) {
                    let nativeRates = rates.snapshot.map { Array($0.rates.keys) } ?? []
                    let manualCodes = (rates.settings["exchangeRates"] as? [String: Any] ?? [:]).keys
                    let legacyCodes = (rates.settings["manualRates"] as? [String: Any] ?? [:]).keys
                    let codes = uniqueCurrencies(foreignCodes + nativeRates + Array(manualCodes) + Array(legacyCodes))
                        .filter { $0 != "KRW" }
                    let available = Dictionary(uniqueKeysWithValues: codes.compactMap { code in
                        rates.quote(for: code).map { (code, $0.krwPerUnit) }
                    })
                    ExpenseBudgetExchangeRateEditor(
                        codes: foreignCodes,
                        requiredCode: currency == "KRW" ? nil : currency,
                        fixedRates: overview.plan.fixedRates,
                        currentRates: available
                    ) { rateDraft = $0 }
                }
                .alert("예산 설정", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                    Button("확인") { error = nil }
                } message: { Text(error ?? "") }
            }
        }
        .tint(TripPlotRootTab.budget.accent)
        .interactiveDismissDisabled()
    }

    private func budgetSummary(_ overview: BudgetOverview) -> some View {
        let spent = overview.budgetAmount
        let limit = overview.limit
        let isOver = limit > 0 && spent > limit
        let balance = isOver ? spent - limit : max(0, limit - spent)
        let color = isOver ? TripPlotTheme.danger : accent
        let currency = overview.trip.travelCurrency
        let display = BudgetAmountDisplay.dual(code: currency, rate: overview.localRate)
        return TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 12) {
                heading("예산 현황", icon: "chart.bar.xaxis")

                VStack(alignment: .leading, spacing: 4) {
                    Text(limit == 0 ? "총 사용액" : isOver ? "초과 금액" : "남은 예산")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(TripPlotTheme.secondaryText)
                    Text(BudgetAmountDisplay.won.amount(limit == 0 ? spent : balance))
                        .font(.title.bold().monospacedDigit())
                        .foregroundStyle(color)
                    if let local = BudgetAmountDisplay.localAmount(limit == 0 ? spent : balance, code: currency, rate: overview.localRate) {
                        Text(local).font(.subheadline).foregroundStyle(TripPlotTheme.secondaryText)
                    }
                }
                .accessibilityElement(children: .combine)

                if limit > 0 {
                    let used = Double(spent) / Double(limit)
                    ExpenseProgressBar(fraction: used, color: color).accessibilityHidden(true)
                    budgetDetail("사용액", value: display.amount(spent))
                    budgetDetail("전체 한도", value: display.amount(limit))
                    Text("\(used.formatted(.percent.precision(.fractionLength(1)))) 사용")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(color)
                } else {
                    Text("예산 한도 미설정").font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                }
            }
        }
    }

    private func overallBudget(_ overview: BudgetOverview) -> some View {
        let plan = overview.plan
        let display = BudgetAmountDisplay.dual(code: overview.trip.travelCurrency, rate: overview.localRate)
        return TripPlotCard {
            VStack(alignment: .leading, spacing: 12) {
                heading("전체 한도 설정", icon: "slider.horizontal.3")
                Picker("전체 한도 계산 방식", selection: Binding(
                    get: { modeDraft ?? plan.mode },
                    set: { modeDraft = $0 }
                )) {
                    Text("직접 설정").tag(TripBudgetPlan.LimitMode.direct)
                    Text("카테고리 합산").tag(TripBudgetPlan.LimitMode.categories)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("expenseBudgetLimitMode")

                if plan.mode == .direct {
                    BudgetNumberInput(title: "전체 한도 입력", value: Binding(
                        get: { limitDraft ?? budgetText(plan.directLimitKRW) },
                        set: { limitDraft = $0 }
                    ), identifier: "totalExpenseBudget")
                    budgetDetail("카테고리 배정 합계", value: display.amount(plan.allocatedKRW))
                    if plan.directLimitKRW > 0 {
                        let unallocated = plan.directLimitKRW - plan.allocatedKRW
                        budgetDetail(unallocated < 0 ? "배정 초과" : "미배정 예산", value: display.amount(abs(unallocated)),
                                     color: unallocated < 0 ? TripPlotTheme.danger : TripPlotTheme.primaryText)
                    }
                } else {
                    budgetDetail("카테고리 한도 합계", value: display.amount(plan.limitKRW))
                        .accessibilityIdentifier("expenseCategoryBudgetTotal")
                }
            }
        }
    }

    private func budgetRateSection(_ overview: BudgetOverview) -> some View {
        TripPlotCard {
            VStack(alignment: .leading, spacing: 8) {
                heading("예산 기준 환율", icon: "lock")
                if let label = overview.budgetRateLabel {
                    Text(label).font(.subheadline.weight(.medium)).foregroundStyle(TripPlotTheme.primaryText)
                }
                if overview.plan.fixedRates == nil {
                    Text("기준 환율을 저장하면 자동 환율이 갱신돼도 같은 환율로 예산을 계산해요.")
                        .font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                }
                Button(overview.plan.fixedRates == nil ? "기준 환율 설정" : "기준 환율 변경") { editingRate = true }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityIdentifier("expenseBudgetRateEditor")
            }
        }
    }

    private func categoryBudget(_ category: ExpenseCategories.Option, overview: BudgetOverview) -> some View {
        let currency = overview.trip.travelCurrency
        let plan = overview.plan
        let usesLocal = currency != "KRW" && plan.localCurrencyCategories.contains(category.id)
        let display: BudgetAmountDisplay = usesLocal ? .local(code: currency, rate: overview.localRate) : .won
        let limit = plan.categoryLimits[category.id] ?? 0
        let spend = overview.budgetCategories[category.id] ?? 0
        let title = "\(category.emoji) \(category.label)"
        return TripPlotCard {
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text(title).font(.headline).fixedSize()
                        Spacer(minLength: 0)
                        if currency != "KRW" { categoryCurrencyPicker(category, currency: currency, usesLocal: usesLocal) }
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text(title).font(.headline)
                        if currency != "KRW" { categoryCurrencyPicker(category, currency: currency, usesLocal: usesLocal) }
                    }
                }
                .foregroundStyle(TripPlotTheme.primaryText)
                BudgetNumberInput(title: "한도 입력", value: Binding(
                    get: { categoryDrafts[category.id] ?? budgetText(limit) },
                    set: { categoryDrafts[category.id] = $0 }
                ), identifier: "expenseBudget-\(category.id)", accessibilityTitle: "\(category.label) 한도 입력")

                budgetDetail("사용액", value: display.amount(spend))
                if limit > 0 {
                    let over = spend > limit
                    let color = over ? TripPlotTheme.danger : accent
                    ExpenseProgressBar(fraction: Double(spend) / Double(limit), color: color).accessibilityHidden(true)
                    budgetDetail(over ? "초과 금액" : "남은 예산", value: display.amount(abs(limit - spend)), color: color)
                }
            }
        }
    }

    private func categoryCurrencyPicker(_ category: ExpenseCategories.Option, currency: String, usesLocal: Bool) -> some View {
        Picker("\(category.label) 표시 통화", selection: Binding(
            get: { displayDrafts[category.id] ?? usesLocal },
            set: { displayDrafts[category.id] = $0 }
        )) {
            Text("원화").tag(false)
            Text(currency).tag(true)
        }
        .pickerStyle(.segmented)
        .frame(width: 122)
        .accessibilityIdentifier("expenseBudgetDisplay-\(category.id)")
    }

    private func heading(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.headline)
            .foregroundStyle(accent)
            .accessibilityAddTraits(.isHeader)
    }

    private func budgetDetail(_ title: String, value: String, color: Color = TripPlotTheme.primaryText) -> some View {
        let label = Text(title).foregroundStyle(TripPlotTheme.secondaryText)
        let amount = Text(value).fontWeight(.semibold).monospacedDigit().foregroundStyle(color)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                label.fixedSize()
                Spacer(minLength: 0)
                amount.fixedSize()
            }
            VStack(alignment: .leading, spacing: 3) { label; amount }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func budgetText(_ value: Int) -> String { value > 0 ? String(value) : "" }

    private func changes(from settings: [String: Any]) -> [String: Any] {
        var values: [String: Any] = [:]
        if let modeDraft { values["budgetLimitMode"] = modeDraft.rawValue }
        if let limitDraft { values["limitKRW"] = Int(limitDraft) ?? 0 }
        if let rateDraft { values["budgetExchangeRates"] = rateDraft.storedValue }
        if !categoryDrafts.isEmpty {
            var limits = settings["categoryBudgets"] as? [String: Any] ?? [:]
            for (id, value) in categoryDrafts { limits[id] = Int(value) ?? 0 }
            values["categoryBudgets"] = limits
        }
        if !displayDrafts.isEmpty {
            var localCategories = Set(settings["budgetLocalCurrencyCategories"] as? [String] ?? [])
            for (id, useLocal) in displayDrafts {
                if useLocal { localCategories.insert(id) }
                else { localCategories.remove(id) }
            }
            values["budgetLocalCurrencyCategories"] = localCategories.sorted()
        }
        return values
    }

    private func save() {
        guard let current = store.trips.first(where: { $0.id == trip.id }) else { dismiss(); return }
        let drafts = Array(categoryDrafts.values) + [limitDraft].compactMap { $0 }
        guard drafts.allSatisfy({ $0.isEmpty || TripBudgetPlan.nonnegativeWon($0) != nil }) else {
            error = "예산 한도는 0원 이상으로 입력해주세요."
            return
        }
        let values = changes(from: rateStore.rates(for: current).settings)
        do {
            if !values.isEmpty { try store.updateBudgetSettings(tripID: trip.id, values: values) }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

private struct BudgetNumberInput: View {
    let title: String
    @Binding var value: String
    let identifier: String
    var accessibilityTitle: String? = nil
    var placeholder = "한도 없음"
    var allowsFraction = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(TripPlotTheme.slate)
                .accessibilityHidden(true)
            HStack(spacing: 4) {
                ExpenseNumberField(placeholder: placeholder, text: $value, allowsFraction: allowsFraction, style: .budget,
                                   label: "\(accessibilityTitle ?? title) (원)", identifier: identifier)
                    .frame(height: 44)
                if !value.isEmpty {
                    Button { value = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(TripPlotTheme.secondaryText)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(accessibilityTitle ?? title) 비우기")
                    .accessibilityIdentifier(identifier + "-clear")
                }
                Text("원")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TripPlotTheme.slate)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(TripPlotTheme.border).allowsHitTesting(false))
    }
}

private struct ExpenseBudgetExchangeRateEditor: View {
    @Environment(\.dismiss) private var dismiss
    let codes: [String]
    let requiredCode: String?
    let currentRates: [String: Double]
    let onSave: (BudgetExchangeRates) -> Void
    @State private var baseRates: [String: Double]
    @State private var drafts: [String: String] = [:]
    @State private var error: String?

    init(codes: [String], requiredCode: String?, fixedRates: BudgetExchangeRates?, currentRates: [String: Double],
         onSave: @escaping (BudgetExchangeRates) -> Void) {
        self.codes = codes
        self.requiredCode = requiredCode
        self.currentRates = currentRates
        self.onSave = onSave
        _baseRates = State(initialValue: fixedRates?.rates ?? currentRates)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                TripPlotCard(accent: TripPlotRootTab.budget.accent) {
                    VStack(alignment: .leading, spacing: 12) {
                        TripPlotSectionHeading(title: "외화 1단위당 원화")
                        ForEach(codes, id: \.self) { code in
                            BudgetNumberInput(
                                title: "1 \(code) =", value: Binding(
                                    get: { drafts[code] ?? baseRates[code].map(rateInputText) ?? "" },
                                    set: { drafts[code] = $0 }
                                ), identifier: "expenseBudgetFixedRate-\(code)",
                                accessibilityTitle: "\(code) 예산 기준 환율", placeholder: "환율 입력", allowsFraction: true
                            )
                        }
                        Button("현재 환율로 채우기", systemImage: "arrow.clockwise") {
                            baseRates.merge(currentRates) { _, new in new }
                            for code in currentRates.keys { drafts.removeValue(forKey: code) }
                            error = nil
                        }
                        .buttonStyle(.bordered)
                        .disabled(currentRates.isEmpty)
                        if let error { Text(error).font(.footnote).foregroundStyle(TripPlotTheme.danger) }
                        Text("예산 설정에서 저장하면 적용돼요. 기준 환율에 없는 외화는 지출에 기록된 환산 금액을 사용해요.")
                            .font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                    }
                }
                .frame(maxWidth: 560)
                .padding(TripPlotTheme.pageInset)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(TripPlotTheme.softSurface)
            .navigationTitle("예산 기준 환율")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("적용", action: save) }
            }
        }
        .interactiveDismissDisabled()
    }

    private func rateInputText(_ rate: Double) -> String {
        rate.formatted(.number.grouping(.never).precision(.significantDigits(1...10)).locale(Locale(identifier: "en_US_POSIX")))
    }

    private func save() {
        var rates = baseRates
        for (code, draft) in drafts {
            let input = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            if input.isEmpty { rates.removeValue(forKey: code) }
            else if let rate = positiveNumber(input) { rates[code] = rate }
            else { error = "\(code) 환율은 0보다 큰 숫자로 입력해주세요."; return }
        }
        if let requiredCode, rates[requiredCode] == nil {
            error = "\(requiredCode) 기준 환율을 입력해주세요."
            return
        }
        guard let fixed = BudgetExchangeRates(rates: rates, date: expenseLocalDate(Date())) else {
            error = "기준 환율을 한 개 이상 입력해주세요."
            return
        }
        onSave(fixed)
        dismiss()
    }
}

struct ExpenseCurrencySettingsView: View {
    @EnvironmentObject private var store: NativeTripStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("expenseFavoriteCurrencies") private var favorites = "USD"
    let trip: TripDocument
    @ObservedObject var rateStore: BudgetRateStore
    @State private var favoriteDraft: [String]?
    @State private var rateDrafts: [String: String] = [:]
    @State private var extraRateCodes: [String] = []
    @State private var picker: PickerPurpose?
    @State private var error: String?

    private enum PickerPurpose: String, Identifiable {
        case favorite, rate
        var id: String { rawValue }
        var title: String { self == .favorite ? "즐겨찾기 통화 추가" : "수동 환율 통화 추가" }
    }

    private var selectedFavorites: [String] { favoriteDraft ?? favoriteCodes(favorites) }

    var body: some View {
        NavigationStack {
            if let current = store.trips.first(where: { $0.id == trip.id }) {
                let rates = rateStore.rates(for: current)
                Form {
                    Section("즐겨찾기 통화") {
                        ForEach(selectedFavorites, id: \.self) { code in
                            LabeledContent(currencyName(code)) {
                                Button(role: .destructive) { favoriteDraft = selectedFavorites.filter { $0 != code } } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(TripPlotTheme.danger)
                                .accessibilityLabel("\(code) 즐겨찾기 제거")
                            }
                        }
                        Button("통화 추가", systemImage: "plus") { picker = .favorite }
                            .accessibilityIdentifier("addFavoriteExpenseCurrency")
                    }
                    Section("여행 전체 수동 환율") {
                        Text("외화 1단위당 원화 금액을 입력하세요. 값을 비우면 자동 환율을 사용해요.")
                            .font(.caption).foregroundStyle(.secondary)
                        if let date = rates.settings["exchangeRateReferenceDate"] as? String, !date.isEmpty {
                            LabeledContent("수동 환율 기준일", value: date)
                        }
                        ForEach(rateCodes(current, rates: rates), id: \.self) { code in
                            LabeledContent("\(code) · 원") {
                                ExpenseNumberField(placeholder: automaticRatePlaceholder(code), text: Binding(
                                    get: { rateDrafts[code] ?? rates.manualRate(for: code).map { String($0) } ?? "" },
                                    set: { rateDrafts[code] = $0 }
                                ), allowsFraction: true, label: "\(code) 수동 환율",
                                   identifier: "expenseManualRate-\(code)")
                            }
                        }
                        Button("환율 통화 추가", systemImage: "plus") { picker = .rate }
                    }
                    if let error { Text(error).foregroundStyle(TripPlotTheme.danger) }
                }
                .navigationTitle("통화 설정")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("저장", action: save) }
                }
                .sheet(item: $picker) { purpose in
                    BudgetCurrencyPicker(title: purpose.title, selection: "", defaultCode: current.travelCurrency,
                                         excludedCodes: purpose == .rate ? ["KRW"] : Set(selectedFavorites)) { code in
                        switch purpose {
                        case .favorite: favoriteDraft = uniqueCurrencies(selectedFavorites + [code])
                        case .rate: extraRateCodes = uniqueCurrencies(extraRateCodes + [code])
                        }
                    }
                }
            }
        }
        .tint(TripPlotRootTab.budget.accent)
        .interactiveDismissDisabled()
    }

    private func rateCodes(_ trip: TripDocument, rates: BudgetRates) -> [String] {
        let entries = rates.settings["exchangeRates"] as? [String: Any] ?? [:]
        let legacy = rates.settings["manualRates"] as? [String: Any] ?? [:]
        let used = (trip.raw["expenses"] as? [[String: Any]] ?? []).compactMap { $0["currency"] as? String }
        let codes = [trip.travelCurrency] + selectedFavorites + used + entries.keys.sorted() + legacy.keys.sorted() + extraRateCodes
        return uniqueCurrencies(codes).filter { $0 != "KRW" }
    }

    private func automaticRatePlaceholder(_ code: String) -> String {
        rateStore.snapshot?.krwPerUnit(for: code).map {
            "자동 \($0.formatted(.number.precision(.significantDigits(1...6))))"
        } ?? "자동 환율"
    }

    private func save() {
        guard let current = store.trips.first(where: { $0.id == trip.id }) else { dismiss(); return }
        let rates = rateStore.rates(for: current)
        var entries = rates.settings["exchangeRates"] as? [String: Any] ?? [:]
        for (code, draft) in rateDrafts {
            let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            var entry = entries[code] as? [String: Any] ?? [:]
            if value.isEmpty {
                entry["krwPerUnit"] = ""
            } else if let parsed = positiveNumber(value) {
                entry["krwPerUnit"] = parsed
            } else {
                error = "\(code) 환율은 0보다 큰 숫자로 입력해주세요."
                return
            }
            entries[code] = entry
        }
        do {
            if !rateDrafts.isEmpty {
                try store.updateBudgetSettings(tripID: current.id, values: [
                    "exchangeRates": entries,
                    "exchangeRateSource": "수동 환율",
                    "exchangeRateReferenceDate": expenseLocalDate(Date())
                ])
            }
            if let favoriteDraft { favorites = favoriteDraft.joined(separator: ",") }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct ExpenseStatisticsView: View {
    @EnvironmentObject private var store: NativeTripStore
    let tripID: String
    @ObservedObject var rateStore: BudgetRateStore
    @State private var export: BudgetExportFile?
    @State private var showingExporter = false
    @State private var error: String?

    var body: some View {
        if let trip = store.trips.first(where: { $0.id == tripID }) {
            let overview = BudgetOverview(trip: trip, rates: rateStore.rates(for: trip))
            ScrollView {
                VStack(spacing: 14) {
                    NavigationLink {
                        TravelExpenseComparisonView(tripID: trip.id, rateStore: rateStore)
                    } label: {
                        Label("여행 경비 비교", systemImage: "chart.bar.xaxis")
                    }
                    .buttonStyle(TripPlotPrimaryButtonStyle(accent: TripPlotRootTab.budget.accent))
                    .accessibilityIdentifier("compareTravelExpenses")
                    ExpenseStatisticsReport(overview: overview)
                }
                    .frame(maxWidth: 640)
                    .padding(TripPlotTheme.pageInset)
                    .frame(maxWidth: .infinity)
            }
            .background(TripPlotTheme.softSurface)
            .navigationTitle("지출 통계")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("PNG 저장", systemImage: "square.and.arrow.up") { exportPNG(overview) }
                    .disabled(overview.rows.isEmpty)
                    .accessibilityIdentifier("exportExpensePNG")
            }
            .fileExporter(isPresented: $showingExporter, document: export, contentType: .png,
                          defaultFilename: budgetExportName(trip.name, suffix: "지출-통계")) { result in
                if case .failure(let failure) = result { error = failure.localizedDescription }
            }
            .alert("통계 저장", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("확인") { error = nil }
            } message: { Text(error ?? "") }
        }
    }

    @MainActor private func exportPNG(_ overview: BudgetOverview) {
        let report = ExpenseStatisticsReport(overview: overview)
            .padding(24)
            .frame(width: 640)
            .background(TripPlotTheme.softSurface)
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .medium)
        let renderer = ImageRenderer(content: report)
        renderer.scale = 2
        guard let data = renderer.uiImage?.pngData() else {
            error = "통계 이미지를 만들지 못했어요."
            return
        }
        export = BudgetExportFile(data: data)
        showingExporter = true
    }
}

private struct ExpenseStatisticsReport: View {
    let overview: BudgetOverview

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TripPlotSectionHeading(title: overview.trip.name, subtitle: "지출 통계")
            BudgetSummaryCard(overview: overview)
            TripPlotCard {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("기록된 지출", value: "\(overview.rows.count)건")
                    LabeledContent("여행 중 일평균", value: money(overview.averages.daily))
                    LabeledContent("1인당", value: money(overview.averages.perPerson))
                    LabeledContent("하루 1인당", value: money(overview.averages.dailyPerPerson))
                    let convertedCount = overview.rows.count - overview.missingRates
                    LabeledContent("건당 평균", value: "₩\((overview.amount / max(1, convertedCount)).formatted())")
                    if let top = ExpenseCategories.all.max(by: { (overview.categories[$0.id] ?? 0) < (overview.categories[$1.id] ?? 0) }),
                       (overview.categories[top.id] ?? 0) > 0 {
                        LabeledContent("지출이 가장 큰 카테고리", value: top.label)
                    }
                }.font(.subheadline)
            }
            ExpenseCategoryShareCard(totals: overview.categories)
            chart("결제 수단별 지출", items: paymentItems, maximum: overview.amount)
            chart("일차별 지출", items: overview.days.map {
                (expenseDayLabel($0.id, trip: overview.trip), $0.amount, TripPlotRootTab.budget.accent)
            },
                  maximum: overview.days.map(\.amount).max() ?? 0)
        }
        .foregroundStyle(TripPlotTheme.primaryText)
    }

    private func money(_ won: Int?) -> String { won.map { "₩\($0.formatted())" } ?? "—" }

    private var paymentItems: [(label: String, amount: Int, color: Color)] {
        let colors: [ExpensePaymentMethod: Color] = [
            .cash: TripPlotTheme.teal,
            .card: Color(tripPlotHex: 0x2563EB),
            .transfer: TripPlotTheme.purpleTab
        ]
        var entries = ExpensePaymentMethod.allCases.map { method in
            (method.label, overview.payments[method.rawValue] ?? 0, colors[method] ?? TripPlotTheme.slate)
        }
        if let unassigned = overview.payments[""] {
            entries.append(("미지정", unassigned, TripPlotTheme.slate))
        }
        return entries
    }

    private func chart(_ title: String, items: [(label: String, amount: Int, color: Color)], maximum: Int) -> some View {
        TripPlotCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                if items.isEmpty { Text("아직 지출이 없어요.").font(.caption).foregroundStyle(TripPlotTheme.secondaryText) }
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(item.label, value: "₩\(item.amount.formatted())").font(.subheadline)
                        ExpenseProgressBar(fraction: Double(item.amount) / Double(max(1, maximum)),
                                           color: item.color)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
    }
}

private struct ExpenseCategoryShareCard: View {
    private struct Slice: Identifiable {
        let category: ExpenseCategories.Option
        let amount: Int
        let color: Color
        let fraction: Double
        let start: Double
        var id: String { category.id }
        var percentage: String { fraction.formatted(.percent.precision(.fractionLength(1))) }
    }

    private static let palette: [UInt] = [
        0x7C3AED, 0x2563EB, 0x0F766E, 0xC2410C, 0xDC2626, 0xBE185D, 0x0891B2,
        0x64748B, 0x4D7C0F, 0x4338CA, 0xA16207, 0x9333EA, 0x0369A1
    ]
    private let slices: [Slice]

    init(totals: [String: Int]) {
        let total = totals.values.reduce(0.0) { $0 + Double(max(0, $1)) }
        var start = 0.0
        slices = ExpenseCategories.all.enumerated().compactMap { index, category in
            guard let amount = totals[category.id], amount > 0, total > 0 else { return nil }
            let fraction = Double(amount) / total
            let slice = Slice(category: category, amount: amount,
                              color: Color(tripPlotHex: Self.palette[index % Self.palette.count]),
                              fraction: fraction, start: start)
            start += fraction
            return slice
        }
    }

    var body: some View {
        TripPlotCard {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("카테고리별 지출 비중").font(.headline).accessibilityAddTraits(.isHeader)
                    Text("원화 환산 기준").font(.caption).foregroundStyle(TripPlotTheme.secondaryText)
                }
                if slices.isEmpty {
                    Text("원화로 집계된 지출이 없어요.")
                        .font(.subheadline).foregroundStyle(TripPlotTheme.secondaryText)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 20) {
                            donut
                            legend.fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(spacing: 14) {
                            donut
                            legend
                        }
                    }
                }
            }
        }
    }

    private var donut: some View {
        ZStack {
            Circle().strokeBorder(TripPlotTheme.border, lineWidth: 14)
            ForEach(slices) { slice in
                Circle()
                    .trim(from: slice.start, to: min(1, slice.start + slice.fraction))
                    .stroke(slice.color, lineWidth: 14)
                    .rotationEffect(.degrees(-90))
                    .padding(7)
            }
            Text("\(slices.count)개").font(.headline.monospacedDigit())
        }
        .frame(width: 112, height: 112)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("카테고리별 지출 도넛 차트")
        .accessibilityValue("\(slices.count)개 카테고리")
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("expenseCategoryDonut")
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(slices) { slice in
                let amount = "₩\(slice.amount.formatted())"
                HStack(spacing: 8) {
                    Circle()
                        .fill(slice.color)
                        .frame(width: 9, height: 9)
                    Text("\(slice.category.emoji) \(slice.category.label)")
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(slice.percentage).font(.subheadline.bold().monospacedDigit())
                        Text(amount).font(.caption).foregroundStyle(TripPlotTheme.secondaryText)
                    }
                }
                .font(.subheadline)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(slice.category.label)
                .accessibilityValue("\(amount), \(slice.percentage)")
                .accessibilityIdentifier("expenseCategoryShare-\(slice.id)")
            }
        }
    }
}
