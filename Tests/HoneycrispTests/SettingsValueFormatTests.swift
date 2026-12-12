import XCTest

@testable import Honeycrisp

final class SettingsValueFormatTests: XCTestCase {
    func testEmKeepsQuarterSteps() {
        XCTAssertEqual(SettingsValueFormat.em(1.0), "1.0 em")
        XCTAssertEqual(SettingsValueFormat.em(0.25), "0.25 em")
        XCTAssertEqual(SettingsValueFormat.em(1.25), "1.25 em")
        XCTAssertEqual(SettingsValueFormat.em(1.75), "1.75 em")
        XCTAssertEqual(SettingsValueFormat.em(2.75), "2.75 em")
        XCTAssertEqual(SettingsValueFormat.em(0.5), "0.5 em")
        XCTAssertEqual(SettingsValueFormat.em(0), "0.0 em")
        XCTAssertEqual(SettingsValueFormat.em(3), "3.0 em")
    }

    func testEmHandlesNonFinite() {
        XCTAssertEqual(SettingsValueFormat.em(.nan), "0.0 em")
        XCTAssertEqual(SettingsValueFormat.em(.infinity), "0.0 em")
    }

    func testLineHeightLabelKeepsTwoDecimals() {
        XCTAssertEqual(SettingsValueFormat.lineHeight(1.6), "1.6")
        XCTAssertEqual(SettingsValueFormat.lineHeight(1.65), "1.65")
        XCTAssertEqual(SettingsValueFormat.lineHeight(.nan), "0.0")
    }

    func testPxLabel() {
        XCTAssertEqual(SettingsValueFormat.px(700), "700px")
        XCTAssertEqual(SettingsValueFormat.px(16.4), "16px")
        XCTAssertEqual(SettingsValueFormat.px(.nan), "0px")
    }

    func testParseNumberIgnoresUnitsAndAcceptsCommaDecimal() {
        XCTAssertEqual(SettingsValueFormat.parseNumber("700px"), 700)
        XCTAssertEqual(SettingsValueFormat.parseNumber(" 1.25 em "), 1.25)
        XCTAssertEqual(SettingsValueFormat.parseNumber("1,5"), 1.5)
        XCTAssertEqual(SettingsValueFormat.parseNumber("-4"), -4)
    }

    func testParseNumberRejectsTextAndNonFinite() {
        XCTAssertNil(SettingsValueFormat.parseNumber(""))
        XCTAssertNil(SettingsValueFormat.parseNumber("Book"))
        XCTAssertNil(SettingsValueFormat.parseNumber("nan"))
        XCTAssertNil(SettingsValueFormat.parseNumber("inf"))
    }

    func testLineHeightRangeMatchesSanitizer() {
        XCTAssertEqual(ReaderCSSSanitizer.lineHeightRange, 1.2...2.4)
        XCTAssertEqual(ReaderCSSSanitizer.lineHeight(1.0), 1.2)
        XCTAssertEqual(ReaderCSSSanitizer.lineHeight(3.0), 2.4)
        XCTAssertEqual(ReaderCSSSanitizer.lineHeight(1.8), 1.8)
    }
}
