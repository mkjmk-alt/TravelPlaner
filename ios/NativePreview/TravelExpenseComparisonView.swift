import SwiftUI
import NativeCore

struct TravelExpenseComparisonView: View {
    @EnvironmentObject private var store: NativeTripStore
    @ObservedObject var rateStore: BudgetRateStore
    @State private var firstID: String
    @State private var secondID = ""
    private let accent = TripPlotRootTab.budget.accent

    init(tripID: String, rateStore: BudgetRateStore) {
        self.rateStore = rateStore
        _firstID = State(initialValue: tripID)
    }

    private var trips: [TripDocument] {
        store.trips.sorted { ($0.startDate, $0.id) > ($1.startDate, $1.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let firstTrip = trips.first(where: { $0.id == firstID }) ?? trips.first,
                   let secondTrip = trips.first(where: { $0.id == secondID && $0.id != firstTrip.id })
                    ?? trips.first(where: { $0.id != firstTrip.id }) {
                    let first = Comparison(overview: BudgetOverview(trip: firstTrip, rates: rateStore.rates(for: firstTrip)))
                    let second = Comparison(overview: BudgetOverview(trip: secondTrip, rates: rateStore.rates(for: secondTrip)))
                    TripPlotCard(accent: accent) {
                        VStack(alignment: .leading, spacing: 10) {
                            tripPicker("첫 번째 여행", selection: Binding(get: { firstTrip.id }, set: { firstID = $0 }),
                                       excluding: secondTrip.id)
                            Divider()
                            tripPicker("두 번째 여행", selection: Binding(get: { secondTrip.id }, set: { secondID = $0 }),
                                       excluding: firstTrip.id)
                        }
                    }
                    summary(first, second)
                    dayBreakdown(first, second)
                    categoryBreakdown(first, second)
                    paymentBreakdown(first, second)
                } else {
                    TripPlotEmptyState(title: "비교할 여행이 필요해요", message: "두 개 이상의 여행을 만들면 지출을 비교할 수 있어요.",
                                       symbol: "chart.bar.xaxis", accent: accent)
                }
            }
            .padding(TripPlotTheme.pageInset)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(TripPlotTheme.softSurface)
        .navigationTitle("여행 경비 비교")
        .navigationBarTitleDisplayMode(.inline)
        .tint(accent)
    }

    private func tripPicker(_ label: String, selection: Binding<String>, excluding otherID: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(TripPlotTheme.secondaryText)
            Picker(label, selection: selection) {
                ForEach(trips.filter { $0.id != otherID }) { trip in
                    Text("\(trip.displayTitle) · \(trip.startDate)").tag(trip.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
    }

    private func summary(_ first: Comparison, _ second: Comparison) -> some View {
        TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 12) {
                Text("경비 요약").font(.headline).accessibilityAddTraits(.isHeader)
                columns {
                    tripHeading(first)
                } second: {
                    tripHeading(second)
                }
                Divider()
                comparisonRow("총 지출", first: first.total, second: second.total)
                comparisonRow("여행 중 일평균", first: first.overview.averages.daily, second: second.overview.averages.daily)
                comparisonRow("1인당", first: first.overview.averages.perPerson, second: second.overview.averages.perPerson)
                comparisonRow("하루 1인당", first: first.overview.averages.dailyPerPerson, second: second.overview.averages.dailyPerPerson)
                Text("일평균은 여행 전 준비 지출을 제외하고, 1인당 금액은 각 여행의 정산 인원으로 나눠요.")
                    .font(.footnote)
                    .foregroundStyle(TripPlotTheme.secondaryText)
            }
        }
    }

    @ViewBuilder private func dayBreakdown(_ first: Comparison, _ second: Comparison) -> some View {
        let days = Set(first.overview.days.map(\.id) + second.overview.days.map(\.id)).sorted()
        if !days.isEmpty {
            TripPlotCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("일차별 지출").font(.headline).accessibilityAddTraits(.isHeader)
                    columns { Text(first.overview.trip.displayTitle) } second: { Text(second.overview.trip.displayTitle) }
                    ForEach(days, id: \.self) { day in
                        comparisonRow(day == 0 ? "여행 전 준비" : "\(day)일차",
                                      first: first.dayAmount(day), second: second.dayAmount(day))
                    }
                }
            }
        }
    }

    @ViewBuilder private func paymentBreakdown(_ first: Comparison, _ second: Comparison) -> some View {
        let codes = (ExpensePaymentMethod.allCases.map(\.rawValue) + [""]).filter {
            first.overview.payments[$0] != nil || second.overview.payments[$0] != nil
        }
        if !codes.isEmpty {
            TripPlotCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("결제 수단별 지출").font(.headline).accessibilityAddTraits(.isHeader)
                    columns { Text(first.overview.trip.displayTitle) } second: { Text(second.overview.trip.displayTitle) }
                    ForEach(codes, id: \.self) { code in
                        comparisonRow(ExpensePaymentMethod(rawValue: code)?.label ?? "미지정",
                                      first: first.paymentAmount(code), second: second.paymentAmount(code))
                    }
                }
            }
        }
    }

    @ViewBuilder private func categoryBreakdown(_ first: Comparison, _ second: Comparison) -> some View {
        let categories = ExpenseCategories.all.filter {
            first.overview.categories[$0.id] != nil || second.overview.categories[$0.id] != nil
        }
        if !categories.isEmpty {
            TripPlotCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("카테고리별 지출").font(.headline).accessibilityAddTraits(.isHeader)
                    columns {
                        Text(first.overview.trip.displayTitle).font(.subheadline.weight(.semibold))
                    } second: {
                        Text(second.overview.trip.displayTitle).font(.subheadline.weight(.semibold))
                    }
                    ForEach(categories) { category in
                        Divider()
                        comparisonRow("\(category.emoji) \(category.label)",
                                      first: first.categoryAmount(category.id), second: second.categoryAmount(category.id))
                    }
                }
            }
        }
    }

    private func tripHeading(_ comparison: Comparison) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(comparison.overview.trip.displayTitle).font(.subheadline.weight(.bold))
            Text("\(comparison.days)일 · \(comparison.people)명")
                .font(.caption)
                .foregroundStyle(TripPlotTheme.secondaryText)
            if comparison.overview.rows.isEmpty {
                Text("기록된 지출 없음").font(.caption).foregroundStyle(TripPlotTheme.secondaryText)
            }
            if comparison.overview.missingRates > 0 {
                Text("환율 미확인 \(comparison.overview.missingRates)건 제외")
                    .font(.caption)
                    .foregroundStyle(TripPlotTheme.secondaryText)
            }
        }
    }

    private func comparisonRow(_ title: String, first: Int?, second: Int?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(TripPlotTheme.secondaryText)
            columns {
                money(first)
            } second: {
                money(second)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func money(_ won: Int?) -> some View {
        Text(won.map { "₩\($0.formatted())" } ?? "—")
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(TripPlotTheme.primaryText)
    }

    private func columns<First: View, Second: View>(@ViewBuilder first: () -> First, @ViewBuilder second: () -> Second) -> some View {
        HStack(alignment: .top, spacing: 12) {
            first().frame(maxWidth: .infinity, alignment: .leading)
            second().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private struct Comparison {
        let overview: BudgetOverview
        let days: Int
        let people: Int
        let convertedCategories: Set<String>

        init(overview: BudgetOverview) {
            self.overview = overview
            days = overview.averages.days
            people = overview.averages.people
            let knownCategories = Set(ExpenseCategories.all.map(\.id))
            convertedCategories = Set(overview.rows.compactMap { row in
                guard row.won != nil else { return nil }
                let category = ExpenseCategories.normalize(row.raw["category"] as? String ?? "")
                return knownCategories.contains(category) ? category : "other"
            })
        }

        var total: Int? {
            overview.rows.isEmpty || overview.rows.count > overview.missingRates ? overview.amount : nil
        }

        func dayAmount(_ day: Int) -> Int? {
            guard total != nil, day <= days else { return nil }
            guard let group = overview.days.first(where: { $0.id == day }) else { return 0 }
            return group.rows.contains { $0.won != nil } ? group.amount : nil
        }

        func paymentAmount(_ code: String) -> Int? {
            guard total != nil else { return nil }
            guard let value = overview.payments[code] else { return 0 }
            let converted = overview.rows.contains {
                $0.won != nil && (ExpensePaymentMethod(rawValue: rawString($0.raw["paymentMethod"]))?.rawValue ?? "") == code
            }
            return converted ? value : nil
        }

        func categoryAmount(_ id: String) -> Int? {
            guard total != nil else { return nil }
            if overview.categories[id] != nil, !convertedCategories.contains(id) { return nil }
            return overview.categories[id] ?? 0
        }
    }
}
