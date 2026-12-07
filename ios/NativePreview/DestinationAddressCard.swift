import SwiftUI
import MapKit
import NativeCore

struct DestinationAddressCard: View {
    @Environment(\.dismiss) private var dismiss
    @State private var language: Language
    @State private var localAddress: String?
    @State private var lookupMessage: String?
    @State private var lookup: Task<Void, Never>?
    let title: String
    let address: String
    let coordinate: Coordinate?
    let googleAttributions: [String]?

    init(title: String, address: String, country: String = "", coordinate: Coordinate? = nil,
         googleAttributions: [String]? = nil) {
        self.title = title
        self.address = address
        self.coordinate = coordinate
        self.googleAttributions = googleAttributions
        _language = State(initialValue: Language.suggested(for: country, address: address))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("안내 문장 언어", selection: $language) {
                        ForEach(Language.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.menu)

                    TripPlotCard(accent: TripPlotTheme.purple) {
                        VStack(alignment: .leading, spacing: 16) {
                            Text(language.request)
                                .font(.title2.weight(.semibold))
                            Text(title)
                                .font(.headline)
                                .foregroundStyle(TripPlotTheme.secondaryText)
                            Text(localAddress ?? address)
                                .font(.largeTitle.weight(.bold))
                                .textSelection(.enabled)
                                .accessibilityIdentifier("destinationCardAddress")
                            if localAddress != nil {
                                Text("등록 주소 · \(address)")
                                    .font(.footnote)
                                    .foregroundStyle(TripPlotTheme.secondaryText)
                            }
                            if let googleAttributions {
                                ForEach(googleAttributions, id: \.self) { Text($0).font(.caption2) }
                                GooglePlacesAttribution()
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if #available(iOS 26, *), let coordinate {
                        Button("현지 주소 불러오기", systemImage: "globe") { requestAddress(at: coordinate) }
                            .disabled(lookup != nil || localAddress != nil)
                        if lookup != nil { ProgressView("현지 주소 확인 중") }
                        if let lookupMessage {
                            Text(lookupMessage).font(.footnote).foregroundStyle(TripPlotTheme.secondaryText)
                        }
                    }

                    let shareLines = localAddress.map { [language.request, title, $0, address] } ?? [language.request, title, address]
                    ShareLink(item: shareLines.joined(separator: "\n")) {
                        Label("목적지 카드 공유", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(TripPlotPrimaryButtonStyle(accent: TripPlotTheme.purple))
                }
                .padding(TripPlotTheme.pageInset)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .background(TripPlotTheme.softSurface)
            .navigationTitle("현지어 목적지 카드")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
        }
        .onDisappear { lookup?.cancel() }
        .onChange(of: language) { _ in
            lookup?.cancel()
            localAddress = nil
            lookupMessage = nil
        }
    }

    @available(iOS 26, *)
    private func requestAddress(at coordinate: Coordinate) {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let request = MKReverseGeocodingRequest(location: location) else { return }
        request.preferredLocale = Locale(identifier: language.localeID)
        lookupMessage = nil
        lookup = Task { @MainActor in
            defer { lookup = nil }
            let items = try? await withTaskCancellationHandler {
                try await request.mapItems
            } onCancel: {
                request.cancel()
            }
            guard !Task.isCancelled else { return }
            if let result = items?.first?.address?.fullAddress, !result.isEmpty, result != address {
                localAddress = result
            } else {
                lookupMessage = "표시할 다른 현지 주소가 없어요. 등록 주소를 확인해 주세요."
            }
        }
    }

    private enum Language: String, CaseIterable, Identifiable {
        case japanese = "일본어", korean = "한국어", english = "영어", traditionalChinese = "중국어 (번체)"
        case simplifiedChinese = "중국어 (간체)", vietnamese = "베트남어", thai = "태국어"
        case italian = "이탈리아어", french = "프랑스어", german = "독일어", spanish = "스페인어"

        var id: Self { self }

        var localeID: String {
            switch self {
            case .japanese: "ja"
            case .korean: "ko"
            case .english: "en"
            case .traditionalChinese: "zh-Hant"
            case .simplifiedChinese: "zh-Hans"
            case .vietnamese: "vi"
            case .thai: "th"
            case .italian: "it"
            case .french: "fr"
            case .german: "de"
            case .spanish: "es"
            }
        }

        var request: String {
            switch self {
            case .japanese: "この住所までお願いします。"
            case .korean: "이 주소로 가 주세요."
            case .english: "Please take me to this address."
            case .traditionalChinese: "請載我到這個地址。"
            case .simplifiedChinese: "请送我到这个地址。"
            case .vietnamese: "Vui lòng đưa tôi đến địa chỉ này."
            case .thai: "กรุณาพาฉันไปที่ที่อยู่นี้"
            case .italian: "Mi porti a questo indirizzo, per favore."
            case .french: "Conduisez-moi à cette adresse, s’il vous plaît."
            case .german: "Bitte fahren Sie mich zu dieser Adresse."
            case .spanish: "Lléveme a esta dirección, por favor."
            }
        }

        static func suggested(for country: String, address: String) -> Self {
            let location = "\(country) \(address)".lowercased()
            let matches: [(Self, [String])] = [
                (.japanese, ["일본", "japan", "日本", "〒"]),
                (.traditionalChinese, ["대만", "taiwan", "臺灣", "홍콩", "hong kong", "香港"]),
                (.simplifiedChinese, ["중국", "china", "中国"]),
                (.vietnamese, ["베트남", "vietnam", "việt nam"]),
                (.thai, ["태국", "thailand", "ประเทศไทย"]),
                (.italian, ["이탈리아", "italy", "italia"]),
                (.french, ["프랑스", "france"]), (.german, ["독일", "오스트리아", "germany", "austria", "deutschland", "österreich"]),
                (.spanish, ["스페인", "spain", "españa"]), (.korean, ["한국", "대한민국", "korea"])
            ]
            return matches.first { match in
                match.1.contains { location.contains($0) }
            }?.0 ?? .english
        }
    }
}
