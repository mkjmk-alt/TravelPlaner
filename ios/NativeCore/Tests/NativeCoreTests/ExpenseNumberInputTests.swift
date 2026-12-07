import XCTest
@testable import NativeCore

final class ExpenseNumberInputTests: XCTestCase {
    func testGroupingKeepsDecimalTextAndSupportsPastingFormattedNumbers() throws {
        XCTAssertEqual(ExpenseNumberInput.display("1000000.050"), "1,000,000.050")
        XCTAssertEqual(ExpenseNumberInput.display("1234."), "1,234.")
        XCTAssertEqual(ExpenseNumberInput.display("1e-6"), "0.000001")

        let pasted = try XCTUnwrap(ExpenseNumberInput.edit(
            display: "", range: NSRange(location: 0, length: 0), replacement: " 1,234.50 ",
            allowsFraction: true
        ))
        XCTAssertEqual(pasted.raw, "1234.50")
        XCTAssertEqual(pasted.display, "1,234.50")
        XCTAssertEqual(pasted.caret, 8)
        XCTAssertNil(ExpenseNumberInput.edit(display: "", range: NSRange(location: 0, length: 0),
                                            replacement: "1.234,50", allowsFraction: true))
        XCTAssertNil(ExpenseNumberInput.edit(display: "", range: NSRange(location: 0, length: 0),
                                            replacement: "10.50", allowsFraction: false))

        let commaDecimal = try XCTUnwrap(ExpenseNumberInput.edit(
            display: "1,234", range: NSRange(location: 5, length: 0), replacement: ",",
            allowsFraction: true, decimalSeparator: ","
        ))
        XCTAssertEqual(commaDecimal.raw, "1234.")
        XCTAssertEqual(commaDecimal.display, "1,234.")
    }

    func testMidValueEditAndBackspaceAcrossGroupingSeparatorKeepCaret() throws {
        let middle = try XCTUnwrap(ExpenseNumberInput.edit(
            display: "1,234", range: NSRange(location: 3, length: 0), replacement: "8",
            allowsFraction: false
        ))
        XCTAssertEqual(middle.raw, "12834")
        XCTAssertEqual(middle.display, "12,834")
        XCTAssertEqual(middle.caret, 4)

        let backspace = try XCTUnwrap(ExpenseNumberInput.edit(
            display: "1,234", range: NSRange(location: 1, length: 1), replacement: "",
            allowsFraction: false, caret: 2
        ))
        XCTAssertEqual(backspace.display, "234")
        XCTAssertEqual(backspace.caret, 0)
    }
}
