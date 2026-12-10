import SwiftUI

/// A movement's name with its target in the session's color on the same baseline at the right, as the
/// exercise screen and the rest screen's next-up block both show it (DESIGN `X15-Exercise`, `X19-Rest`).
///
/// The name wraps beside the target while its longest word still fits there, so a long name takes two
/// lines with the target on its first; only when even that word cannot fit beside the target - the
/// largest text sizes - does the target drop below the name. A word is never broken across lines, not
/// even at a hyphen while it fits on one: "Prone Y-T-W Raises" wraps before "Y-T-W", never after "Y-T-"
/// (`shownName`).
struct MovementTitleRow: View {
    let name: String
    let target: String
    let nameFont: ThemeFont
    let targetFont: ThemeFont
    var nameColor: Color = Theme.Colors.textPrimary
    let targetColor: Color
    /// The width the row is laid out in; unmeasured (infinite), the target stays beside the name.
    let width: CGFloat

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight

    static let spacing = Theme.Spacing.smd

    var body: some View {
        let longestWord = Self.longestWordWidth(of: name, in: nameFont, size: dynamicTypeSize, weight: legibilityWeight)
        let nameText = Text(Self.shownName(name, longestWordWidth: longestWord, width: width))
            .font(nameFont)
            .tracking(Theme.Typography.displayTracking * nameFont.size)
            .foregroundStyle(nameColor)
        let targetText = Text(target)
            .font(targetFont)
            .monospacedDigit()
            .foregroundStyle(targetColor)

        if targetFitsBesideName(longestWord: longestWord) {
            HStack(alignment: .firstTextBaseline, spacing: Self.spacing) {
                nameText
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                targetText.fixedSize()
            }
        } else {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                // A long movement name must wrap at the largest Dynamic Type sizes rather than truncate
                // away the end of the name (US-CC14, AC3); so must a long per-side target.
                nameText.fixedSize(horizontal: false, vertical: true)
                targetText.fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// `name` with a word joiner (U+2060) after each hyphen when its longest word fits on one line of
    /// `width`, so a line never breaks inside a hyphenated word ("Y-T-W", "Push-Up", "Single-Arm") while the
    /// hyphen keeps its own glyph; when that word is wider than the row, the plain name, so the hyphen stays
    /// a break point rather than the word breaking between letters. The joiner is invisible and takes no
    /// width; the row's callers give VoiceOver the plain name.
    static func shownName(_ name: String, longestWordWidth: CGFloat, width: CGFloat) -> String {
        guard longestWordWidth <= width else { return name }
        return name.replacingOccurrences(of: "-", with: "-\u{2060}")
    }

    /// The width of `name`'s longest space-separated word (a hyphenated word counts whole) in `font`.
    static func longestWordWidth(of name: String, in font: ThemeFont, size: DynamicTypeSize,
                                 weight: LegibilityWeight?) -> CGFloat {
        name.split(separator: " ").map {
            font.width(of: String($0), size: size, weight: weight,
                       tracking: Theme.Typography.displayTracking * font.size)
        }.max() ?? 0
    }

    /// Whether the target and the name's longest word fit side by side in `width`.
    private func targetFitsBesideName(longestWord: CGFloat) -> Bool {
        guard width.isFinite else { return true }
        let targetWidth = targetFont.width(of: target, size: dynamicTypeSize, weight: legibilityWeight, tabularFigures: true)
        return longestWord + Self.spacing + targetWidth <= width
    }
}
