import XCTest
@testable import RepToday

/// The player's movement title never breaks a line inside a hyphenated name.
final class MovementTitleRowTests: XCTestCase {
    func testAHyphenatedNameKeepsItsHyphensAndNeverBreaksAfterOne() {
        let shown = MovementTitleRow.unbreakable("Prone Y-T-W Raises")
        XCTAssertEqual(shown, "Prone Y-\u{2060}T-\u{2060}W Raises")
        XCTAssertEqual(shown.replacingOccurrences(of: "\u{2060}", with: ""), "Prone Y-T-W Raises", "nothing but the joiners is added")
        XCTAssertEqual(MovementTitleRow.unbreakable("Bird Dog"), "Bird Dog", "a name without a hyphen is unchanged")
    }
}
