import SwiftUI
import XCTest
@testable import RepToday

/// The player's movement title never breaks a line inside a hyphenated name while that name's longest
/// word fits on one line, and keeps the hyphen as a break point when it does not.
final class MovementTitleRowTests: XCTestCase {
    private let font = Theme.Typography.largeTitle
    private let phoneColumn: CGFloat = 350
    private let smallPhoneColumn: CGFloat = 288

    private func shown(_ name: String, at size: DynamicTypeSize, in width: CGFloat) -> String {
        let longest = MovementTitleRow.longestWordWidth(of: name, in: font, size: size, weight: nil)
        return MovementTitleRow.shownName(name, longestWordWidth: longest, width: width)
    }

    func testAHyphenatedNameThatFitsKeepsItsHyphensAndNeverBreaksAfterOne() {
        let shown = shown("Prone Y-T-W Raises", at: .large, in: phoneColumn)
        XCTAssertEqual(shown, "Prone Y-\u{2060}T-\u{2060}W Raises")
        XCTAssertEqual(shown.replacingOccurrences(of: "\u{2060}", with: ""), "Prone Y-T-W Raises", "nothing but the joiners is added")
        XCTAssertEqual(self.shown("Bird Dog", at: .large, in: phoneColumn), "Bird Dog", "a name without a hyphen is unchanged")
    }

    func testAHyphenatedWordWiderThanTheRowStaysBreakableAtItsHyphen() {
        let word = MovementTitleRow.longestWordWidth(of: "Figure-Four", in: font, size: .accessibility5, weight: nil)
        XCTAssertGreaterThan(word, smallPhoneColumn, "at the largest text size the joined word cannot fit a small phone's column")
        XCTAssertEqual(shown("Figure-Four Glute Stretch", at: .accessibility5, in: smallPhoneColumn), "Figure-Four Glute Stretch")
    }

    func testTheJoinersFollowWhetherTheLongestWordFitsTheWidth() {
        let name = "Single-Arm Supine Floor Row"
        let longest = MovementTitleRow.longestWordWidth(of: name, in: font, size: .large, weight: nil)
        XCTAssertEqual(shown(name, at: .large, in: longest), "Single-\u{2060}Arm Supine Floor Row", "a word exactly as wide as the row fits")
        XCTAssertEqual(shown(name, at: .large, in: longest - 1), name)
        XCTAssertEqual(shown(name, at: .large, in: .infinity), "Single-\u{2060}Arm Supine Floor Row", "an unmeasured row joins")
    }
}
