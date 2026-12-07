import SwiftUI
import NativeCore

enum TripPlotRootTab: String, CaseIterable {
    case trips
    case favorites
    case budget
    case memory
    case more

    var title: String {
        switch self {
        case .trips: "내 여행"
        case .favorites: "저장"
        case .budget: "예산·지출"
        case .memory: "추억"
        case .more: "더보기"
        }
    }

    var symbol: String {
        switch self {
        case .trips: "airplane"
        case .favorites: "heart"
        case .budget: "wallet.pass"
        case .memory: "photo.on.rectangle.angled"
        case .more: "line.3.horizontal"
        }
    }

    var accent: Color {
        switch self {
        case .trips: TripPlotTheme.purpleTab
        case .favorites: TripPlotTheme.rose
        case .budget: TripPlotTheme.teal
        case .memory: TripPlotTheme.sky
        case .more: TripPlotTheme.slate
        }
    }

    var selectedSurface: Color {
        switch self {
        case .trips: Color(tripPlotHex: 0xF5F3FF)
        case .favorites: Color(tripPlotHex: 0xFFF1F2)
        case .budget: Color(tripPlotHex: 0xF0FDFA)
        case .memory: Color(tripPlotHex: 0xF0F9FF)
        case .more: Color(tripPlotHex: 0xF1F5F9)
        }
    }
}

enum TripPlotTheme {
    static let background = Color.white
    static let softSurface = Color(tripPlotHex: 0xF8FAFC)
    static let surface = Color.white
    static let primaryText = Color(tripPlotHex: 0x111827)
    static let secondaryText = Color(tripPlotHex: 0x64748B)
    static let border = Color(tripPlotHex: 0xE2E8F0)
    static let purple = Color(tripPlotHex: 0x8B5CF6)
    static let purpleTab = Color(tripPlotHex: 0x6D28D9)
    static let rose = Color(tripPlotHex: 0xE11D48)
    static let teal = Color(tripPlotHex: 0x0F766E)
    static let sky = Color(tripPlotHex: 0x0284C7)
    static let slate = Color(tripPlotHex: 0x475569)
    static let danger = Color(tripPlotHex: 0xDC2626)
    static let cardRadius: CGFloat = 20
    static let controlRadius: CGFloat = 14
    static let pageInset: CGFloat = 20
    static let sectionSpacing: CGFloat = 18

    static func accent(for rawValue: String) -> Color {
        TripPlotRootTab(rawValue: rawValue)?.accent ?? purple
    }
}

struct TripPlotCard<Content: View>: View {
    var padding: CGFloat = 16
    var accent: Color?
    @ViewBuilder var content: Content

    init(padding: CGFloat = 16, accent: Color? = nil, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.accent = accent
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TripPlotTheme.surface, in: RoundedRectangle(cornerRadius: TripPlotTheme.cardRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: TripPlotTheme.cardRadius, style: .continuous)
                    .stroke(accent?.opacity(0.20) ?? TripPlotTheme.border.opacity(0.9), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.035), radius: 10, x: 0, y: 4)
    }
}

struct TripPlotSectionHeading: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(TripPlotTheme.primaryText)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(TripPlotTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TripPlotCardHeading: View {
    let title: String
    let symbol: String
    let accent: Color

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.headline)
            .foregroundStyle(accent)
            .accessibilityAddTraits(.isHeader)
    }
}

struct TripPlotInputStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.body)
            .foregroundStyle(TripPlotTheme.primaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(minHeight: 48)
            .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(TripPlotTheme.border)
                    .allowsHitTesting(false)
            }
    }
}

struct TripPlotPickerField: View {
    let title: String
    let value: String
    let symbol: String
    let theme: TripPlotRootTab
    var centered = false
    let action: () -> Void

    private var fieldTitle: some View {
        HStack(spacing: 5) {
            if centered {
                Image(systemName: symbol).foregroundStyle(theme.accent)
            }
            Text(title).foregroundStyle(TripPlotTheme.secondaryText)
            if centered {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.accent)
            }
        }
        .font(.caption.weight(.semibold))
    }

    private var fieldText: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 3) {
            fieldTitle
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(TripPlotTheme.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(centered ? .center : .leading)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if centered {
                    fieldText
                } else {
                    Image(systemName: symbol)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(theme.accent)
                        .accessibilityHidden(true)
                    fieldText
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accent)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: centered ? .center : .leading)
            .background(theme.selectedSurface, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(theme.accent.opacity(0.24))
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

struct TripPlotDateField: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var selection: Date
    let title: String
    let theme: TripPlotRootTab
    var centered = false
    var emptyLabel: String? = nil
    var onClear: (() -> Void)? = nil

    @State private var draft = Date()
    @State private var choosingDate = false

    private var dateLabel: String {
        if let emptyLabel { return emptyLabel }
        var format = Date.FormatStyle().year().month(.defaultDigits).day().weekday(.abbreviated)
        format.locale = Locale(identifier: "ko_KR")
        format.calendar = TripDate.calendar
        format.timeZone = TripDate.calendar.timeZone
        return selection.formatted(format)
    }

    var body: some View {
        TripPlotPickerField(title: title, value: dateLabel, symbol: "calendar", theme: theme, centered: centered) {
            dismissEditingKeyboard()
            draft = selection
            choosingDate = true
        }
        .sheet(isPresented: $choosingDate) { calendarSheet }
    }

    private var calendarSheet: some View {
        NavigationStack {
            ScrollView {
                TripPlotCard(accent: theme.accent) {
                    VStack(spacing: 8) {
                        DatePicker(title, selection: $draft, displayedComponents: .date)
                            .datePickerStyle(.graphical)
                            .labelsHidden()
                        if let onClear {
                            Button("날짜 미정") {
                                onClear()
                                choosingDate = false
                            }
                            .frame(minHeight: 44)
                        }
                    }
                }
                .frame(maxWidth: 520)
                .padding(TripPlotTheme.pageInset)
                .frame(maxWidth: .infinity)
            }
            .background(TripPlotTheme.softSurface)
            .navigationTitle("\(title) 선택")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { choosingDate = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") {
                        selection = draft
                        choosingDate = false
                    }
                }
            }
        }
        .tint(theme.accent)
        .environment(\.locale, Locale(identifier: "ko_KR"))
        .environment(\.calendar, TripDate.calendar)
        .environment(\.timeZone, TripDate.calendar.timeZone)
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(460), .large])
        .interactiveDismissDisabled()
    }
}

struct TripPlotPrimaryButtonStyle: ButtonStyle {
    var accent: Color = TripPlotTheme.purple

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .padding(.horizontal, 16)
            .background(accent.opacity(configuration.isPressed ? 0.82 : 1), in: RoundedRectangle(cornerRadius: TripPlotTheme.controlRadius, style: .continuous))
            .shadow(color: accent.opacity(configuration.isPressed ? 0.08 : 0.16), radius: 9, x: 0, y: 4)
            .scaleEffect(configuration.isPressed ? 0.99 : 1)
    }
}

struct TripPlotEmptyState: View {
    let title: String
    let message: String
    let symbol: String
    var accent: Color = TripPlotTheme.purple
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(accent)
                .frame(width: 62, height: 62)
                .background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 19, style: .continuous))
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(TripPlotTheme.primaryText)
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(TripPlotTheme.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(TripPlotPrimaryButtonStyle(accent: accent))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .padding(.horizontal, 18)
        .background(TripPlotTheme.softSurface, in: RoundedRectangle(cornerRadius: TripPlotTheme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: TripPlotTheme.cardRadius, style: .continuous)
                .stroke(TripPlotTheme.border.opacity(0.8), lineWidth: 1)
        }
    }
}

extension Color {
    init(tripPlotHex: UInt) {
        self.init(
            .sRGB,
            red: Double((tripPlotHex >> 16) & 0xFF) / 255,
            green: Double((tripPlotHex >> 8) & 0xFF) / 255,
            blue: Double(tripPlotHex & 0xFF) / 255,
            opacity: 1
        )
    }
}
