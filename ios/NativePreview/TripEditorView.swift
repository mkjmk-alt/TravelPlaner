import SwiftUI
import NativeCore

struct TripEditorView: View {
    @EnvironmentObject private var store: NativeTripStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let original: TripDocument?
    let onSaved: (String) -> Void
    @State private var name: String
    @State private var country: String
    @State private var start: Date
    @State private var end: Date
    @State private var error: String?
    @State private var choosingCountry = false
    @FocusState private var nameFocused: Bool
    private let accent = TripPlotRootTab.trips.accent
    private let tintSurface = TripPlotRootTab.trips.selectedSurface

    init(original: TripDocument?, onSaved: @escaping (String) -> Void) {
        self.original = original
        self.onSaved = onSaved
        let local = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let today = TripDate.calendar.date(from: local) ?? Date()
        _name = State(initialValue: original?.name ?? "")
        _country = State(initialValue: original?.country ?? "")
        _start = State(initialValue: original.flatMap { TripDate.date($0.startDate) } ?? today)
        _end = State(initialValue: original.flatMap { TripDate.date($0.endDate) } ?? today)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var travelCurrency: String {
        original?.travelCurrency(forCountry: country) ?? CurrencyCatalog.travelCode(forCountry: country)
    }

    private var dayCount: Int {
        (TripDate.calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
    }

    private var dateIssue: TripError? {
        if dayCount < 1 { return .reversedDates }
        if dayCount > 100 { return .tooLong }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    tripInfoCard
                    datesCard
                }
                .frame(maxWidth: 520)
                .padding(.horizontal, TripPlotTheme.pageInset)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { saveBar }
            .background(TripPlotTheme.softSurface)
            .tint(accent)
            .environment(\.locale, Locale(identifier: "ko_KR"))
            .environment(\.calendar, TripDate.calendar)
            .environment(\.timeZone, TripDate.calendar.timeZone)
            .navigationTitle(original == nil ? "새 여행" : "여행 편집")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
            }
            .sheet(isPresented: $choosingCountry) {
                TripCountryPicker(selected: country) { country = $0 }
            }
            .onChange(of: name) { _ in error = nil }
            .onChange(of: country) { _ in error = nil }
            .onChange(of: start) { newStart in
                error = nil
                if original == nil, end < newStart { end = newStart }
            }
            .onChange(of: end) { _ in error = nil }
        }
        .interactiveDismissDisabled()
    }

    private var tripInfoCard: some View {
        TripPlotCard(accent: accent) {
            VStack(alignment: .leading, spacing: 16) {
                cardHeading("여행 정보", icon: "suitcase.rolling")
                VStack(alignment: .leading, spacing: 5) {
                    fieldLabel("여행 이름")
                    HStack(spacing: 6) {
                        TextField("여행 이름", text: $name, prompt: Text("예: 가을 오사카 여행").foregroundColor(TripPlotTheme.secondaryText))
                            .font(.body.weight(.medium))
                            .foregroundStyle(TripPlotTheme.primaryText)
                            .focused($nameFocused)
                            .submitLabel(.done)
                            .onSubmit { nameFocused = false }
                            .accessibilityLabel("여행 이름")
                            .accessibilityIdentifier("tripNameField")
                        if !name.isEmpty {
                            Button { name = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(TripPlotTheme.secondaryText)
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("이름 지우기")
                            .accessibilityIdentifier("clearTripName")
                        }
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, name.isEmpty ? 12 : 0)
                    .frame(minHeight: 50)
                    .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(nameFocused ? accent : TripPlotTheme.border))
                }
                countryField
            }
        }
    }

    private var countryField: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("여행 국가")
            Button {
                nameFocused = false
                choosingCountry = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "globe")
                        .font(.body.weight(.medium))
                        .foregroundStyle(accent)
                    Text(country.isEmpty ? "국가 선택" : country)
                        .font(.body.weight(.medium))
                        .foregroundStyle(country.isEmpty ? TripPlotTheme.secondaryText : TripPlotTheme.primaryText)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TripPlotTheme.secondaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(minHeight: 50)
                .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(TripPlotTheme.border))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("여행 국가")
            .accessibilityValue(country.isEmpty ? "국가 선택" : country)
            .accessibilityIdentifier("tripCountryField")

            HStack(spacing: 8) {
                Label("기본 통화", systemImage: "creditcard")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(TripPlotTheme.secondaryText)
                Spacer(minLength: 4)
                Text(travelCurrency)
                    .font(.subheadline.weight(.bold).monospaced())
                    .foregroundStyle(accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(tintSurface, in: Capsule())
                    .accessibilityIdentifier("tripDefaultCurrency")
            }
            .padding(.top, 4)
        }
    }

    private var datesCard: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return TripPlotCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    cardHeading("여행 날짜", icon: "calendar")
                    Spacer()
                    if dateIssue == nil {
                        Text(dayCount == 1 ? "당일 여행" : "\(dayCount - 1)박 \(dayCount)일")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(accent)
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(tintSurface, in: Capsule())
                    }
                }
                layout {
                    TripPlotDateField(selection: $start, title: "시작일", theme: .trips, centered: true)
                        .accessibilityIdentifier("tripStartDate")
                    TripPlotDateField(selection: $end, title: "종료일", theme: .trips, centered: true)
                        .accessibilityIdentifier("tripEndDate")
                }
                if let dateIssue {
                    Label(dateIssue.localizedDescription, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(TripPlotTheme.danger)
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
                Label(original == nil ? "여행 만들기" : "변경사항 저장",
                      systemImage: original == nil ? "plus.circle" : "checkmark.circle")
            }
            .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
            .disabled(trimmedName.isEmpty || dateIssue != nil)
            .opacity(trimmedName.isEmpty || dateIssue != nil ? 0.5 : 1)
            .accessibilityIdentifier("saveTripButton")
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, TripPlotTheme.pageInset)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(TripPlotTheme.surface)
    }

    private func cardHeading(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.headline)
            .foregroundStyle(accent)
            .accessibilityAddTraits(.isHeader)
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(TripPlotTheme.primaryText)
    }

    private func save() {
        do {
            let id = try store.save(draft: .init(name: name, country: country, startDate: TripDate.string(start), endDate: TripDate.string(end)), original: original)
            dismiss()
            onSaved(id)
        } catch { self.error = error.localizedDescription }
    }
}

private struct TripCountryPicker: View {
    @Environment(\.dismiss) private var dismiss
    let selected: String
    let onSelect: (String) -> Void
    @State private var search = ""
    private let accent = TripPlotRootTab.trips.accent
    private let quickCountries = ["대한민국", "일본", "대만", "베트남", "태국", "미국"]
    private static let aliases = [
        "대한민국": "한국 South Korea", "터키": "튀르키예 Türkiye", "호주": "오스트레일리아 Australia",
        "일본": "Japan", "미국": "USA United States", "영국": "UK United Kingdom"
    ]

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                    TextField("국가명 또는 통화 검색", text: $search)
                        .foregroundStyle(TripPlotTheme.primaryText)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("tripCountrySearch")
                    if !search.isEmpty {
                        Button { search = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("검색어 지우기")
                    }
                }
                .foregroundStyle(TripPlotTheme.secondaryText)
                .padding(.horizontal, 12)
                .frame(minHeight: 48)
                .background(TripPlotTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(TripPlotTheme.border))
                .padding(.horizontal, TripPlotTheme.pageInset)
                .padding(.vertical, 10)

                List {
                    if query.isEmpty {
                        if !selected.isEmpty {
                            if CurrencyCatalog.code(forCountry: selected) == nil { countryRow(selected) }
                            Button("국가 선택 안 함") { choose("") }
                        }
                        Section("빠른 선택") { ForEach(quickCountries.filter { CurrencyCatalog.code(forCountry: $0) != nil }, id: \.self, content: countryRow) }
                        Section("그 외 국가") {
                            ForEach(CurrencyCatalog.countryNames.filter { !quickCountries.contains($0) }, id: \.self, content: countryRow)
                        }
                    } else {
                        let matches = CurrencyCatalog.countryNames.filter { country in
                            country.localizedCaseInsensitiveContains(query) ||
                            CurrencyCatalog.code(forCountry: country)?.localizedCaseInsensitiveContains(query) == true ||
                            Self.aliases[country]?.localizedCaseInsensitiveContains(query) == true
                        }
                        if matches.isEmpty {
                            Text("일치하는 국가가 없어요.").font(.subheadline).foregroundStyle(TripPlotTheme.secondaryText)
                            Button { choose(query) } label: { Label("‘\(query)’ 직접 입력", systemImage: "pencil") }
                                .accessibilityIdentifier("tripCountryCustom")
                        }
                        ForEach(matches, id: \.self, content: countryRow)
                    }
                }
                .listStyle(.plain)
                .scrollDismissesKeyboard(.interactively)
            }
            .background(TripPlotTheme.softSurface)
            .navigationTitle("여행 국가 선택")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
            .tint(accent)
        }
        .interactiveDismissDisabled()
    }

    private func countryRow(_ country: String) -> some View {
        Button { choose(country) } label: {
            HStack(spacing: 12) {
                Text(country).foregroundStyle(TripPlotTheme.primaryText)
                Spacer(minLength: 4)
                if let code = CurrencyCatalog.code(forCountry: country) {
                    Text(code).font(.subheadline.weight(.semibold).monospaced()).foregroundStyle(TripPlotTheme.secondaryText)
                }
                if selected == country {
                    Image(systemName: "checkmark").foregroundStyle(accent).accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected == country ? .isSelected : [])
        .accessibilityIdentifier("tripCountryOption-\(country)")
        .listRowInsets(EdgeInsets(top: 0, leading: TripPlotTheme.pageInset, bottom: 0, trailing: TripPlotTheme.pageInset))
    }

    private func choose(_ country: String) {
        onSelect(country)
        dismiss()
    }
}
