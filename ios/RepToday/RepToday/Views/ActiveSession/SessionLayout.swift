import SwiftUI

/// How the session's screens use the size they are given.
///
/// A phone, or an iPad window as narrow as one, keeps the phone's column exactly. A bigger screen is
/// watched from a distance, so the Trainer, the type and the timer grow with it: stacked in one centered
/// column when the screen is taller than it is wide, and side by side (the Trainer left, the words and
/// timer right) when it is wider.
struct SessionLayout: Equatable {
    enum Arrangement: Equatable { case phone, column, sideBySide }

    let arrangement: Arrangement
    /// The width of the session's content, inside its side margins.
    let contentWidth: CGFloat

    /// The screen's width from which the session grows past the phone's layout.
    static let roomyWidth: CGFloat = 600
    /// The widest the one column and the pair of columns grow.
    static let maxColumnWidth: CGFloat = 900
    static let maxPairWidth: CGFloat = 1280
    /// The gap between the pair's columns, and the share of the rest the Trainer takes.
    static let pairSpacing: CGFloat = Theme.Spacing.xl
    static let stageShare: CGFloat = 0.6

    /// `width` and `height` are the player's; unmeasured (infinite) they give the phone's layout.
    init(width: CGFloat, height: CGFloat) {
        let available = width - 2 * Theme.Spacing.screenMargin
        guard width.isFinite, width >= Self.roomyWidth else {
            arrangement = .phone
            contentWidth = available
            return
        }
        if height.isFinite, width > height {
            arrangement = .sideBySide
            contentWidth = min(available, Self.maxPairWidth)
        } else {
            arrangement = .column
            contentWidth = min(available, Self.maxColumnWidth)
        }
    }

    var isRoomy: Bool { arrangement != .phone }

    /// The Trainer stage's width, and the width of the words and the timer.
    var stageWidth: CGFloat {
        arrangement == .sideBySide ? (contentWidth - Self.pairSpacing) * Self.stageShare : contentWidth
    }
    var wordsWidth: CGFloat {
        arrangement == .sideBySide ? (contentWidth - Self.pairSpacing) * (1 - Self.stageShare) : contentWidth
    }

    /// The tallest the stage draws: a phone's fixed cap, or on a roomy screen whatever its poses need.
    var maxStageHeight: CGFloat {
        let natural = ExerciseDemoView.naturalHeight(width: stageWidth)
        return isRoomy ? natural : min(natural, ExerciseDemoView.height)
    }

    /// The running timer's numeral size, or `nil` for the phone's own sizes. One column gives the timer a
    /// share of the body's height; side by side it takes what the words above it (`wordsHeight`) leave.
    /// Either way the widest time it shows (four digits in its last-seconds form) fits its column.
    func timerSize(bodyHeight: CGFloat, wordsHeight: CGFloat) -> CGFloat? {
        guard isRoomy, bodyHeight.isFinite else { return nil }
        let byWidth = wordsWidth / Self.timerWidthRatio
        let byHeight = arrangement == .column
            ? bodyHeight * Self.columnTimerShare
            : (bodyHeight - wordsHeight - Self.timerChromeHeight) / WorkoutTimerView.lineHeightRatio
        return min(Self.timerSizeRange.upperBound, max(Self.timerSizeRange.lowerBound, min(byWidth, byHeight)))
    }

    /// The smallest and largest running numerals on a roomy screen.
    static let timerSizeRange: ClosedRange<CGFloat> = 96...300
    /// The running numerals' share of the one column's height.
    private static let columnTimerShare: CGFloat = 0.21
    /// The widest time's width as a multiple of the running numeral size.
    private static let timerWidthRatio: CGFloat = 2.3
    /// The timer's label, bar and gaps, and the gap above it.
    private static let timerChromeHeight: CGFloat = 100

    /// The movement's name and target in type that carries across a room.
    var nameFont: ThemeFont {
        switch arrangement {
        case .phone: return Theme.Typography.largeTitle
        case .column: return ThemeFont(Theme.Typography.FontName.display, size: 52, relativeTo: .largeTitle)
        case .sideBySide: return ThemeFont(Theme.Typography.FontName.display, size: 40, relativeTo: .largeTitle)
        }
    }
    var targetFont: ThemeFont {
        switch arrangement {
        case .phone: return Theme.Typography.target
        case .column: return ThemeFont(Theme.Typography.FontName.display, size: 46, relativeTo: .title)
        case .sideBySide: return ThemeFont(Theme.Typography.FontName.display, size: 34, relativeTo: .title)
        }
    }
    /// The round tracker's and the coaching line's type.
    var trackerFont: ThemeFont { isRoomy ? Theme.Typography.title : Theme.Typography.calloutSemiBold }
    var cueFont: ThemeFont { isRoomy ? Theme.Typography.body : Theme.Typography.callout }
    /// The round tracker's dots.
    var pipSize: CGFloat { isRoomy ? 20 : 14 }
}
