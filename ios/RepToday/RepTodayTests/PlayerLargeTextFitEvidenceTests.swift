import XCTest
import SwiftUI
@testable import RepToday

/// The workout player and its rest overlay at every Dynamic Type size on the smallest supported screen
/// (375x667 pt, an iPhone SE), in light and dark.
///
/// Hosts the **production** `ActiveSessionView` over real catalog movements and asserts on the live
/// accessibility tree that every control is on screen, overlaps no other control, never breaks a word
/// of its title in two, and - where the player's secondary controls move into its scrolling column at
/// large sizes - is reached by scrolling it. At the default size the secondary row keeps its single
/// row and the rest controls sit side by side, as they always have. A PNG per state, size and
/// appearance goes under `artifacts/reports/player-large-text/` when run with
/// `REPTODAY_WRITE_EVIDENCE=1` (a temporary directory otherwise).
@MainActor
final class PlayerLargeTextFitEvidenceTests: XCTestCase {

    private let story = "player-large-text"
    /// An iPhone SE (3rd generation): 375x667 pt, a 20 pt status bar, no home indicator.
    private static let smallPhone = Phone(name: "375x667", size: CGSize(width: 375, height: 667), safeArea: UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0))
    /// An iPhone 16: 402x874 pt, a 62 pt status bar and a 34 pt home indicator.
    private static let roomyPhone = Phone(name: "402x874", size: CGSize(width: 402, height: 874), safeArea: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0))
    /// The phone hosted now; every test but the timer-placement ones runs on the small one.
    private var phone = PlayerLargeTextFitEvidenceTests.smallPhone
    private var screen: CGSize { phone.size }
    private var statusBar: CGFloat { phone.safeArea.top }
    private var window: UIWindow?

    private let sizes: [DynamicTypeSize] = [.large, .xLarge, .xxxLarge, .accessibility1, .accessibility3, .accessibility5]
    private let styles: [UIUserInterfaceStyle] = [.light, .dark]
    /// The sizes a PNG is kept for: the default and the largest.
    private let captured: Set<DynamicTypeSize> = [.large, .accessibility5]

    /// The secondary controls by accessibility label, with the title each one shows.
    private let secondaryTitles: [String: String] = [
        "More time": ActiveSessionView.moreTimeTitle,
        "Swap this exercise": "Swap",
        "Complete set": "Complete set",
        "Finish exercise": "Finish exercise",
        "Skip this exercise": "Skip",
    ]

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    // MARK: - Player

    /// A rep-based set: Done pinned, + More time / Swap / Skip in the secondary row.
    func testWorkWindowControlsFitAtEveryTextSize() throws {
        let session = workout([("Strength", .strength, [try prescription("push_wall", sets: 2), try prescription("squat_bodyweight", sets: 2)])])
        try assertPlayerFits(session, primary: "Done", ring: "Work window, ", name: "work-window")
    }

    /// A running training hold on a non-final set: the widest secondary row - + More time, Swap,
    /// Complete set and Skip.
    func testRunningHoldControlsFitAtEveryTextSize() throws {
        let session = workout([("Strength", .strength, [try prescription("core_forearm_plank", sets: 2), try prescription("push_wall", sets: 2)])])
        try assertPlayerFits(session, primary: "Stop hold", ring: "Hold, ", name: "running-hold")
    }

    /// The same widest row with Bold Text on, which draws every title heavier: the controls still fit,
    /// apart and with no word broken, at the sizes where the row and the column trade places.
    func testRunningHoldControlsFitWithBoldText() throws {
        let session = workout([("Strength", .strength, [try prescription("core_forearm_plank", sets: 2), try prescription("push_wall", sets: 2)])])
        try assertPlayerFits(session, primary: "Stop hold", ring: "Hold, ", name: "running-hold-bold",
                             sizes: [.xxxLarge, .accessibility1, .accessibility2, .accessibility3], styles: [.light], weight: .bold)
    }

    /// Stopping a running hold never moves the controls: the primary action stays where it was (now
    /// "Start hold") and every secondary control stays in the pinned row or the column it was in, so
    /// a second tap lands on what the user meant rather than on a control that slid under the thumb.
    func testStoppingAHoldNeverMovesTheControls() throws {
        let session = workout([("Strength", .strength, [try prescription("core_forearm_plank", sets: 2), try prescription("push_wall", sets: 2)])])
        for size in [DynamicTypeSize.accessibility1, .accessibility2, .accessibility3, .accessibility5] {
            let engine = OnDeviceWorkoutEngine(exerciseService: try MockExerciseService())
            host(ActiveSessionView(workout: session, workoutEngine: engine, user: user()), .light, size: size)
            XCTAssertTrue(pump(until: { self.labels().contains("Stop hold") }, timeout: 5), "\(size): no running hold; \(labels())")
            HostedSurface.pumpUntilStill(upTo: 0.5)
            scrollPlayerToEnd()
            let running = try XCTUnwrap(frame(of: "Stop hold"))
            let inRowWhileRunning = rowMembership(below: running)

            activate("Stop hold")
            XCTAssertTrue(pump(until: { self.labels().contains("Start hold") }, timeout: 5), "\(size): the hold did not stop; \(labels())")
            HostedSurface.pumpUntilStill(upTo: 0.5)
            scrollPlayerToEnd()
            let stopped = try XCTUnwrap(frame(of: "Start hold"))
            XCTAssertEqual(stopped.minY, running.minY, accuracy: 0.5, "\(size): the primary action moved when the hold stopped")
            let inRowWhenStopped = rowMembership(below: stopped)
            for (label, wasInRow) in inRowWhileRunning {
                guard let isInRow = inRowWhenStopped[label] else { continue }
                XCTAssertEqual(isInRow, wasInRow, "\(size): \"\(label)\" moved between the pinned row and the column when the hold stopped")
            }
        }
    }

    /// The controls are measured at the width SwiftUI actually draws their titles - the quiet actions'
    /// type and the rest screen's button type, with Bold Text off and on - so the row-or-column choice
    /// and each column's minimum account for the heavier cut Bold Text draws.
    func testMeasurementMatchesWhatSwiftUIDraws() {
        let text = "Skip rest Complete"
        for size in sizes {
            for (font, style) in [(Theme.Typography.quietAction, ActiveSessionView.MeasuredStyle.quietAction), (Theme.Typography.sessionSecondaryButton, .sessionSecondaryButton)] {
                for weight in [LegibilityWeight.regular, .bold] {
                    let drawn = UIHostingController(rootView: Text(text).font(font).fixedSize()
                        .environment(\.dynamicTypeSize, size).environment(\.legibilityWeight, weight))
                        .sizeThatFits(in: CGSize(width: 10_000, height: 10_000)).width
                    let measured = ActiveSessionView.textWidth(text, style: style, size: size, weight: weight)
                    XCTAssertGreaterThanOrEqual(measured, drawn - 0.01, "\(size) \(style) \(weight): measured narrower than drawn")
                    XCTAssertLessThan(measured - drawn, 1.5, "\(size) \(style) \(weight): measured wider than drawn")
                }
                XCTAssertGreaterThan(ActiveSessionView.textWidth(text, style: style, size: size, weight: .bold),
                                     ActiveSessionView.textWidth(text, style: style, size: size, weight: nil),
                                     "\(size) \(style): Bold Text measures no wider than regular")
            }
        }
    }

    /// At every accessibility text size the exercise screen opens with its workout timer whole and
    /// above the pinned Done, with no scrolling, on a small and a roomy phone (DESIGN `Z2-Exercise-AX`):
    /// the stage, the title row and the round tracker give way, never the timer.
    func testWorkWindowTimerOpensAboveDoneAtAccessibilitySizes() throws {
        for id in ["push_wall", "hinge_long_lever_bridge"] {
            let session = workout([("Strength", .strength, [try prescription(id, sets: 4), try prescription("squat_bodyweight", sets: 4)])])
            try assertTimerOpensAbovePrimary(session, primary: "Done", ring: "Work window, ", name: id)
        }
    }

    /// The same for a running hold above Stop hold - a training hold and a per-side warm-up stretch,
    /// whose round tracker carries its side line too.
    func testRunningHoldTimerOpensAboveStopHoldAtAccessibilitySizes() throws {
        let plank = workout([("Strength", .strength, [try prescription("core_forearm_plank", sets: 4), try prescription("push_wall", sets: 4)])])
        try assertTimerOpensAbovePrimary(plank, primary: "Stop hold", ring: "Hold, ", name: "core_forearm_plank")
        let stretch = workout([("Warm-up", .mobility, [try prescription("mobility_kneeling_hip_flexor", sets: 1)]),
                               ("Strength", .strength, [try prescription("push_wall", sets: 2)])])
        try assertTimerOpensAbovePrimary(stretch, primary: "Stop hold", ring: "Hold, ", name: "mobility_kneeling_hip_flexor")
    }

    private func assertTimerOpensAbovePrimary(_ session: Workout, primary: String, ring: String, name: String,
                                              file: StaticString = #filePath, line: UInt = #line) throws {
        defer { phone = Self.smallPhone }
        for device in [Self.roomyPhone, Self.smallPhone] {
            phone = device
            for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
                let look = "\(name) \(device.name) \(size)"
                let engine = OnDeviceWorkoutEngine(exerciseService: try MockExerciseService())
                host(ActiveSessionView(workout: session, workoutEngine: engine, user: user()), .dark, size: size)
                XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix(ring) } }, timeout: 5),
                              "\(look): no running countdown; tree reads \(labels())", file: file, line: line)
                HostedSurface.pumpUntilStill(upTo: 0.5)

                XCTAssertEqual(scrollView()?.contentOffset.y ?? 0, 0, accuracy: 0.5, "\(look): the player opened scrolled", file: file, line: line)
                // Found by its prefix: the label carries the remaining seconds, which change as it runs.
                let timer = try XCTUnwrap(frame(where: { $0.hasPrefix(ring) }), "\(look): no timer; tree reads \(labels())", file: file, line: line)
                let pinned = try XCTUnwrap(frame(of: primary), "\(look): no \(primary)", file: file, line: line)
                let visible = try XCTUnwrap(visibleScrollArea(), "\(look): no scroll area", file: file, line: line)
                XCTAssertLessThanOrEqual(timer.maxY, pinned.minY + 0.5, "\(look): the timer at \(timer) runs under \(primary) at \(pinned)", file: file, line: line)
                XCTAssertTrue(visible.insetBy(dx: 0, dy: -0.5).contains(timer), "\(look): the timer at \(timer) is not whole in the visible column \(visible)", file: file, line: line)
                if size == .accessibility5 { try capture("timer-above-\(primary == "Done" ? "done" : "stop-hold")-\(name)-\(device.name)", .dark) }
            }
        }
    }

    /// For each secondary control, with the player scrolled to its end, whether it sits in the pinned
    /// row below `primary` rather than in the scrolling column.
    private func rowMembership(below primary: CGRect) -> [String: Bool] {
        let tree = elements()
        return Dictionary(uniqueKeysWithValues: secondaryTitles.keys.compactMap { label in
            frame(of: label, in: tree).map { (label, $0.minY >= primary.maxY - 0.5) }
        })
    }

    private func assertPlayerFits(_ session: Workout, primary: String, ring: String, name: String,
                                  sizes: [DynamicTypeSize]? = nil, styles: [UIUserInterfaceStyle]? = nil,
                                  weight: LegibilityWeight? = nil,
                                  file: StaticString = #filePath, line: UInt = #line) throws {
        for size in sizes ?? self.sizes {
            for style in styles ?? self.styles {
                let look = "\(size)-\(style == .dark ? "dark" : "light")"
                // A swap engine wired, so Swap is offered as it is in the app.
                let engine = OnDeviceWorkoutEngine(exerciseService: try MockExerciseService())
                host(ActiveSessionView(workout: session, workoutEngine: engine, user: user()), style, size: size, weight: weight)
                XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix(ring) } }, timeout: 5),
                              "\(look): no running countdown; tree reads \(labels())", file: file, line: line)
                HostedSurface.pumpUntilStill(upTo: 0.5) // let the card settle on its fitted height

                let opened = elements()
                let secondary = secondaryTitles.keys.filter { frame(of: $0, in: opened) != nil }
                XCTAssertTrue(secondary.contains("Swap this exercise") && secondary.count >= 3, "\(look): missing secondary controls; tree reads \(labels())", file: file, line: line)
                for label in secondary {
                    assertNoWordBreak(label, in: opened, look, file: file, line: line)
                }
                if size == .large, weight == nil {
                    let rows = Set(secondary.compactMap { frame(of: $0, in: opened)?.minY.rounded() })
                    XCTAssertEqual(rows.count, 1, "\(look): the default size keeps the secondary controls in one row", file: file, line: line)
                }
                if captured.contains(size) { try capture("\(name)-\(look)", style) }

                // Scrolled to the end, every control - the pinned ones and any the column carries - is
                // on screen, whole, and clear of every other.
                scrollPlayerToEnd()
                let scrolled = elements()
                let controls = ["End session", "Pause session", primary] + secondary
                assertOnScreenAndApart(controls, in: scrolled, look, file: file, line: line)
                if let visible = visibleScrollArea(), let pinned = frame(of: primary, in: scrolled) {
                    for label in secondary {
                        guard let control = frame(of: label, in: scrolled) else { continue }
                        let inColumn = visible.insetBy(dx: 0, dy: -0.5).contains(control)
                        let inPinnedRow = control.minY >= pinned.maxY - 0.5
                        XCTAssertTrue(inColumn || inPinnedRow,
                                      "\(look): \"\(label)\" is cut by the scroll area's edge at \(control)", file: file, line: line)
                    }
                }
                if size == .accessibility5 {
                    try capture("\(name)-\(look)-scrolled", style)
                }
            }
        }
    }

    // MARK: - Rest overlay

    /// The rest overlay keeps its top bar, + 15s and Skip rest on screen and apart at every size, with
    /// neither title cut, and Skip rest works the way VoiceOver activates it.
    func testRestControlsFitAtEveryTextSize() throws {
        try assertRestFits()
    }

    /// The same with Bold Text on, which draws the rest titles a weight heavier: each button is still
    /// at least as wide as its heavier one-line title, so the controls stack before a title would wrap.
    func testRestControlsFitWithBoldText() throws {
        try assertRestFits(sizes: [.xxxLarge, .accessibility1, .accessibility2, .accessibility3], styles: [.light], weight: .bold)
    }

    private func assertRestFits(sizes: [DynamicTypeSize]? = nil, styles: [UIUserInterfaceStyle]? = nil,
                                weight: LegibilityWeight? = nil) throws {
        let session = workout([("Strength", .strength, [try prescription("push_wall", sets: 2), try prescription("squat_bodyweight", sets: 2)])])
        for size in sizes ?? self.sizes {
            for style in styles ?? self.styles {
                let look = "\(size)-\(style == .dark ? "dark" : "light")\(weight == .bold ? "-bold" : "")"
                host(ActiveSessionView(workout: session, user: user()), style, size: size, weight: weight)
                XCTAssertTrue(pump(until: { self.labels().contains("Done") }, timeout: 5), "\(look): \(labels())")
                activate("Done")
                XCTAssertTrue(pump(until: { self.labels().contains("Skip rest") }, timeout: 5), "\(look): no rest; \(labels())")
                HostedSurface.pumpUntilStill(upTo: 0.5)

                let extend = "Extend rest by \(ActiveSessionViewModel.restExtension) seconds"
                let tree = elements()
                assertOnScreenAndApart(["End session", "Pause session", extend, "Skip rest"], in: tree, look)
                if let skip = frame(of: "Skip rest", in: tree), let more = frame(of: extend, in: tree) {
                    for (control, title) in [(skip, "Skip rest"), (more, "+\(ActiveSessionViewModel.restExtension)s")] {
                        let needed = ActiveSessionView.textWidth(title, style: .sessionSecondaryButton, size: size, weight: weight)
                        XCTAssertGreaterThanOrEqual(control.width, needed, "\(look): \"\(title)\" is wider than its button", file: #filePath, line: #line)
                    }
                    if size == .large, weight == nil {
                        XCTAssertEqual(skip.minY, more.minY, accuracy: 0.5, "\(look): the default size keeps the rest controls side by side")
                    }
                }
                if captured.contains(size), weight == nil { try capture("rest-\(look)", style) }

                activate("Skip rest")
                XCTAssertTrue(pump(until: { !self.labels().contains("Skip rest") }, timeout: 5),
                              "\(look): Skip rest did not end the rest; tree reads \(labels())")
            }
        }
    }

    // MARK: - Assertions

    /// Every control is inside the screen below the status bar and overlaps no other.
    private func assertOnScreenAndApart(_ labels: [String], in tree: [NSObject], _ look: String, file: StaticString = #filePath, line: UInt = #line) {
        let frames = labels.compactMap { label in frame(of: label, in: tree).map { (label, $0) } }
        XCTAssertEqual(frames.count, labels.count, "\(look): missing controls; tree reads \(self.labels())", file: file, line: line)
        for (label, control) in frames {
            XCTAssertGreaterThanOrEqual(control.minY, statusBar - 0.5, "\(look): \"\(label)\" runs above the screen at \(control)", file: file, line: line)
            XCTAssertLessThanOrEqual(control.maxY, screen.height + 0.5, "\(look): \"\(label)\" runs below the screen at \(control)", file: file, line: line)
        }
        for (index, (label, control)) in frames.enumerated() {
            for (otherLabel, other) in frames[(index + 1)...] {
                let overlap = control.intersection(other)
                XCTAssertTrue(overlap.isNull || overlap.width < 0.5 || overlap.height < 0.5,
                              "\(look): \"\(label)\" overlaps \"\(otherLabel)\"", file: file, line: line)
            }
        }
    }

    /// A secondary control is at least as wide as the longest word of its title, so the word is never
    /// broken across lines.
    private func assertNoWordBreak(_ label: String, in tree: [NSObject], _ look: String, file: StaticString, line: UInt) {
        guard let control = frame(of: label, in: tree), let title = secondaryTitles[label] else { return }
        let longest = ActiveSessionView.longestWordWidth(title, size: hostedSize, weight: hostedWeight)
        XCTAssertGreaterThanOrEqual(control.width, longest - 0.01, "\(look): \"\(title)\" breaks a word in its \(control.width) pt control", file: file, line: line)
    }

    // MARK: - Fixtures

    /// A phone the player is hosted on: its screen and its safe area.
    private struct Phone {
        let name: String
        let size: CGSize
        let safeArea: UIEdgeInsets
    }

    /// The Dynamic Type size of the surface hosted now.
    private var hostedSize: DynamicTypeSize = .large
    /// The legibility weight (Bold Text) of the surface hosted now.
    private var hostedWeight: LegibilityWeight?

    private func catalog() throws -> [String: Exercise] {
        let url = try XCTUnwrap(Bundle(for: AppState.self).url(forResource: "Exercises", withExtension: "json"))
        let list = try JSONDecoder().decode([Exercise].self, from: Data(contentsOf: url))
        return Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    }

    private func prescription(_ id: String, sets: Int) throws -> PrescribedExercise {
        let exercise = try XCTUnwrap(try catalog()[id], "no \(id) in the catalog")
        return PrescribedExercise(
            id: UUID(), exercise: exercise, sets: sets,
            reps: exercise.isHold ? nil : exercise.defaultReps,
            durationSeconds: exercise.isHold ? exercise.defaultDurationSeconds : nil,
            restSeconds: 30
        )
    }

    private func workout(_ blocks: [(String, ExerciseCategory, [PrescribedExercise])]) -> Workout {
        Workout(
            id: UUID(), createdAt: Date(), shape: .blend, focusPillar: nil, requestedMinutes: 15,
            wasReturn: false,
            blocks: blocks.map { WorkoutBlock(id: UUID(), title: $0.0, category: $0.1, exercises: $0.2) }
        )
    }

    private func user() -> User {
        var user = MockPersistence.sampleUser
        user.profile.sex = .female
        return user
    }

    // MARK: - Hosting

    /// Hosts `view` on the small screen at `size` and `style`.
    private func host<V: View>(_ view: V, _ style: UIUserInterfaceStyle, size: DynamicTypeSize, weight: LegibilityWeight? = nil) {
        window = nil
        hostedSize = size
        hostedWeight = weight
        let (_, hosted) = HostedSurface.host(
            view.environment(\.dynamicTypeSize, size).environment(\.legibilityWeight, weight), size: screen, settleFor: 1.5, style: style,
            emulatingSafeArea: phone.safeArea
        )
        window = hosted
    }

    private func root() -> UIView? { window?.rootViewController?.view }

    private func labels() -> [String] {
        guard let root = root() else { return [] }
        return AccessibilityTree.labels(in: root)
    }

    /// The accessibility elements of the screen as it is once still. Assertions over one screen look their
    /// labels up in one reading, because each reading waits for the screen to be still again.
    private func elements() -> [NSObject] {
        guard let root = root() else { return [] }
        return AccessibilityTree.elements(in: root)
    }

    /// An element's frame in the hosted window's own coordinates, from `tree` or a reading of its own.
    private func frame(of label: String, in tree: [NSObject]? = nil) -> CGRect? {
        frame(where: { $0 == label }, in: tree)
    }

    /// The same for the first element whose label satisfies `predicate`.
    private func frame(where predicate: (String) -> Bool, in tree: [NSObject]? = nil) -> CGRect? {
        let element = (tree ?? elements()).first { $0.accessibilityLabel.map(predicate) ?? false }
        guard let origin = window?.frame.origin, let frame = element?.accessibilityFrame else { return nil }
        return frame.offsetBy(dx: -origin.x, dy: -origin.y)
    }

    private func activate(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let root = root(), let control = AccessibilityTree.element(labeled: label, in: root) else {
            return XCTFail("no \"\(label)\" control; tree reads \(labels())", file: file, line: line)
        }
        XCTAssertTrue(control.accessibilityActivate(), "\"\(label)\" did not activate", file: file, line: line)
    }

    private func pump(until predicate: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate() { return true }
            HostedSurface.pump(for: 0.1)
        }
        return predicate()
    }

    private func scrollView() -> UIScrollView? {
        func find(in view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView { return scroll }
            return view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        return root().flatMap { find(in: $0) }
    }

    /// The player's scroll area in the hosted window's coordinates: what shows without scrolling.
    private func visibleScrollArea() -> CGRect? {
        guard let window, let scroll = scrollView() else { return nil }
        return scroll.convert(scroll.bounds, to: window)
    }

    private func scrollPlayerToEnd() {
        guard let scroll = scrollView() else { return }
        let end = max(0, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
        scroll.setContentOffset(CGPoint(x: 0, y: end), animated: false)
        HostedSurface.pumpUntilStill(upTo: 0.4)
    }

    private func capture(_ name: String, _ style: UIUserInterfaceStyle) throws {
        guard let root = root() else { return XCTFail("no hosted surface") }
        HostedSurface.pumpUntilStill(upTo: 0.3)
        let image = HostedSurface.capture(root, size: screen, afterScreenUpdates: true)
        _ = try EvidenceOutput.write(image, named: "\(name).png", for: story)
    }
}
