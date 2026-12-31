import SwiftUI

extension View {
    /// Sets `day` to `today` each time the app comes to the front.
    ///
    /// iOS can keep the app in memory overnight, and coming back then neither launches it nor makes a screen
    /// appear again. So a screen that shows today keys its `.task(id:)` on `day`, which loads it again on a
    /// later day and leaves it alone on the same one.
    func followsCurrentDay(_ day: Binding<String>, today: @escaping () -> String) -> some View {
        modifier(CurrentDayFollower(day: day, today: today))
    }
}

private struct CurrentDayFollower: ViewModifier {
    @Binding var day: String
    let today: () -> String

    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.onChange(of: scenePhase) { _, phase in
            if phase == .active { day = today() }
        }
    }
}
