import SwiftUI

// How a screen uses a display bigger than a phone's. The iPhone is portrait only and at most 440 pt wide,
// so nothing here changes an iPhone screen.

// MARK: - Readable column

extension View {
    /// The column a screen's content sits in: the 20 pt screen margin, and no wider than
    /// `Theme.Spacing.readableWidth`, centered, once the screen is wider than that (an iPad). Every main
    /// screen takes its side margin from here, pinned buttons included, so they line up.
    ///
    /// `alignment` places content narrower than the column.
    func screenColumn(maxWidth: CGFloat = Theme.Spacing.readableWidth, alignment: Alignment = .leading) -> some View {
        padding(.horizontal, Theme.Spacing.screenMargin)
            .frame(maxWidth: maxWidth + 2 * Theme.Spacing.screenMargin, alignment: alignment)
            .frame(maxWidth: .infinity)
    }

    /// Keeps the screen clear of the window buttons iPadOS draws over a resizable window's top-left
    /// corner. See `WindowControlsClearance`.
    func clearsWindowControls() -> some View {
        modifier(WindowControlsClearance())
    }
}

/// A scrolling screen body that a tall, wide screen (an iPad) centers between its top and its pinned
/// controls, instead of leaving the lower half empty under a phone's worth of content. A compact width
/// keeps it at the top, as on an iPhone.
struct CenteringScrollView<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            content
                .frame(minHeight: horizontalSizeClass == .regular ? height : nil)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }
}

/// The side margin that gives a full-width scrolling container (a `List`) the readable column.
enum ReadableColumn {
    static func sideMargin(in width: CGFloat) -> CGFloat {
        max(Theme.Spacing.screenMargin, (width - Theme.Spacing.readableWidth) / 2)
    }
}

// MARK: - Window controls

/// Adds top safe area to a screen with no navigation bar, so its first line starts below the red, yellow
/// and green buttons of an iPad window (iPadOS 26). A navigation bar already moves its own buttons aside.
///
/// The space is only what the window's corner takes beyond the safe area already there: nothing on a
/// full-screen iPad, under a tab bar at the top, or on an iPhone.
private struct WindowControlsClearance: ViewModifier {
    @State private var extra: CGFloat = 0

    func body(content: Content) -> some View {
        if #available(iOS 26, *), DeviceWording.current.isPad {
            content
                .safeAreaPadding(.top, extra)
                .background {
                    // Outside the padding above, so the measurement never includes what it adds.
                    GeometryReader { proxy in
                        Color.clear
                            .onChange(of: proxy.containerCornerInsets.topLeading.height - proxy.safeAreaInsets.top, initial: true) { _, value in
                                extra = max(0, value)
                            }
                    }
                }
        } else {
            content
        }
    }
}
