import Foundation

public enum CurrencyCatalog {
    private static let countryCurrencies: [String: String] = {
        guard let url = Bundle.module.url(forResource: "web-defaults", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let defaults = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let currencies = defaults["currencies"] as? [String: String] else { return [:] }
        return currencies
    }()

    public static let supportedCodes = Array(Set(countryCurrencies.values)).sorted()
    public static let countryNames = countryCurrencies.keys.sorted {
        $0.compare($1, locale: Locale(identifier: "ko_KR")) == .orderedAscending
    }

    public static func code(forCountry country: String) -> String? {
        countryCurrencies[country.trimmingCharacters(in: .whitespacesAndNewlines)]
    }

    public static func travelCode(forCountry country: String, savedCode: String? = nil) -> String {
        code(forCountry: country) ?? normalizedCode(savedCode) ?? "USD"
    }

    public static func normalizedCode(_ raw: String?) -> String? {
        guard let code = raw?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              code.utf8.count == 3, code.utf8.allSatisfy({ (65...90).contains($0) }) else { return nil }
        return code
    }
}
