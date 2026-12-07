import SwiftUI
import NativeCore

struct TravelPrepView: View {
    @EnvironmentObject private var store: NativeTripStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let tripID: String
    @State private var newItem = ""
    @State private var error: String?
    private let accent = TripPlotTheme.teal
    private var trip: TripDocument? { store.trips.first { $0.id == tripID } }
    private var items: [[String: Any]] { (trip?.raw["checklist"] as? [[String: Any]]) ?? [] }
    private var completedCount: Int { items.filter { $0["checked"] as? Bool == true }.count }
    private var itemTitle: String { newItem.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canAdd: Bool { trip != nil && !itemTitle.isEmpty }

    var body: some View {
        List {
            if let trip {
                progressCard(trip)
                    .listRowInsets(EdgeInsets(top: 12, leading: TripPlotTheme.pageInset, bottom: 8, trailing: TripPlotTheme.pageInset))
                addCard
                if let error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(TripPlotTheme.danger)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                if items.isEmpty {
                    TripPlotEmptyState(title: "준비 항목이 없어요", message: "챙길 물건이나 출발 전 할 일을 추가해 보세요.",
                                       symbol: "checklist", accent: accent)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else {
                    Text("체크리스트")
                        .font(.headline)
                        .foregroundStyle(TripPlotTheme.primaryText)
                        .accessibilityAddTraits(.isHeader)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        checklistRow(index: index, item: item)
                    }
                }
            } else {
                TripPlotEmptyState(title: "여행을 찾을 수 없어요", message: "내 여행에서 준비할 여행을 열어주세요.",
                                   symbol: "suitcase", accent: accent)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .listRowSpacing(4)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(TripPlotTheme.softSurface)
        .tint(accent)
        .navigationTitle("여행 준비")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func progressCard(_ trip: TripDocument) -> some View {
        TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 9) {
                Text(trip.name)
                    .font(.title3.bold())
                    .foregroundStyle(TripPlotTheme.primaryText)
                    .accessibilityAddTraits(.isHeader)
                if !items.isEmpty {
                    Text("준비 \(items.count)개 중 \(completedCount)개 완료")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                        .accessibilityIdentifier("checklistProgress")
                    ProgressView(value: Double(completedCount), total: Double(items.count))
                        .tint(accent)
                        .accessibilityHidden(true)
                }
            }
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var addCard: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return TripPlotCard {
            VStack(alignment: .leading, spacing: 10) {
                TripPlotCardHeading(title: "준비 항목 추가", symbol: "plus.circle", accent: accent)
                layout {
                    TextField("예: 여권 사본", text: $newItem)
                        .modifier(TripPlotInputStyle())
                        .submitLabel(.done)
                        .onSubmit(add)
                        .accessibilityLabel("준비 항목")
                        .accessibilityIdentifier("checklistNewItem")
                    Button("추가", action: add)
                        .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
                        .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
                        .opacity(canAdd ? 1 : 0.45)
                        .disabled(!canAdd)
                        .accessibilityIdentifier("checklistAddItem")
                }
            }
        }
        .listRowInsets(EdgeInsets(top: 2, leading: TripPlotTheme.pageInset, bottom: 8, trailing: TripPlotTheme.pageInset))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private func checklistRow(index: Int, item: [String: Any]) -> some View {
        let checked = item["checked"] as? Bool ?? false
        let title = item["label"] as? String ?? "항목"
        return Button {
            toggle(index: index, item: item)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(checked ? accent : TripPlotTheme.secondaryText)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.body)
                    .foregroundStyle(checked ? TripPlotTheme.secondaryText : TripPlotTheme.primaryText)
                    .strikethrough(checked)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 46)
            .background(checked ? accent.opacity(0.08) : TripPlotTheme.surface, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(checked ? "완료" : "미완료")
        .accessibilityIdentifier("checklist-row-\(index)")
        .swipeActions {
            Button("삭제", systemImage: "trash", role: .destructive) { remove(index: index, item: item) }
        }
        .listRowInsets(EdgeInsets(top: 0, leading: TripPlotTheme.pageInset, bottom: 0, trailing: TripPlotTheme.pageInset))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private func add() {
        guard let trip, canAdd else { return }
        do {
            let item: [String: Any] = ["id": UUID().uuidString, "label": itemTitle, "checked": false]
            try store.applyMemoryChange(tripID: trip.id, change: .addChecklist(operationID: UUID().uuidString, item: item))
            newItem = ""
            error = nil
        } catch let issue {
            error = issue.localizedDescription
        }
    }
    private func toggle(index: Int, item: [String: Any]) {
        guard let trip else { return }; do { try store.applyMemoryChange(tripID: trip.id, change: .setChecklistChecked(selector: selector(for: item, index: index), checked: !(item["checked"] as? Bool ?? false))); error = nil }
        catch let issue { error = issue.localizedDescription }
    }
    private func remove(index: Int, item: [String: Any]) {
        guard let trip else { return }; do { try store.applyMemoryChange(tripID: trip.id, change: .removeChecklist(selector: selector(for: item, index: index))); error = nil }
        catch let issue { error = issue.localizedDescription }
    }
    private func selector(for row: [String: Any], index: Int) -> MemoryRowSelector {
        if let id = row["id"] as? String { return MemoryRowSelector(key: .string(id), index: nil, expected: row, expectedRows: nil) }
        if let number = row["id"] as? NSNumber { return MemoryRowSelector(key: .integer(number.intValue), index: index, expected: row, expectedRows: items) }
        return MemoryRowSelector(key: nil, index: index, expected: row, expectedRows: items)
    }
}
