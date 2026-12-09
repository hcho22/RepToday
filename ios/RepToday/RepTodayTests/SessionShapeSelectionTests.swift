import XCTest
@testable import RepToday

/// Tests pipeline Step 1 of the deterministic engine (US-C01): selecting the session shape from the
/// user's requested minutes across the 5-30 range (ADR-0027).
///
/// Step 1 is a total, pure function of the minutes alone, so the suite pins the lengths on offer
/// (5/10/15/20/30), the exact boundaries (10, 20), clamping to the supported range (30 is the
/// ceiling), determinism, and the mapping from the engine-internal
/// `SessionShapeTemplate` back to the canonical `SessionShape` stored on a `Workout`.
final class SessionShapeSelectionTests: XCTestCase {

    // MARK: - Documented quick-start values

    func testFiveMinutesIsSingleFocus() {
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 5), .singleFocus)
    }

    func testTenMinutesIsSingleFocus() {
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 10), .singleFocus)
    }

    func testFifteenMinutesIsBlendLight() {
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 15), .blendLight)
    }

    func testTwentyMinutesIsBlendLight() {
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 20), .blendLight)
    }

    func testThirtyMinutesIsBlendFull() {
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 30), .blendFull)
    }

    // MARK: - Boundaries (10, 20)

    /// The single-focus / blend boundary: 10 stays single-focus, 11 tips into a light blend.
    func testSingleFocusToBlendLightBoundary() {
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 10), .singleFocus)
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 11), .blendLight)
    }

    /// The light / full boundary: 20 stays light, 21 tips into a full blend.
    func testBlendLightToBlendFullBoundary() {
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 20), .blendLight)
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 21), .blendFull)
    }

    // MARK: - Full supported range sweep (5-30)

    /// The supported range is the one owner's (`SessionLength.range`), 5-30.
    func testTheSupportedRangeIsFiveToThirty() {
        XCTAssertEqual(SessionShapeTemplate.supportedRange, 5...30)
        XCTAssertEqual(SessionShapeTemplate.supportedRange, SessionLength.range)
        XCTAssertEqual(SessionShapeTemplate.allCases, [.singleFocus, .blendLight, .blendFull])
    }

    /// Every supported minute resolves to exactly the documented band, with no gaps.
    func testEverySupportedMinuteFallsInTheExpectedBand() {
        for minutes in 5...30 {
            let expected: SessionShapeTemplate
            switch minutes {
            case ...10: expected = .singleFocus
            case 11...20: expected = .blendLight
            default: expected = .blendFull
            }
            XCTAssertEqual(
                SessionShapeTemplate.select(requestedMinutes: minutes),
                expected,
                "\(minutes) min mapped to the wrong session shape"
            )
        }
    }

    // MARK: - Clamping outside the supported range

    /// Requests below 5 clamp up to the single-focus floor rather than trapping.
    func testBelowRangeClampsToSingleFocus() {
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 5), .singleFocus)
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 1), .singleFocus)
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 0), .singleFocus)
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: -30), .singleFocus)
    }

    /// Requests above 30 clamp down to the full-blend ceiling rather than trapping.
    func testAboveRangeClampsToBlendFull() {
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 31), .blendFull)
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 45), .blendFull)
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 60), .blendFull)
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 120), .blendFull)
    }

    // MARK: - Determinism

    /// Same input always yields the same shape - the function is pure (no profile/history/clock).
    func testSelectionIsDeterministic() {
        for minutes in SessionLength.choices {
            let first = SessionShapeTemplate.select(requestedMinutes: minutes)
            for _ in 0..<50 {
                XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: minutes), first)
            }
        }
    }

    // MARK: - Mapping to the canonical SessionShape

    func testTemplateMapsToCanonicalShape() {
        XCTAssertEqual(SessionShapeTemplate.singleFocus.shape, .singleFocus)
        XCTAssertEqual(SessionShapeTemplate.blendLight.shape, .blend)
        XCTAssertEqual(SessionShapeTemplate.blendFull.shape, .blend)
    }

    /// Only the single-focus band produces a single-focus `Workout`; every blend collapses
    /// to the canonical `.blend` shape.
    func testSelectedShapeMatchesSelectedTemplate() {
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 8).shape, .singleFocus)
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 15).shape, .blend)
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 25).shape, .blend)
        XCTAssertEqual(SessionShapeTemplate.select(requestedMinutes: 30).shape, .blend)
    }
}
