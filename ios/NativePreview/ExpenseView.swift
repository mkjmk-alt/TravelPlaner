import SwiftUI
import UIKit
import UniformTypeIdentifiers
import NativeCore

func rawString(_ value: Any?, fallback: String = "") -> String { (value as? String) ?? fallback }
func rawInt(_ value: Any?, fallback: Int = 0) -> Int { if let value = value as? NSNumber { return value.intValue }; return Int((value as? String) ?? "") ?? fallback }
func rawDouble(_ value: Any?, fallback: Double = 0) -> Double { if let value = value as? NSNumber { return value.doubleValue }; return Double((value as? String) ?? "") ?? fallback }
func positiveNumber(_ value: Any?) -> Double? {
    let number = rawDouble(value)
    return number.isFinite && number > 0 ? number : nil
}
func currencyName(_ code: String) -> String {
    Locale(identifier: "ko_KR").localizedString(forCurrencyCode: code) ?? code
}

struct ExpenseNumberField: UIViewRepresentable {
    enum Style {
        case inline, amount, budget, rounded
    }

    let placeholder: String
    @Binding var text: String
    var allowsFraction = false
    var style: Style = .inline
    var label: String?
    var identifier: String?

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
        field.adjustsFontForContentSizeCategory = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        switch style {
        case .inline:
            field.textAlignment = .right
            field.font = .preferredFont(forTextStyle: .body)
        case .amount, .budget:
            let font = UIFont.monospacedDigitSystemFont(ofSize: style == .amount ? 32 : 22, weight: .semibold)
            field.font = UIFontMetrics(forTextStyle: style == .amount ? .largeTitle : .title2).scaledFont(for: font)
        case .rounded:
            field.borderStyle = .roundedRect
            field.font = .preferredFont(forTextStyle: .subheadline)
        }
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if style == .budget {
            field.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [
                .foregroundColor: UIColor(TripPlotTheme.secondaryText)
            ])
        } else {
            field.placeholder = placeholder
        }
        field.accessibilityLabel = label ?? placeholder
        field.accessibilityIdentifier = identifier
        field.keyboardType = allowsFraction ? .decimalPad : .numberPad
        let display = ExpenseNumberInput.display(text)
        if field.text != display { field.text = display }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: ExpenseNumberField

        init(parent: ExpenseNumberField) { self.parent = parent }

        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            let caret = field.selectedTextRange.map { field.offset(from: field.beginningOfDocument, to: $0.start) }
            guard let edit = ExpenseNumberInput.edit(display: field.text ?? "", range: range, replacement: string,
                                                     allowsFraction: parent.allowsFraction,
                                                     decimalSeparator: Locale.current.decimalSeparator ?? ".",
                                                     caret: caret) else { return false }
            field.text = edit.display
            if let position = field.position(from: field.beginningOfDocument, offset: edit.caret) {
                field.selectedTextRange = field.textRange(from: position, to: position)
            }
            parent.text = edit.raw
            return false
        }
    }
}

struct RateQuote {
    let krwPerUnit: Double
    let mode: String
    var date: String? = nil
    var isStale = false

    func label(for currency: String) -> String {
        let source = mode == "manual" ? "수동 환율" : isStale ? "저장된 환율" : "자동 환율"
        let value = krwPerUnit.formatted(.number.precision(.significantDigits(1...6)))
        return "\(source) · 1 \(currency) = ₩\(value)" + (date.map { " · 기준일 \($0)" } ?? "")
    }
}

struct BudgetRates {
    let settings: [String: Any]
    let snapshot: ExchangeRateSnapshot?

    func manualRate(for code: String) -> Double? {
        let rates = settings["exchangeRates"] as? [String: Any] ?? [:]
        let override = (rates[code] as? [String: Any])?["krwPerUnit"]
            ?? (settings["manualRates"] as? [String: Any])?[code]
        return positiveNumber(override)
    }

    func quote(for code: String) -> RateQuote? {
        if code == "KRW" { return .init(krwPerUnit: 1, mode: "automatic") }
        if let rate = manualRate(for: code) {
            return .init(krwPerUnit: rate, mode: "manual", date: settings["exchangeRateReferenceDate"] as? String)
        }
        guard let snapshot, let rate = snapshot.krwPerUnit(for: code) else { return nil }
        let date = snapshot.updatedAt.formatted(.iso8601.year().month().day().dateSeparator(.dash))
        return .init(krwPerUnit: rate, mode: "automatic", date: date, isStale: snapshot.isStale)
    }

}

struct BudgetCurrencyPicker: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let selection: String
    let defaultCode: String
    var excludedCodes: Set<String> = []
    let onSelect: (String) -> Void
    @State private var query = ""

    private var codes: [String] {
        let defaults = expenseQuickCurrencies(travel: defaultCode, favorites: selection)
        let all = (defaults + CurrencyCatalog.supportedCodes.filter { !defaults.contains($0) })
            .filter { !excludedCodes.contains($0) }
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return all }
        return all.filter {
            $0.localizedCaseInsensitiveContains(search) || currencyName($0).localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationStack {
            List(codes, id: \.self) { code in
                Button {
                    onSelect(code)
                    dismiss()
                } label: {
                    HStack {
                        Text("\(currencyName(code)) (\(code))")
                        Spacer()
                        if code == defaultCode { Text("여행 기본").font(.caption).foregroundStyle(.secondary) }
                        if code == selection { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
                .foregroundStyle(.primary)
                .accessibilityAddTraits(code == selection ? .isSelected : [])
                .accessibilityIdentifier("currency-option-\(code)")
            }
            .overlay { if codes.isEmpty { Text("검색 결과가 없어요.").foregroundStyle(.secondary) } }
            .searchable(text: $query, prompt: "통화 코드 또는 이름")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
        }
        .interactiveDismissDisabled()
    }
}

final class BudgetRateStore: ObservableObject {
    @Published private(set) var snapshot: ExchangeRateSnapshot?
    @Published private(set) var loading = false

    @MainActor func reload() async {
        loading = true
        defer { if !Task.isCancelled { loading = false } }
        if let new = try? await ExchangeRateClient.shared.latestSnapshot(), !Task.isCancelled {
            snapshot = new
        }
    }

    func rates(for trip: TripDocument?) -> BudgetRates {
        .init(settings: (trip?.raw["budgetSettings"] as? [String: Any]) ?? [:], snapshot: snapshot)
    }
}
private func expenseNumberText(_ row: [String: Any], _ key: String) -> String {
    if let value = row[key] as? String { return value }
    if let value = row[key] as? NSNumber { return value.stringValue }
    return ""
}

private func nativeExpenses(_ trip: TripDocument) -> [SettlementExpense] {
    let participants = TripExpense.settlementParticipants(in: trip)
    return (trip.raw["expenses"] as? [[String: Any]] ?? []).compactMap { row in
        guard let key = expenseKey(row), let won = BudgetExchangeRates.recordedWon(for: row) else { return nil }
        let split = TripExpense.split(in: row, participants: participants)
        return SettlementExpense(id: key.token, amount: rawDouble(row["amount"]),
                                 currency: rawString(row["currency"], fallback: "KRW"), amountKRW: won,
                                 payerID: split.payerID, participantIDs: split.participantIDs,
                                 participantIdsExplicit: true)
    }
}

private func expenseSplitSummary(_ split: ExpenseSplit, participants: [SettlementParticipant]) -> String {
    let payer = participants.first { $0.id == split.payerID }?.name ?? "나"
    let names = participants.filter { split.participantIDs.contains($0.id) }.map(\.name)
    return "지출자 \(payer) · 함께 사용 \(names.joined(separator: ", "))"
}

private enum ExpenseListLayout: String {
    case standard, compact
}

struct ExpenseView: View {
    @EnvironmentObject private var store: NativeTripStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var rateStore = BudgetRateStore()
    @AppStorage("native.expenseListLayout") private var listLayout = ExpenseListLayout.standard
    @Binding var activeTrip: String
    var onGoToTrips: () -> Void = {}
    @State private var adding = false
    @State private var editing: [String: Any]?
    @State private var pendingDeletion: PendingExpenseDeletion?
    @State private var expandedSplit: ItemKey?
    @State private var settings: Settings?
    @State private var export: BudgetExportFile?
    @State private var showingExporter = false
    @State private var error: String?
    private var trip: TripDocument? { store.trips.first { $0.id == activeTrip } }
    private let accent = TripPlotRootTab.budget.accent

    private enum Settings: String, Identifiable {
        case budget, currencies
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: TripPlotTheme.sectionSpacing) {
                    TripPlotSectionHeading(title: "예산·지출", subtitle: trip?.name)
                    if let trip {
                        expenseContent(trip)
                    } else {
                        TripPlotEmptyState(title: "여행을 먼저 선택해주세요", message: "내 여행에서 여행을 선택하면 해당 여행의 지출을 기록할 수 있어요.", symbol: "suitcase", accent: accent, actionTitle: "내 여행 보기", action: onGoToTrips)
                    }
                }
                .frame(maxWidth: 660)
                .padding(TripPlotTheme.pageInset)
                .frame(maxWidth: .infinity)
            }
            .background(TripPlotTheme.background)
            .navigationTitle("예산·지출")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .task(id: trip?.id) { if trip != nil { await rateStore.reload() } }
            .onChange(of: activeTrip) { _ in
                expandedSplit = nil
                pendingDeletion = nil
            }
            .sheet(isPresented: $adding) { if let trip { ExpenseEditorView(trip: trip, rateStore: rateStore) } }
            .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                if let trip, let editing { ExpenseEditorView(trip: trip, rateStore: rateStore, expense: editing) }
            }
            .sheet(item: $settings) { selection in
                if let trip {
                    switch selection {
                    case .budget: ExpenseBudgetSettingsView(trip: trip, rateStore: rateStore)
                    case .currencies: ExpenseCurrencySettingsView(trip: trip, rateStore: rateStore)
                    }
                }
            }
            .fileExporter(isPresented: $showingExporter, document: export, contentType: .commaSeparatedText,
                          defaultFilename: budgetExportName(trip?.name ?? "", suffix: "지출")) { result in
                if case .failure(let failure) = result { error = failure.localizedDescription }
            }
            .alert("지출", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("확인") { error = nil }
            } message: { Text(error ?? "") }
            .sheet(item: $pendingDeletion) { pending in
                ExpenseDeleteSheet(title: pending.title, amount: pending.amount) {
                    try store.changeExpenses(tripID: pending.tripID, change: .delete(pending.key))
                }
            }
        }
        .tint(accent)
    }

    @ViewBuilder
    private func expenseContent(_ trip: TripDocument) -> some View {
        let rates = rateStore.rates(for: trip)
        let overview = BudgetOverview(trip: trip, rates: rates)
        BudgetSummaryCard(overview: overview)
        Button { adding = true } label: { Label("지출 추가", systemImage: "plus") }
            .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
            .accessibilityIdentifier("addExpense")

        expenseShortcuts(trip)
        expenseListHeader(overview, tripID: trip.id)

        if overview.rows.isEmpty {
            TripPlotEmptyState(title: "아직 지출이 없어요", message: "지출을 추가하면 일차별로 모아볼 수 있어요.", symbol: "creditcard", accent: accent, actionTitle: "첫 지출 추가") { adding = true }
        } else {
            expenseGroups(overview, trip: trip)
        }
    }

    @ViewBuilder
    private func expenseShortcuts(_ trip: TripDocument) -> some View {
        let shortcuts = HStack(spacing: 6) {
            Button { settings = .budget } label: { actionLabel("예산 설정", icon: "gauge.with.dots.needle.33percent") }
                .accessibilityIdentifier("expenseBudgetSettings")
            Button { settings = .currencies } label: { actionLabel("통화 설정", icon: "arrow.left.arrow.right") }
                .accessibilityIdentifier("expenseCurrencySettings")
            NavigationLink {
                ExpenseStatisticsView(tripID: trip.id, rateStore: rateStore)
                    .toolbar(.visible, for: .navigationBar)
            } label: { actionLabel("지출 통계", icon: "chart.bar.xaxis") }
                .accessibilityIdentifier("expenseStatistics")
            NavigationLink {
                SettlementView(tripID: trip.id, rateStore: rateStore)
                    .toolbar(.visible, for: .navigationBar)
            } label: { actionLabel("함께 정산", icon: "person.2") }
                .accessibilityIdentifier("openSettlement")
        }
        .buttonStyle(.plain)

        if dynamicTypeSize.isAccessibilitySize {
            ScrollView(.horizontal) { shortcuts.fixedSize(horizontal: true, vertical: false) }
        } else {
            shortcuts
        }
    }

    private func expenseListHeader(_ overview: BudgetOverview, tripID: String) -> some View {
        let title = Text("지출 내역").font(.headline).accessibilityAddTraits(.isHeader)
        let layout = Picker("지출 목록 보기", selection: $listLayout) {
            Text("기본").tag(ExpenseListLayout.standard)
            Text("압축").tag(ExpenseListLayout.compact)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("expenseListLayout")
        let actions = expenseListActions(overview, tripID: tripID)

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title
                Spacer(minLength: 2)
                layout.frame(width: 112)
                actions
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    title
                    Spacer()
                    actions
                }
                layout
            }
        }
    }

    private func expenseListActions(_ overview: BudgetOverview, tripID: String) -> some View {
        HStack(spacing: 6) {
            if store.canUndoExpenseChange(tripID: tripID) {
                Button {
                    do { try store.undoExpenseChange(tripID: tripID) }
                    catch { self.error = error.localizedDescription }
                } label: { Label("실행 취소", systemImage: "arrow.uturn.backward") }
                    .accessibilityIdentifier("undoExpense")
            }
            Button {
                export = BudgetExportFile(data: overview.csv())
                showingExporter = true
            } label: { Label("CSV", systemImage: "square.and.arrow.up") }
                .accessibilityIdentifier("exportExpenseCSV")
        }
        .fixedSize()
        .font(.subheadline)
        .buttonStyle(.bordered)
    }

    private func actionLabel(_ title: String, icon: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .accessibilityHidden(true)
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 52)
        .foregroundStyle(accent)
        .background(TripPlotRootTab.budget.selectedSurface, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }

    private func expenseGroups(_ overview: BudgetOverview, trip: TripDocument) -> some View {
        let participants = TripExpense.settlementParticipants(in: trip)
        return ForEach(overview.days) { day in
            VStack(alignment: .leading, spacing: 9) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(expenseDayLabel(day.id, trip: trip)).font(.headline)
                        Spacer()
                        Text("소계 ₩\(day.amount.formatted())").font(.subheadline.weight(.semibold))
                    }
                    VStack(alignment: .leading) {
                        Text(expenseDayLabel(day.id, trip: trip)).font(.headline)
                        Text("소계 ₩\(day.amount.formatted())").font(.subheadline.weight(.semibold))
                    }
                }.accessibilityAddTraits(.isHeader)
                Text(day.currencies.map { expenseMoney($0.original, currency: $0.id) }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(TripPlotTheme.secondaryText)

                if day.id == 0 && day.rows.contains(where: { TripExpense.preparationLabel($0.raw) != nil }) {
                    let groups = Dictionary(grouping: day.rows) { TripExpense.preparationLabel($0.raw) }
                    let labels = TripExpense.preparationLabels(in: trip).map(Optional.some) + [nil]
                    ForEach(labels, id: \.self) { label in
                        if let rows = groups[label] {
                            VStack(alignment: .leading, spacing: 7) {
                                LabeledContent(label ?? "기타 준비 지출", value: "소계 ₩\(BudgetOverview.total(rows).formatted())")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(accent)
                                    .accessibilityElement(children: .combine)
                                    .accessibilityAddTraits(.isHeader)
                                expenseEntries(rows, tripID: trip.id, participants: participants)
                            }
                            .padding(.top, 4)
                        }
                    }
                } else {
                    expenseEntries(day.rows, tripID: trip.id, participants: participants)
                }
            }
            .padding(.vertical, listLayout == .compact ? 1 : 4)
        }
    }

    @ViewBuilder
    private func expenseEntries(_ rows: [BudgetExpense], tripID: String, participants: [SettlementParticipant]) -> some View {
        if listLayout == .compact {
            TripPlotCard(padding: 0) {
                VStack(spacing: 0) {
                    expenseRows(rows, tripID: tripID, participants: participants)
                }
            }
        } else {
            expenseRows(rows, tripID: tripID, participants: participants)
        }
    }

    private func expenseRows(_ rows: [BudgetExpense], tripID: String, participants: [SettlementParticipant]) -> some View {
        ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
            let key = expenseKey(row.raw)
            let isExpanded = key != nil && expandedSplit == key
            if listLayout == .compact && index > 0 {
                Divider().padding(.horizontal, 12)
            }
            ExpenseListRow(
                row: row, participants: participants, layout: listLayout, splitExpanded: isExpanded,
                canMoveUp: index > 0, canMoveDown: index < rows.count - 1
            ) {
                editing = row.raw
            } onDelete: {
                if let key {
                    pendingDeletion = PendingExpenseDeletion(tripID: tripID, key: key, title: expenseTitle(row.raw),
                                                             amount: expenseMoney(row.original, currency: row.currency))
                }
            } onMove: { offset in
                if let key { change(.move(key, offset: offset), tripID: tripID) }
            } onToggleSplit: {
                expandedSplit = isExpanded ? nil : key
            } onChangeSplit: { action in
                if let key { change(.updateSplit(key, action), tripID: tripID) }
            }
        }
    }

    private func change(_ change: ExpenseChange, tripID: String) {
        do { try store.changeExpenses(tripID: tripID, change: change) }
        catch { self.error = error.localizedDescription }
    }
}

private struct ExpenseListRow: View {
    let row: BudgetExpense
    let participants: [SettlementParticipant]
    let layout: ExpenseListLayout
    let splitExpanded: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onMove: (Int) -> Void
    let onToggleSplit: () -> Void
    let onChangeSplit: (ExpenseSplitAction) -> Void

    var body: some View {
        let split = TripExpense.split(in: row.raw, participants: participants)
        let key = expenseKey(row.raw)
        if layout == .compact {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 0) {
                    compactDetails(split, editable: key != nil)
                    if let key {
                        splitToggle(split, key: key)
                        expenseMenu
                    }
                }
                if key != nil && splitExpanded { splitPanel(split) }
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 9)
        } else {
            TripPlotCard(padding: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 10) {
                        expenseDetails(editable: key != nil)
                        if key != nil { expenseMenu }
                    }
                    Divider()
                    if let key {
                        splitToggle(split, key: key)
                        if splitExpanded { splitPanel(split) }
                    } else {
                        Text(expenseSplitSummary(split, participants: participants))
                            .font(.caption).foregroundStyle(TripPlotTheme.slate)
                    }
                }
            }
        }
    }

    private func splitToggle(_ split: ExpenseSplit, key: ItemKey) -> some View {
        let summary = expenseSplitSummary(split, participants: participants)
        return Button(action: onToggleSplit) {
            if layout == .compact {
                Image(systemName: splitExpanded ? "person.2.fill" : "person.2")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TripPlotRootTab.budget.accent)
                    .frame(width: 44, height: 44)
                    .background {
                        if splitExpanded {
                            RoundedRectangle(cornerRadius: 9).fill(TripPlotRootTab.budget.selectedSurface)
                        }
                    }
                    .contentShape(Rectangle())
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "person.2").foregroundStyle(TripPlotRootTab.budget.accent)
                    Text(summary).foregroundStyle(TripPlotTheme.slate)
                    Spacer(minLength: 4)
                    Image(systemName: splitExpanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(TripPlotRootTab.budget.accent)
                }
                .font(.caption.weight(.semibold))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(summary)
        .accessibilityHint(splitExpanded ? "정산 인원 접기" : "결제자와 함께 사용한 사람 선택")
        .accessibilityAddTraits(splitExpanded ? .isSelected : [])
        .accessibilityIdentifier("expenseSplitExpand-\(key.token)")
    }

    private func splitPanel(_ split: ExpenseSplit) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ExpenseSplitControls(participants: participants, split: split, amountKRW: row.won,
                                 onChange: onChangeSplit)
        }
        .padding(10)
        .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func compactDetails(_ split: ExpenseSplit, editable: Bool) -> some View {
        let category = ExpenseCategories.option(for: rawString(row.raw["category"]))
        let time = rawString(row.raw["time"])
        let payer = participants.first { $0.id == split.payerID }?.name ?? "나"
        let metadata = [time, "\(payer) 결제", "\(split.participantIDs.count)명"].filter { !$0.isEmpty }.joined(separator: " · ")
        let title = VStack(alignment: .leading, spacing: 3) {
            Text(expenseTitle(row.raw))
                .font(.subheadline.bold())
                .foregroundStyle(TripPlotTheme.primaryText)
                .lineLimit(1)
            Text(metadata)
                .font(.caption2)
                .foregroundStyle(TripPlotTheme.slate)
                .lineLimit(1)
        }
        let money = VStack(alignment: .trailing, spacing: 2) {
            Text(expenseMoney(row.original, currency: row.currency))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(TripPlotTheme.primaryText)
            if row.currency != "KRW" || row.won == nil {
                Text(row.won.map { "₩\($0.formatted())" } ?? "환율 확인 필요")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(TripPlotTheme.secondaryText)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        return Button(action: onEdit) {
            HStack(spacing: 7) {
                Text(category.emoji).font(.subheadline).accessibilityHidden(true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 7) {
                        title.frame(minWidth: 68, maxWidth: .infinity, alignment: .leading)
                        money
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        title
                        money
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!editable)
    }

    private func expenseDetails(editable: Bool) -> some View {
        let category = ExpenseCategories.option(for: rawString(row.raw["category"]))
        let payment = ExpensePaymentMethod(rawValue: rawString(row.raw["paymentMethod"]))
        let memo = rawString(row.raw["memo"])
        let time = rawString(row.raw["time"])
        return Button(action: onEdit) {
            HStack(alignment: .top, spacing: 10) {
                Text(category.emoji).font(.title3).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    if !time.isEmpty { Label(time, systemImage: "clock").font(.caption) }
                    Text(expenseTitle(row.raw)).font(.subheadline.bold()).foregroundStyle(TripPlotTheme.primaryText)
                    Text("\(category.label) · \(payment?.label ?? "결제 수단 미지정")").font(.caption)
                    if !memo.isEmpty, memo != expenseTitle(row.raw) { Text(memo).font(.caption).lineLimit(3) }
                    Text(expenseMoney(row.original, currency: row.currency)).font(.subheadline.weight(.semibold))
                    if row.currency != "KRW" || row.won == nil {
                        Text(row.won.map { "원화 환산 ₩\($0.formatted())" } ?? "환율 확인 필요")
                            .font(.caption.weight(.semibold))
                    }
                }
                .foregroundStyle(TripPlotTheme.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!editable)
    }

    private var expenseMenu: some View {
        Menu {
            Button("수정", systemImage: "pencil", action: onEdit)
            Button("위로 이동", systemImage: "arrow.up") { onMove(-1) }.disabled(!canMoveUp)
            Button("아래로 이동", systemImage: "arrow.down") { onMove(1) }.disabled(!canMoveDown)
            Button("삭제", systemImage: "trash", role: .destructive, action: onDelete)
        } label: {
            Image(systemName: "ellipsis.circle").font(layout == .compact ? .subheadline : .title3)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("지출 관리")
    }
}

private struct PendingExpenseDeletion: Identifiable {
    let tripID: String
    let key: ItemKey
    let title: String
    let amount: String
    var id: ItemKey { key }
}

private struct ExpenseDeleteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var error: String?
    let title: String
    let amount: String
    let onDelete: () throws -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Label("이 지출을 삭제할까요?", systemImage: "trash")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(amount).font(.subheadline.monospacedDigit()).foregroundStyle(TripPlotTheme.slate)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityElement(children: .combine)

                Text("삭제하면 정산과 현금 지갑 잔액에 반영돼요.")
                    .font(.footnote)
                    .foregroundStyle(TripPlotTheme.secondaryText)
                if let error {
                    Text(error).font(.footnote).foregroundStyle(TripPlotTheme.danger)
                }
            }
            .padding(.horizontal, TripPlotTheme.pageInset)
            .padding(.top, 20)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 10) {
                Button("취소", role: .cancel) { dismiss() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TripPlotTheme.primaryText)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: TripPlotTheme.controlRadius))
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("expenseDeleteCancel")
                Button("지출 삭제", role: .destructive, action: confirmDelete)
                    .buttonStyle(TripPlotPrimaryButtonStyle(accent: TripPlotTheme.danger))
                    .accessibilityIdentifier("expenseDeleteConfirm")
            }
            .padding(.horizontal, TripPlotTheme.pageInset)
            .padding(.vertical, 8)
            .background(TripPlotTheme.surface)
        }
        .background(TripPlotTheme.surface)
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(238), .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled()
    }

    private func confirmDelete() {
        do {
            try onDelete()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct ExpenseSplitControls: View {
    let participants: [SettlementParticipant]
    let split: ExpenseSplit
    let amountKRW: Int?
    let onChange: (ExpenseSplitAction) -> Void

    private let joinedColor = TripPlotRootTab.budget.accent
    private let columnWidth: CGFloat = 48

    var body: some View {
        let shares = amountKRW.map(split.shares(amountKRW:)) ?? [:]
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text("정산 참여자").frame(maxWidth: .infinity, alignment: .leading)
                Text("결제").frame(width: columnWidth)
                Text("함께").frame(width: columnWidth)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(TripPlotTheme.secondaryText)
            .accessibilityHidden(true)

            ForEach(participants) { person in
                let paid = split.payerID == person.id
                let joined = split.participantIDs.contains(person.id)
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(person.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(TripPlotTheme.primaryText)
                        if let amount = shares[person.id] {
                            Text("₩\(amount.formatted()) 부담")
                                .font(.caption).foregroundStyle(TripPlotTheme.secondaryText)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    choiceButton("결제", person: person, selected: paid, color: TripPlotTheme.primaryText,
                                 id: "expenseSplitPayer-\(person.id)") {
                        onChange(.selectPayer(person.id))
                    }

                    choiceButton("함께", person: person, selected: joined, color: joinedColor,
                                 id: "expenseSplitShare-\(person.id)") {
                        onChange(.toggleParticipant(person.id))
                    }
                    .disabled(joined && split.participantIDs.count == 1)
                    .accessibilityHint(joined && split.participantIDs.count == 1 ? "부담할 사람은 한 명 이상 선택해야 해요." : "")
                }
            }
        }
    }

    private func choiceButton(_ role: String, person: SettlementParticipant, selected: Bool, color: Color, id: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 23, weight: .medium))
                .foregroundStyle(selected ? color : TripPlotTheme.secondaryText)
                .frame(width: columnWidth, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(person.name) \(role)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

struct ExpenseEditorView: View {
    @EnvironmentObject private var store: NativeTripStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let tripID: String
    let expense: [String: Any]?
    @ObservedObject var rateStore: BudgetRateStore
    @AppStorage("expenseFavoriteCurrencies") private var favorites = "USD"
    private enum DateTimePicker: String, Identifiable {
        case day, time
        var id: String { rawValue }
    }

    @State private var dateTimePicker: DateTimePicker?
    @State private var title: String
    @FocusState private var titleFocused: Bool
    @State private var day: Int
    @State private var preparationLabel: String?
    @State private var time: Date
    @State private var recordsTime: Bool
    @State private var participantName = ""
    @State private var amount: String
    @State private var manualWon = ""
    @State private var currency: String
    @State private var additionalCurrencies: [String]
    @State private var paymentMethod: String
    @State private var category: String
    @State private var memo: String
    @State private var split: ExpenseSplit
    @State private var manualRate = ""
    @State private var showingCurrencies = false
    @State private var showingParticipants = false
    @State private var saving = false
    @State private var error: String?
    private let accent = TripPlotRootTab.budget.accent
    private let tintSurface = TripPlotRootTab.budget.selectedSurface

    init(trip: TripDocument, rateStore: BudgetRateStore, expense: [String: Any]? = nil) {
        self.tripID = trip.id
        self.expense = expense
        self.rateStore = rateStore
        let storedTime = rawString(expense?["time"])
        _title = State(initialValue: expense.map(expenseTitle) ?? "")
        _day = State(initialValue: expense.map(TripExpense.day) ?? todayExpenseDay(trip))
        _preparationLabel = State(initialValue: expense.flatMap(TripExpense.preparationLabel))
        _time = State(initialValue: expenseTimeDate(storedTime) ?? Date())
        _recordsTime = State(initialValue: expense == nil || expenseTimeDate(storedTime) != nil)
        _amount = State(initialValue: expense.map { expenseNumberText($0, "amount") } ?? "")
        let initialCurrency = expense.map { CurrencyCatalog.normalizedCode($0["currency"] as? String) ?? "KRW" } ?? trip.travelCurrency
        _currency = State(initialValue: initialCurrency)
        _additionalCurrencies = State(initialValue: expense == nil ? [] : [initialCurrency])
        _paymentMethod = State(initialValue: expense.map { rawString($0["paymentMethod"]) } ?? ExpensePaymentMethod.card.rawValue)
        _category = State(initialValue: ExpenseCategories.normalize(rawString(expense?["category"])))
        _memo = State(initialValue: expense.map { rawString($0["memo"]) } ?? "")
        _split = State(initialValue: TripExpense.split(in: expense ?? [:], participants: TripExpense.settlementParticipants(in: trip)))
    }

    private var trip: TripDocument? { store.trips.first { $0.id == tripID } }
    private var participants: [SettlementParticipant] {
        trip.map(TripExpense.settlementParticipants) ?? [SettlementParticipant(id: "self", name: "나")]
    }
    private var draftSplit: ExpenseSplit {
        ExpenseSettlement.normalizeSplit(payerID: split.payerID, participantIDs: split.participantIDs,
                                         explicit: true, participants: participants)
    }
    private var categoryOptions: [ExpenseCategories.Option] {
        let original = ExpenseCategories.option(for: rawString(expense?["category"]))
        let options = ExpenseCategories.all
        return options.contains(where: { $0.id == original.id }) ? options : options + [original]
    }
    private var quote: RateQuote? { rateStore.rates(for: trip).quote(for: currency) }

    private var conversion: ExpenseConversion? {
        guard let amount = positiveNumber(amount) else { return nil }
        return ExpenseConversion.resolve(amount: amount, currency: currency, original: expense,
                                         manualWon: manualWon, manualRate: manualRate,
                                         quote: quote?.krwPerUnit, quoteDate: quote?.date)
    }

    private var amountKRW: Int? { conversion?.won }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    descriptionCard
                    amountCard
                    detailsCard
                    sharingCard
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, TripPlotTheme.pageInset)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { saveBar }
            .background(TripPlotTheme.softSurface)
            .tint(accent)
            .navigationTitle(expense == nil ? "지출 추가" : "지출 수정")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showingCurrencies) {
                BudgetCurrencyPicker(title: "통화 추가", selection: currency, defaultCode: trip?.travelCurrency ?? "USD") { code in
                    if !quickCurrencyCodes.contains(code) { additionalCurrencies.append(code) }
                    selectCurrency(code)
                }
            }
            .sheet(item: $dateTimePicker) { selection in
                switch selection {
                case .day:
                    if let trip {
                        ExpenseDayPicker(trip: trip, selection: $day, preparationLabel: $preparationLabel)
                    }
                case .time:
                    ExpenseTimePicker(initialTime: time) { selection in
                        recordsTime = selection != nil
                        if let selection { time = selection }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
            }
        }
        .interactiveDismissDisabled()
    }

    private var descriptionCard: some View {
        TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 10) {
                cardHeading("지출 기록", icon: "receipt")
                TextField("지출 제목", text: $title, prompt: Text("예: 저녁 식사, 택시비"))
                    .textFieldStyle(.roundedBorder)
                    .focused($titleFocused)
                    .submitLabel(.done)
                    .onSubmit { titleFocused = false }
                    .accessibilityIdentifier("expenseTitle")
                if let trip {
                    dateTimeFields(trip)
                }
            }
        }
    }

    private func dateTimeFields(_ trip: TripDocument) -> some View {
        let preparation = day == 0 ? preparationLabel.map { "여행 전 · \($0)" } : nil
        let date = preparation ?? expenseReadableDate(day, trip: trip)
        let timeValue = recordsTime ? expenseTimeString(time) : "시간 없음"
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))

        return layout {
            TripPlotPickerField(title: "지출 날짜", value: date, symbol: "calendar", theme: .budget, centered: true) {
                titleFocused = false
                dateTimePicker = .day
            }
            .accessibilityIdentifier("expenseDay")
            TripPlotPickerField(title: "소비 시간", value: timeValue, symbol: "clock", theme: .budget, centered: true) {
                titleFocused = false
                dateTimePicker = .time
            }
            .accessibilityIdentifier("expenseTime")
        }
    }

    private func selectCurrency(_ code: String) {
        guard code != currency else { return }
        currency = code
        manualRate = ""
        manualWon = ""
    }

    private var amountCard: some View {
        TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 12) {
                cardHeading("금액·통화", icon: "creditcard")
                expenseAmountEntry
                expenseCurrencyRow
                VStack(alignment: .leading, spacing: 5) {
                    Text("결제 수단").font(.caption.weight(.semibold)).foregroundStyle(TripPlotTheme.secondaryText)
                    Picker("결제 수단", selection: $paymentMethod) {
                        if let expense, rawString(expense["paymentMethod"]).isEmpty {
                            Text("미지정").tag("")
                        }
                        ForEach(ExpensePaymentMethod.allCases) { option in Text(option.label).tag(option.rawValue) }
                        if let original = expense?["paymentMethod"] as? String, !original.isEmpty,
                           ExpensePaymentMethod(rawValue: original) == nil {
                            Text("기존 결제 수단").tag(original)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("expensePaymentMethod")
                }
                VStack(alignment: .leading, spacing: 5) {
                    LabeledContent {
                        Text(amountKRW.map { "₩\($0.formatted())" } ?? "—")
                            .font(.headline.monospacedDigit()).foregroundStyle(accent)
                    } label: {
                        Text("원화 환산").font(.subheadline.weight(.semibold)).foregroundStyle(TripPlotTheme.primaryText)
                    }
                    .accessibilityIdentifier("expenseAmountKRW")
                    Text(rateDescription).font(.caption).foregroundStyle(TripPlotTheme.slate)
                }
                .padding(10)
                .background(tintSurface, in: RoundedRectangle(cornerRadius: 10))
                if currency != "KRW" {
                    DisclosureGroup("직접 환산 (선택)") {
                        VStack(spacing: 8) {
                            ExpenseNumberField(placeholder: "환율 (원/1단위)", text: $manualRate, allowsFraction: true, style: .rounded)
                            ExpenseNumberField(placeholder: "원화 금액", text: $manualWon, style: .rounded)
                        }
                        .padding(.top, 7)
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    private var quickCurrencyCodes: [String] {
        expenseQuickCurrencies(travel: trip?.travelCurrency ?? currency, favorites: favorites,
                               additional: additionalCurrencies + [currency])
    }

    private var expenseCurrencyRow: some View {
        HStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(quickCurrencyCodes, id: \.self) { code in
                            Button { selectCurrency(code) } label: {
                                Text(code)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(code == currency ? accent : TripPlotTheme.slate)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(code == currency ? tintSurface : TripPlotTheme.softSurface, in: Capsule())
                                    .overlay(Capsule().strokeBorder(code == currency ? accent.opacity(0.35) : TripPlotTheme.border))
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(currencyName(code)) (\(code))")
                            .accessibilityAddTraits(code == currency ? .isSelected : [])
                            .accessibilityIdentifier("expenseQuickCurrency-\(code)")
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .onAppear { proxy.scrollTo(currency) }
                .onChange(of: currency) { code in proxy.scrollTo(code) }
            }
            Button {
                titleFocused = false
                showingCurrencies = true
            } label: {
                Label("통화 추가", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("expenseAddCurrency")
        }
    }

    private var expenseAmountEntry: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("원래 금액")
                .font(.caption.weight(.semibold))
                .foregroundStyle(TripPlotTheme.slate)
            HStack(spacing: 6) {
                ExpenseNumberField(placeholder: "0", text: $amount, allowsFraction: true,
                                   style: .amount, label: "원래 금액", identifier: "expenseAmount")
                    .frame(minHeight: 44)
                if !amount.isEmpty {
                    Button {
                        amount = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(TripPlotTheme.secondaryText)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("금액 지우기")
                    .accessibilityIdentifier("expenseAmountClear")
                }
            }
        }
        .padding(12)
        .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(TripPlotTheme.border))
    }

    private var rateDescription: String {
        if !manualWon.isEmpty { return "직접 입력한 원화 금액" }
        if !manualRate.isEmpty { return "직접 입력한 환율" }
        if conversion?.preservesOriginal == true { return amountKRW == nil ? "원화 환산액 미기록" : "저장된 원화 환산 금액" }
        if let quote { return quote.label(for: currency) }
        return rateStore.loading ? "환율을 불러오는 중…" : "환율 없이 원래 금액으로 저장할 수 있어요."
    }

    private var detailsCard: some View {
        TripPlotCard {
            VStack(alignment: .leading, spacing: 10) {
                cardHeading("지출 내용", icon: "text.alignleft")
                Text("카테고리").font(.caption.weight(.semibold)).foregroundStyle(TripPlotTheme.secondaryText)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 7)], alignment: .leading, spacing: 7) {
                    ForEach(categoryOptions) { option in
                        let selected = category == option.id
                        Button { category = option.id } label: {
                            Text("\(option.emoji) \(option.label)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? accent : TripPlotTheme.slate)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 5)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(selected ? tintSurface : TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? accent : TripPlotTheme.border))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.label)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                Text("메모 (선택)").font(.caption.weight(.semibold)).foregroundStyle(TripPlotTheme.secondaryText)
                TextField("예: 공항에서 숙소까지 택시", text: $memo, axis: .vertical)
                    .font(.subheadline)
                    .lineLimit(1...4)
                    .padding(10)
                    .frame(minHeight: 44)
                    .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var sharingCard: some View {
        TripPlotCard {
            VStack(alignment: .leading, spacing: 10) {
                cardHeading("함께 정산", icon: "person.2")
                HStack {
                    TextField("정산 참여자 이름", text: $participantName)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.done)
                        .onSubmit(addParticipant)
                        .accessibilityIdentifier("expenseParticipantName")
                    Button("추가", action: addParticipant)
                        .buttonStyle(.bordered)
                        .disabled(participantName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("expenseAddParticipant")
                }
                Divider()
                DisclosureGroup(isExpanded: $showingParticipants) {
                    ExpenseSplitControls(participants: participants, split: draftSplit, amountKRW: amountKRW) { action in
                        split = draftSplit.applying(action)
                    }
                    .padding(.top, 8)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("결제·함께 선택").font(.subheadline.weight(.semibold))
                        Text(expenseSplitSummary(draftSplit, participants: participants))
                            .font(.caption).foregroundStyle(TripPlotTheme.secondaryText).lineLimit(2)
                    }
                    .frame(minHeight: 44, alignment: .leading)
                }
            }
        }
    }

    private var saveBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(TripPlotTheme.danger)
            }
            Button(action: save) {
                Label(expense == nil ? "지출 저장" : "변경사항 저장", systemImage: "checkmark.circle")
            }
            .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
            .disabled(saving)
            .accessibilityIdentifier("saveExpense")
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, TripPlotTheme.pageInset)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(TripPlotTheme.surface)
    }

    private func cardHeading(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.headline).foregroundStyle(accent).accessibilityAddTraits(.isHeader)
    }

    private func addParticipant() {
        guard let trip else { return }
        let name = participantName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let id: String
        if let existing = participants.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            id = existing.id
        } else {
            id = "person-\(UUID().uuidString)"
            var rows = trip.raw["settlementParticipants"] as? [[String: Any]] ?? [["id": "self", "name": "나"]]
            rows.append(["id": id, "name": name])
            do { try store.updateParticipants(tripID: tripID, participants: rows) }
            catch { self.error = error.localizedDescription; return }
        }
        if !split.participantIDs.contains(id) { split = split.applying(.toggleParticipant(id)) }
        participantName = ""
        showingParticipants = true
        error = nil
    }

    private func save() {
        let description = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !description.isEmpty else { error = "지출 제목을 입력해주세요."; return }
        if ExpensePaymentMethod(rawValue: paymentMethod) == nil,
           expense == nil || paymentMethod != rawString(expense?["paymentMethod"]) {
            error = "결제 수단을 선택해주세요."
            return
        }
        guard let trip, let numericAmount = positiveNumber(amount), let conversion else { error = "원래 금액과 KRW 환산 금액을 확인해주세요."; return }
        saving = true
        var fields: [String: Any] = [
            "desc": String(description.prefix(120)), "day": day, "time": recordsTime ? expenseTimeString(time) : "",
            "amount": numericAmount, "currency": currency, "category": category,
            "memo": memo.trimmingCharacters(in: .whitespacesAndNewlines),
            "updatedAt": Date().timeIntervalSince1970 * 1000
        ]
        if day == 0, let preparationLabel {
            fields["preTripExpenseLabel"] = preparationLabel
        } else if expense?["preTripExpenseLabel"] != nil {
            fields["preTripExpenseLabel"] = NSNull()
        }
        fields.merge(draftSplit.storedFields) { _, new in new }
        if !paymentMethod.isEmpty { fields["paymentMethod"] = paymentMethod }
        fields.merge(conversion.fields) { _, new in new }
        let key = expense.flatMap(expenseKey) ?? .string(UUID().uuidString)
        do {
            try store.changeExpenses(tripID: trip.id, change: .upsert(key, fields: fields, insertIfMissing: expense == nil))
            dismiss()
        } catch {
            self.error = error.localizedDescription
            saving = false
        }
    }
}

private func expenseReadableDate(_ day: Int, trip: TripDocument, full: Bool = false) -> String {
    guard day > 0 else { return "여행 전 준비" }
    guard let date = expenseCalendarDate(day, trip: trip) else { return "\(day)일차" }
    var style = Date.FormatStyle().month(.defaultDigits).day(.defaultDigits).weekday(.abbreviated)
    if full { style = style.year() }
    style.locale = Locale(identifier: "ko_KR")
    style.timeZone = TripDate.calendar.timeZone
    return date.formatted(style)
}

private struct ExpenseDayPicker: View {
    @EnvironmentObject private var store: NativeTripStore
    @Environment(\.dismiss) private var dismiss
    let trip: TripDocument
    @Binding var selection: Int
    @Binding var preparationLabel: String?
    @State private var addingLabel = false
    @State private var labelDraft = ""
    @State private var labelError: String?
    @FocusState private var labelFocused: Bool

    private var labels: [String] {
        TripExpense.preparationLabels(in: store.trips.first(where: { $0.id == trip.id }) ?? trip)
    }

    private var days: [Int] {
        let allDays = Array(1...trip.dayCount)
        return selection > trip.dayCount ? allDays + [selection] : allDays
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section("여행 전 지출") {
                        choice("여행 전 준비", identifier: "expenseDayOption-0", isSelected: selection == 0 && preparationLabel == nil) {
                            choose(day: 0)
                        }
                        preparationChoices
                        if addingLabel {
                            TextField("예: 여행자 보험", text: $labelDraft)
                                .focused($labelFocused)
                                .submitLabel(.done)
                                .onSubmit(addLabel)
                                .task { labelFocused = true }
                                .accessibilityIdentifier("expensePreparationLabelName")
                            HStack {
                                Button("취소", role: .cancel) {
                                    labelFocused = false
                                    addingLabel = false
                                    labelDraft = ""
                                    labelError = nil
                                }
                                Spacer()
                                Button("추가", action: addLabel)
                                    .fontWeight(.semibold)
                                    .disabled(labelDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                            .buttonStyle(.borderless)
                        } else {
                            Button("항목 추가", systemImage: "plus.circle") {
                                labelError = nil
                                addingLabel = true
                            }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("expenseAddPreparationLabel")
                            .listRowBackground(TripPlotTheme.surface)
                        }
                        if let labelError {
                            Text(labelError).font(.footnote).foregroundStyle(TripPlotTheme.danger)
                        }
                    }
                    Section("여행 날짜") {
                        ForEach(days, id: \.self) { day in
                            choice(expenseReadableDate(day, trip: trip, full: true),
                                   subtitle: expenseCalendarDate(day, trip: trip) == nil ? nil : "\(day)일차",
                                   identifier: "expenseDayOption-\(day)", accessibilityTitle: expenseDayLabel(day, trip: trip),
                                   isSelected: day == selection) {
                                choose(day: day)
                            }
                            .id(day)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(TripPlotTheme.softSurface)
                .onAppear { if selection > 1 { proxy.scrollTo(selection, anchor: .bottom) } }
            }
            .navigationTitle("지출 날짜")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
            }
        }
        .tint(TripPlotRootTab.budget.accent)
        .presentationDetents([.fraction(0.68), .large])
        .interactiveDismissDisabled()
    }

    private var preparationChoices: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(labels, id: \.self) { label in
                        let isSelected = selection == 0 && preparationLabel == label
                        Button { choose(day: 0, label: label) } label: {
                            Text(label)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isSelected ? TripPlotRootTab.budget.accent : TripPlotTheme.primaryText)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(isSelected ? TripPlotRootTab.budget.selectedSurface : TripPlotTheme.softSurface, in: Capsule())
                                .overlay(Capsule().strokeBorder(isSelected ? TripPlotRootTab.budget.accent : TripPlotTheme.border))
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityIdentifier("expensePreparationOption-\(label)")
                        .id(label)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("expensePreparationLabels")
            .onAppear {
                if selection == 0, let preparationLabel { proxy.scrollTo(preparationLabel) }
            }
        }
        .listRowBackground(TripPlotTheme.surface)
    }

    private func choice(_ title: String, subtitle: String? = nil, identifier: String,
                        accessibilityTitle: String? = nil, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.body.weight(.semibold))
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(TripPlotTheme.secondaryText) }
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint).accessibilityHidden(true)
                }
            }
            .foregroundStyle(isSelected ? TripPlotRootTab.budget.accent : TripPlotTheme.primaryText)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityTitle ?? title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
        .listRowBackground(isSelected ? TripPlotRootTab.budget.selectedSurface : TripPlotTheme.surface)
    }

    private func addLabel() {
        do {
            let name = try store.addPreparationExpenseLabel(labelDraft, tripID: trip.id)
            choose(day: 0, label: name)
        } catch {
            labelError = error.localizedDescription
        }
    }

    private func choose(day: Int, label: String? = nil) {
        selection = day
        preparationLabel = label
        dismiss()
    }
}

private struct ExpenseTimePicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Date
    let onSelect: (Date?) -> Void

    init(initialTime: Date, onSelect: @escaping (Date?) -> Void) {
        _draft = State(initialValue: initialTime)
        self.onSelect = onSelect
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    TripPlotCard(padding: 0, accent: TripPlotRootTab.budget.accent) {
                        DatePicker("시간 선택", selection: $draft, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.wheel)
                            .labelsHidden()
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("expenseTimeWheel")
                    }

                    HStack(spacing: 10) {
                        Button { select(Date()) } label: {
                            Label("지금", systemImage: "clock")
                                .frame(maxWidth: .infinity, minHeight: 38)
                        }
                        .accessibilityIdentifier("expenseTimeNow")
                        Button { select(nil) } label: {
                            Text("시간 없음")
                                .frame(maxWidth: .infinity, minHeight: 38)
                        }
                        .accessibilityIdentifier("expenseTimeNone")
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: 520)
                .padding(.horizontal, TripPlotTheme.pageInset)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
            .background(TripPlotTheme.softSurface)
            .navigationTitle("소비 시간")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("완료") { select(draft) } }
            }
        }
        .tint(TripPlotRootTab.budget.accent)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled()
    }

    private func select(_ date: Date?) {
        onSelect(date)
        dismiss()
    }
}

struct SettlementView: View {
    @EnvironmentObject private var store: NativeTripStore
    let tripID: String
    @ObservedObject var rateStore: BudgetRateStore
    @State private var newParticipant = ""
    @State private var showingCurrencies = false
    @State private var error: String?
    @State private var walletDrafts: [String: String] = [:]
    @State private var initialWalletDrafts: [String: String] = [:]
    @State private var actualWalletDrafts: [String: String] = [:]
    @State private var pendingWalletDeletion: String?
    @State private var expandedWalletID: String?
    @State private var showingParticipants = false
    private var trip: TripDocument? { store.trips.first { $0.id == tripID } }
    private var participants: [SettlementParticipant] { trip.map(TripExpense.settlementParticipants) ?? [] }
    private var rates: BudgetRates { rateStore.rates(for: trip) }
    private var selectedCurrency: String {
        CurrencyCatalog.normalizedCode(rates.settings["cashLedgerCurrency"] as? String) ?? trip?.travelCurrency ?? "USD"
    }
    private var expenses: [SettlementExpense] { trip.map(nativeExpenses) ?? [] }
    private var expenseRows: [[String: Any]] { trip?.raw["expenses"] as? [[String: Any]] ?? [] }
    private var unconvertedCount: Int {
        expenseRows.filter { BudgetExchangeRates.recordedWon(for: $0) == nil }.count
    }
    private var summary: SettlementSummary { ExpenseSettlement.calculate(expenses: expenses, participants: participants) }
    private var walletRows: [[String: Any]] {
        CashReconciliation.wallets(settings: rates.settings, defaultCurrency: trip?.travelCurrency ?? "USD")
    }
    private let accent = TripPlotRootTab.budget.accent
    private let tintSurface = TripPlotRootTab.budget.selectedSurface

    var body: some View {
        let result = summary
        ScrollView {
            LazyVStack(alignment: .leading, spacing: TripPlotTheme.sectionSpacing) {
                transferSummary(result)
                balances(result.people)
                participantManagement
                cashWallets
            }
            .frame(maxWidth: 640)
            .padding(TripPlotTheme.pageInset)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(TripPlotTheme.softSurface)
        .tint(accent)
        .navigationTitle("함께 정산")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingCurrencies) {
            BudgetCurrencyPicker(title: "정산 통화", selection: selectedCurrency, defaultCode: trip?.travelCurrency ?? "USD") { code in
                if code != selectedCurrency { saveBudget(values: ["cashLedgerCurrency": code]) }
            }
        }
        .alert("지갑 삭제", isPresented: Binding(get: { pendingWalletDeletion != nil }, set: { if !$0 { pendingWalletDeletion = nil } })) {
            Button("삭제", role: .destructive) { if let id = pendingWalletDeletion { removeWallet(id) }; pendingWalletDeletion = nil }
            Button("취소", role: .cancel) { pendingWalletDeletion = nil }
        } message: { Text("선택한 현금 지갑만 삭제합니다. 지출 내역은 유지됩니다.") }
        .alert("변경사항을 저장하지 못했어요", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("확인", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }

    private func transferSummary(_ result: SettlementSummary) -> some View {
        let names = Dictionary(uniqueKeysWithValues: result.people.map { ($0.id, $0.name) })
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                if let trip { Text(trip.displayTitle).font(.subheadline.weight(.semibold)).foregroundStyle(TripPlotTheme.slate) }
                Text("정산 대상 지출 · \(result.expenseCount)건")
                    .font(.caption.weight(.semibold)).foregroundStyle(accent)
                Text(won(result.totalKRW))
                    .font(.title2.bold().monospacedDigit()).foregroundStyle(TripPlotTheme.primaryText)
                    .accessibilityIdentifier("settlementTotal")
            }
            if unconvertedCount > 0 {
                Label("환율을 확인할 수 없는 지출 \(unconvertedCount)건은 제외했어요.", systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(TripPlotTheme.slate)
            }
            Divider()
            sectionTitle("송금 안내", icon: "arrow.right.circle")
            if result.transfers.isEmpty {
                let message = unconvertedCount > 0 ? "확인된 지출에서 보낼 금액이 없어요."
                    : result.expenseCount == 0 ? "정산할 지출이 없어요." : "추가로 보낼 금액이 없어요."
                Text(message)
                    .font(.subheadline).foregroundStyle(TripPlotTheme.secondaryText)
            }
            ForEach(Array(result.transfers.enumerated()), id: \.offset) { _, transfer in
                transferRow(from: names[transfer.fromID] ?? transfer.fromID,
                            to: names[transfer.toID] ?? transfer.toID, amount: transfer.amountKRW)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tintSurface, in: RoundedRectangle(cornerRadius: TripPlotTheme.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: TripPlotTheme.cardRadius).strokeBorder(accent.opacity(0.16)))
    }

    private func transferRow(from: String, to: String, amount: Int) -> some View {
        let route = HStack(spacing: 8) {
            Text(from).fixedSize(horizontal: false, vertical: true)
            Image(systemName: "arrow.right").font(.caption.bold()).foregroundStyle(accent).accessibilityHidden(true)
            Text(to).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline.weight(.semibold))
        let value = Text(won(amount)).font(.headline.monospacedDigit()).foregroundStyle(accent)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { route; Spacer(minLength: 8); value.fixedSize() }
            VStack(alignment: .leading, spacing: 5) { route; value }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(TripPlotTheme.surface, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(from)님이 \(to)님에게 \(won(amount)) 송금")
    }

    private func balances(_ people: [PersonSettlement]) -> some View {
        TripPlotCard {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("개인별 정산", icon: "person.2")
                ForEach(Array(people.enumerated()), id: \.element.id) { index, person in
                    if index > 0 { Divider() }
                    let balance = person.balanceKRW
                    let status = balance > 0 ? "받을 금액" : balance < 0 ? "보낼 금액" : "차액 없음"
                    let color = balance > 0 ? accent : balance < 0 ? TripPlotTheme.danger : TripPlotTheme.secondaryText
                    VStack(alignment: .leading, spacing: 9) {
                        ViewThatFits(in: .horizontal) {
                            HStack { Text(person.name).font(.headline); Spacer(); balanceLabel(status, amount: balance, color: color) }
                            VStack(alignment: .leading, spacing: 5) {
                                Text(person.name).font(.headline)
                                balanceLabel(status, amount: balance, color: color)
                            }
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 20) { paidAmount("지불한 금액", person.paidKRW); paidAmount("부담할 금액", person.shareKRW) }
                            VStack(alignment: .leading, spacing: 6) {
                                paidAmount("지불한 금액", person.paidKRW)
                                paidAmount("부담할 금액", person.shareKRW)
                            }
                        }
                    }
                }
            }
        }
    }

    private func balanceLabel(_ title: String, amount: Int, color: Color) -> some View {
        Text(amount == 0 ? title : "\(title) \(won(abs(amount)))")
            .font(.subheadline.weight(.bold).monospacedDigit())
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func paidAmount(_ title: String, _ amount: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(TripPlotTheme.secondaryText)
            Text(won(amount)).font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(TripPlotTheme.primaryText)
        }
    }

    private var participantManagement: some View {
        TripPlotCard {
            DisclosureGroup(isExpanded: $showingParticipants) {
                VStack(spacing: 10) {
                    ForEach(participants) { person in
                        HStack {
                            Text(person.name).font(.subheadline)
                            Spacer()
                            if person.id != "self" {
                                Button(role: .destructive) { removeParticipant(person.id) } label: {
                                    Image(systemName: "trash").frame(minWidth: 44, minHeight: 44)
                                }
                                .buttonStyle(.plain).foregroundStyle(TripPlotTheme.danger)
                                .accessibilityLabel("\(person.name) 삭제")
                            }
                        }
                    }
                    TextField("함께 여행한 사람 이름", text: $newParticipant)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.done)
                        .onSubmit(addParticipant)
                    Button("참여자 추가", action: addParticipant)
                        .buttonStyle(.borderedProminent)
                        .disabled(newParticipant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 10)
            } label: {
                HStack {
                    sectionTitle("정산 참여자", icon: "person.badge.plus")
                    Spacer(minLength: 8)
                    Text("\(participants.count)명").font(.caption.weight(.semibold)).foregroundStyle(TripPlotTheme.secondaryText)
                }
                .frame(minHeight: 44)
            }
        }
    }

    private var cashWallets: some View {
        let rows = walletRows
        let expenses = expenseRows
        let otherCurrencies = Set(rows.map { rawString($0["currency"]) }).subtracting([selectedCurrency])
        let currencies = [selectedCurrency] + otherCurrencies.sorted()
        let unassignedCount = expenses.count { ExpensePaymentMethod(rawValue: rawString($0["paymentMethod"])) == nil }
        return TripPlotCard {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("현금 지갑", icon: "wallet.bifold")
                Button { showingCurrencies = true } label: {
                    HStack(spacing: 8) {
                        LabeledContent("정산 통화", value: "\(currencyName(selectedCurrency)) (\(selectedCurrency))")
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(accent)
                    }
                    .padding(10).frame(minHeight: 44)
                    .background(tintSurface, in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settlementCurrency")
                Text(rates.quote(for: selectedCurrency)?.label(for: selectedCurrency)
                     ?? (rateStore.loading ? "환율을 불러오는 중…" : "환율 없이 원래 금액으로 저장할 수 있어요."))
                    .font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                ForEach(currencies, id: \.self) { currency in
                    let wallets = rows.filter { rawString($0["currency"]) == currency }
                    cashBalanceCard(CashReconciliation.balance(currency: currency, wallets: wallets, expenses: expenses))
                    ForEach(Array(wallets.enumerated()), id: \.offset) { _, row in
                        walletCard(row)
                    }
                }
                Button { addWallet() } label: {
                    Label("\(selectedCurrency) 지갑 추가", systemImage: "plus.circle")
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
                if unassignedCount > 0 {
                    Text("결제 수단 미지정 \(unassignedCount)건은 제외했어요. 지출 내역을 열어 결제 수단을 지정할 수 있어요.")
                        .font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                }
            }
        }
    }

    private func cashBalanceCard(_ balance: CashBalance) -> some View {
        let currency = balance.currency
        return VStack(alignment: .leading, spacing: 8) {
            Text(balance.walletCount > 1 ? "\(currency) 지갑 \(balance.walletCount)개 합계" : "\(currency) 현금 잔액")
                .font(.subheadline.weight(.semibold)).foregroundStyle(accent)
            LabeledContent("현금 사용액", value: cashAmount(balance.spent, currency: currency))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("현금 사용액")
                .accessibilityValue(cashAmount(balance.spent, currency: currency))
                .accessibilityIdentifier("cashSpent-\(currency)")
            if balance.walletCount > 0 {
                LabeledContent("예상 잔액") {
                    Text(cashAmount(balance.expected, currency: currency))
                        .fontWeight(.bold).monospacedDigit()
                        .foregroundStyle(balance.expected < 0 ? TripPlotTheme.danger : accent)
                        .accessibilityIdentifier("cashExpected-\(currency)")
                }
                if let difference = balance.difference {
                    let sign = difference > 0 ? "+" : ""
                    LabeledContent("실제 잔액 − 예상 잔액", value: sign + cashAmount(difference, currency: currency))
                }
            } else {
                Text("지갑을 추가하고 환전·인출 금액을 입력하면 잔액이 계산돼요.")
                    .font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
            }
        }
        .font(.subheadline)
        .padding(12)
        .background(tintSurface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func cashAmount(_ amount: Decimal, currency: String) -> String {
        "\(amount.formatted(.number.precision(.fractionLength(0...8)))) \(currency)"
    }

    private func walletCard(_ row: [String: Any]) -> some View {
        let id = rawString(row["id"])
        let currency = rawString(row["currency"], fallback: "KRW")
        return DisclosureGroup(isExpanded: Binding(
            get: { expandedWalletID == id },
            set: { expandedWalletID = $0 ? id : nil }
        )) {
            VStack(alignment: .leading, spacing: 9) {
                walletAmount("여행 전 환전·인출", value: Binding(get: { initialWalletDrafts[id] ?? expenseNumberText(row, "initial") }, set: { initialWalletDrafts[id] = $0 }))
                walletAmount("추가 환전·인출", value: Binding(get: { walletDrafts[id] ?? expenseNumberText(row, "additional") }, set: { walletDrafts[id] = $0 }))
                walletAmount("실제 남은 현금", value: Binding(get: { actualWalletDrafts[id] ?? expenseNumberText(row, "actualRemaining") }, set: { actualWalletDrafts[id] = $0 }))
                HStack {
                    Button("지갑 금액 저장") { updateWallet(row, id: id) }.buttonStyle(.borderedProminent)
                    Spacer()
                    if !id.isEmpty {
                        Button(role: .destructive) { pendingWalletDeletion = id } label: {
                            Image(systemName: "trash").frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.plain).foregroundStyle(TripPlotTheme.danger)
                        .accessibilityLabel("지갑 삭제")
                    }
                }
            }
            .padding(.vertical, 8)
        } label: {
            HStack {
                Text(rawString(row["name"], fallback: "\(currency) 현금 지갑")).font(.subheadline.weight(.semibold))
                Spacer(minLength: 10)
                Text(currency).font(.caption.weight(.bold).monospaced()).foregroundStyle(accent)
            }
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 12)
        .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func walletAmount(_ title: String, value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(TripPlotTheme.secondaryText)
            ExpenseNumberField(placeholder: title, text: value, allowsFraction: true, style: .rounded)
        }
    }

    private func sectionTitle(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.headline).foregroundStyle(accent).accessibilityAddTraits(.isHeader)
    }

    private func won(_ amount: Int) -> String { "₩\(amount.formatted())" }

    private func addParticipant() {
        guard let trip else { return }; let name = newParticipant.trimmingCharacters(in: .whitespacesAndNewlines); guard !name.isEmpty else { return }
        var rows = trip.raw["settlementParticipants"] as? [[String: Any]] ?? [["id": "self", "name": "나"]]
        rows.append(["id": "person-\(UUID().uuidString)", "name": name])
        do { try store.updateParticipants(tripID: trip.id, participants: rows); newParticipant = "" } catch let caught { self.error = caught.localizedDescription }
    }
    private func removeParticipant(_ id: String) {
        guard let trip else { return }; let rows = (trip.raw["settlementParticipants"] as? [[String: Any]] ?? []).filter { TripExpense.participantID($0["id"]) != id }
        do { try store.updateParticipants(tripID: trip.id, participants: rows) } catch let caught { self.error = caught.localizedDescription }
    }
    @discardableResult private func saveBudget(values: [String: Any]) -> Bool {
        do {
            try store.updateBudgetSettings(tripID: tripID, values: values)
            error = nil
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
    private func addWallet() {
        let id = "wallet-\(UUID().uuidString)"; var next = walletRows
        next.append(["id": id, "name": "\(selectedCurrency) 현금 지갑", "currency": selectedCurrency, "initial": 0, "additional": 0, "actualRemaining": ""])
        if saveBudget(values: ["cashWallets": next]) { expandedWalletID = id }
    }
    private func removeWallet(_ id: String) { saveBudget(values: ["cashWallets": walletRows.filter { rawString($0["id"]) != id }]) }
    private func updateWallet(_ row: [String: Any], id: String) {
        var updated = row
        for (key, draft) in [("initial", initialWalletDrafts[id]), ("additional", walletDrafts[id]), ("actualRemaining", actualWalletDrafts[id])] {
            guard let draft else { continue }
            if draft.isEmpty {
                updated[key] = key == "actualRemaining" ? "" as Any : 0
                continue
            }
            guard let value = Double(draft), value.isFinite, value >= 0 else {
                error = "지갑 금액을 확인해주세요."
                return
            }
            updated[key] = value
        }
        guard saveBudget(values: ["cashWallets": walletRows.map { rawString($0["id"]) == id ? updated : $0 }]) else { return }
        initialWalletDrafts[id] = nil; walletDrafts[id] = nil; actualWalletDrafts[id] = nil
    }
}

private struct EmptyExpenseView: View {
    let title: String
    let message: String
    let symbol: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(.vertical, 18)
    }
}
