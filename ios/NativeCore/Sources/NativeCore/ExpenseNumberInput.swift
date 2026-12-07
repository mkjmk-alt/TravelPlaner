import Foundation

public enum ExpenseNumberInput {
    public struct Edit {
        public let raw: String
        public let display: String
        public let caret: Int
    }

    public static func display(_ raw: String) -> String {
        var plain = plainReplacement(raw, decimalSeparator: ".") ?? raw
        if plain.range(of: #"^[0-9]+(\.[0-9]+)?[eE][+-]?[0-9]+\z"#, options: .regularExpression) != nil,
           let decimal = Decimal(string: plain, locale: Locale(identifier: "en_US_POSIX")) {
            plain = NSDecimalNumber(decimal: decimal).stringValue
        }
        guard plain.range(of: #"^[0-9]*(\.[0-9]*)?\z"#, options: .regularExpression) != nil else { return raw }
        let parts = plain.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard let whole = parts.first else { return raw }
        let grouped = whole.reversed().enumerated().reduce(into: [Character]()) { result, digit in
            if digit.offset != 0 && digit.offset.isMultiple(of: 3) { result.append(",") }
            result.append(digit.element)
        }
        let integer = String(grouped.reversed())
        return parts.count == 2 ? integer + "." + parts[1] : integer
    }

    public static func edit(
        display: String, range: NSRange, replacement: String,
        allowsFraction: Bool, decimalSeparator: String = ".", caret: Int? = nil
    ) -> Edit? {
        guard let selection = Range(range, in: display),
              let inserted = plainReplacement(replacement, decimalSeparator: decimalSeparator) else { return nil }

        var before = String(display[..<selection.lowerBound]).replacingOccurrences(of: ",", with: "")
        var after = String(display[selection.upperBound...]).replacingOccurrences(of: ",", with: "")
        if replacement.isEmpty && display[selection] == "," {
            if caret == range.location && !after.isEmpty {
                after.removeFirst()
            } else if !before.isEmpty {
                before.removeLast()
            }
        }

        let raw = before + inserted + after
        let pattern = allowsFraction ? #"^[0-9]*(\.[0-9]*)?\z"# : #"^[0-9]*\z"#
        guard raw.range(of: pattern, options: .regularExpression) != nil else { return nil }

        let formatted = Self.display(raw)
        var position = 0
        var remaining = before.count + inserted.count
        for character in formatted {
            if remaining == 0 { break }
            position += 1
            if character != "," { remaining -= 1 }
        }
        return Edit(raw: raw, display: formatted, caret: position)
    }

    private static func plainReplacement(_ replacement: String, decimalSeparator: String) -> String? {
        let value = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        if value == decimalSeparator { return "." }
        if value.contains(","),
           value.range(of: #"^[0-9]{1,3}(,[0-9]{3})+(\.[0-9]*)?\z"#, options: .regularExpression) != nil {
            return value.replacingOccurrences(of: ",", with: "")
        }
        if decimalSeparator == ",",
           value.range(of: #"^[0-9]*,[0-9]*\z"#, options: .regularExpression) != nil {
            return value.replacingOccurrences(of: ",", with: ".")
        }
        return value.contains(",") ? nil : value
    }
}
