import XCTest
import SwiftUI
import UIKit
@testable import RepToday

/// Reviewer-visible evidence for US-SP04, the free "visible climb" surface: a Discipline-Phase user
/// sees, on the Progress tab, exactly how close they are to earning the Strength Phase - the two real
/// earn signals computed from real logs by the *same* `PhaseEvaluator` logic that gates the phase.
///
/// This drives the *production* `ProgressTabView` in a real key window over the PRD Validation Test's
/// exact shape - five sustained weeks with Push and Pull cleared and only the Squat side of Legs (Hinge
/// and Core not) - and asserts the load-bearing values on the live accessibility tree ("5 of 8 weeks",
/// "2 of 4 cleared", Legs part-way with its two sides, the two cleared foundations and the lines never
/// trained reading "not started yet"), then captures the screen to a PNG. Because the
/// view reads through the real `PhaseEvaluatorService` over the real catalog, the numbers on screen
/// are the gate's own - the deterministic parity is pinned in `PhaseEvaluatorTests`; this shows a
/// reviewer the actual pixels.
@MainActor
final class PhaseProgressEvidenceTests: XCTestCase {

    private var window: UIWindow?

    private let story = "US-SP04"

    /// A fixed Gregorian/UTC Sunday-start calendar, matching the other Progress/Phase suites so week
    /// bucketing is deterministic.
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 1
        return calendar
    }()

    private var asOf: Date {
        calendar.date(from: DateComponents(year: 2026, month: 7, day: 8, hour: 12))!
    }

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    private func date(weeksAgo: Int, dayOffset: Int = 0) -> Date {
        calendar.date(byAdding: .day, value: -(weeksAgo * 7 + dayOffset), to: asOf)!
    }

    /// A plain on-goal show-up (no exercises) - builds the sustained-consistency history.
    private func showUp(weeksAgo: Int, dayOffset: Int) -> WorkoutLog {
        WorkoutLog(
            id: UUID(), workoutId: UUID(),
            completedAt: date(weeksAgo: weeksAgo, dayOffset: dayOffset),
            requestedMinutes: 15, durationMinutes: 15, wasReturn: false,
            shape: .singleFocus, focusPillar: .strength, perceivedDifficulty: nil, exercises: []
        )
    }

    /// A log this week whose single main station clears the entry tier `exerciseId` for the user's
    /// level: four sets at the top of the range (reps, or seconds for a hold), at earned reps that had
    /// reached it (US-TD03). Uses the *real* catalog's entry exercises so the gate's own competence test
    /// clears them.
    private func clearingLog(exerciseId: String, pattern: MovementPattern, isHold: Bool) -> WorkoutLog {
        let top = RepGrammar.earnedRange(for: isHold ? .hold : .reps, level: disciplineUser().profile.fitnessLevel).upperBound
        let set = CompletedSet(reps: isHold ? nil : top, durationSeconds: isHold ? top : nil)
        return WorkoutLog(
            id: UUID(), workoutId: UUID(),
            completedAt: date(weeksAgo: 0, dayOffset: 1),
            requestedMinutes: 20, durationMinutes: 20, wasReturn: false,
            shape: .singleFocus, focusPillar: .strength, perceivedDifficulty: .justRight,
            exercises: [
                LoggedExercise(id: UUID(), exerciseId: exerciseId, pillar: .strength,
                               movementPattern: pattern, completedSets: Array(repeating: set, count: RepGrammar.setsPerStation),
                               skipped: false, role: .main,
                               earnedReps: isHold ? nil : top, earnedDurationSeconds: isHold ? top : nil)
            ]
        )
    }

    /// The validation history: five weeks of three sessions each plus the push and horizontal
    /// pull entry tiers cleared and the squat side of Legs, hinge and core untouched.
    private func validationLogs() -> [WorkoutLog] {
        var logs = (0..<5).flatMap { w in (0..<3).map { showUp(weeksAgo: w, dayOffset: $0) } }
        logs.append(clearingLog(exerciseId: "push_standard", pattern: .push, isHold: false))
        logs.append(clearingLog(exerciseId: "pull_wall_scapular_pull", pattern: .pull, isHold: false))
        logs.append(clearingLog(exerciseId: "squat_wall_sit", pattern: .squat, isHold: true))
        return logs
    }

    private func disciplineUser() -> User {
        var user = MockPersistence.sampleUser
        user.phase = .discipline
        return user
    }

    private func makeViewModel(logs: [WorkoutLog], activities: [OutsideActivity] = [], asOf: Date? = nil) -> ProgressViewModel {
        let now = asOf ?? self.asOf
        return ProgressViewModel(
            userService: MockUserService(user: disciplineUser()),
            workoutLogService: MockWorkoutLogService(logs: logs),
            outsideActivityService: InMemoryOutsideActivityService(activities: activities),
            exerciseService: try! MockExerciseService(),
            subscriptionService: MockSubscriptionService(subscription: .free),
            consistencyService: ConsistencyScoreService(now: { now }, calendar: calendar),
            now: { now },
            calendar: calendar
        )
    }

    private func labels() -> [String] {
        guard let root = window?.rootViewController?.view else { return [] }
        return AccessibilityTree.labels(in: root)
    }

    private func labelsContain(_ needle: String) -> Bool {
        labels().contains { $0.localizedCaseInsensitiveContains(needle) }
    }

    private func firstScrollView(in view: UIView) -> UIScrollView? {
        if let scrollView = view as? UIScrollView { return scrollView }
        for subview in view.subviews {
            if let found = firstScrollView(in: subview) { return found }
        }
        return nil
    }

    /// Hosts the production Progress tab over the validation history, asserts the two earn signals are
    /// on the live tree with the exact PRD numbers, and captures the screen.
    func testPhaseProgressCardShowsFiveOfEightAndTwoOfFour() async throws {
        let viewModel = makeViewModel(logs: validationLogs())
        await viewModel.load()

        // Sanity: the view model read the same numbers the gate decides on, and the user is still
        // climbing (Discipline) so the card is shown at all.
        XCTAssertEqual(viewModel.phase, .discipline)
        XCTAssertEqual(viewModel.phaseProgress?.weeksSustained, 5)
        XCTAssertEqual(viewModel.phaseProgress?.clearedFoundationCount, 2)
        XCTAssertEqual(viewModel.phaseProgress?.hasEarnedStrength, false)

        let layoutSize = CGSize(width: 393, height: 3400)
        let (host, hostedWindow) = await HostedSurface.host(ProgressTabView(viewModel: viewModel), size: layoutSize)
        window = hostedWindow

        // The consistency signal: five of the eight-week window.
        XCTAssertTrue(labelsContain("5 of 8 weeks"),
                      "the climb card should show '5 of 8 weeks'; tree reads \(labels())")
        // The competence signal: exactly two of four foundations cleared.
        XCTAssertTrue(labelsContain("2 of 4 cleared"),
                      "the climb card should show '2 of 4 cleared'; tree reads \(labels())")
        // Per-foundation state: push and pull cleared, core never trained.
        XCTAssertTrue(labelsContain("Push, cleared"), "push should read cleared; tree reads \(labels())")
        XCTAssertTrue(labelsContain("Pull, cleared"), "pull should read cleared; tree reads \(labels())")
        XCTAssertTrue(labelsContain("Core, not started yet. Core needs a session"), "core should read not started; tree reads \(labels())")
        // Legs is one foundation with two sides: part-way, each side with its own tick.
        XCTAssertTrue(labelsContain("Legs, 1 of 2 sides cleared"), "legs should read 1 of 2; tree reads \(labels())")
        XCTAssertTrue(labelsContain("Legs, squat side, cleared"), "the squat side should read cleared; tree reads \(labels())")
        XCTAssertTrue(labelsContain("Legs, hinge side, not started yet"), "the hinge side should read not started; tree reads \(labels())")
        XCTAssertFalse(labelsContain("Legs, cleared"), "Legs must not read cleared until both sides are")
        // Every line here is cleared or never trained, so none is in progress.
        XCTAssertFalse(labelsContain("in progress"), "tree reads \(labels())")

        // Capture the whole scrolling surface, cropped to the content it laid out to.
        guard let root = window?.rootViewController?.view else { return XCTFail("no hosted surface") }
        var captureHeight = layoutSize.height
        if let scroll = firstScrollView(in: root) {
            let bottom = scroll.convert(CGPoint(x: 0, y: scroll.contentSize.height), to: root).y
                + scroll.adjustedContentInset.bottom
            if bottom > 0 { captureHeight = min(layoutSize.height, ceil(bottom)) }
        }
        let image = HostedSurface.capture(root, size: CGSize(width: layoutSize.width, height: captureHeight))
        let path = try EvidenceOutput.write(image, named: "01-phase-progress-climb.png", for: story)
        print("US-SP04 EVIDENCE: 01-phase-progress-climb.png -> \(path)")
        _ = host
    }

    /// ADR-0033: the one-time foundations note states the rule a line now clears by - every finished
    /// session moves you up at any length, and a line clears at the top of a move's range - not the
    /// earlier four clean sets at the top in one session.
    func testTheFoundationsNoteStatesTheClimbingRule() async throws {
        let viewModel = makeViewModel(logs: validationLogs())
        await viewModel.load()
        let suite = "PhaseProgressEvidenceTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let appState = AppState(userDefaults: defaults)
        XCTAssertTrue(appState.shouldShowFoundationsUpdateNote)

        let layoutSize = CGSize(width: 393, height: 3400)
        let (host, hostedWindow) = await HostedSurface.host(
            ProgressTabView(viewModel: viewModel).environment(appState), size: layoutSize
        )
        window = hostedWindow
        XCTAssertTrue(labelsContain("Every session you finish moves you up, at any length."), "tree reads \(labels())")
        XCTAssertTrue(labelsContain("A line clears once you've climbed one of its moves to the top of its range"), "tree reads \(labels())")
        XCTAssertFalse(labelsContain("four clean sets at the top"), "tree reads \(labels())")

        guard let root = window?.rootViewController?.view else { return XCTFail("no hosted surface") }
        let image = HostedSurface.capture(root, size: CGSize(width: layoutSize.width, height: 1400))
        let path = try EvidenceOutput.write(image, named: "foundations-note-climbing-rule.png", for: "goal-plans")
        print("ADR-0033 EVIDENCE: foundations-note-climbing-rule.png -> \(path)")
        _ = host
    }

    /// The phase is earned on sessions alone while the Consistency Score also counts Outside Activities,
    /// so the climb card names its number "Session consistency" and it reads apart from the headline's.
    func testTheClimbCardNamesItsSessionOnlyConsistencyApartFromTheConsistencyScore() async throws {
        let logs = [showUp(weeksAgo: 0, dayOffset: 0)]
        let activities = [1, 2].map { OutsideActivity(type: .run, date: date(weeksAgo: 0, dayOffset: $0)) }
        let viewModel = makeViewModel(logs: logs, activities: activities)
        await viewModel.load()

        let withActivities = Int(try XCTUnwrap(viewModel.consistency).score.rounded())
        let sessionsOnly = Int(try XCTUnwrap(viewModel.phaseProgress).currentScore.rounded())
        XCTAssertGreaterThan(withActivities, sessionsOnly)

        let (host, hostedWindow) = await HostedSurface.host(ProgressTabView(viewModel: viewModel), size: CGSize(width: 393, height: 3400))
        window = hostedWindow
        XCTAssertTrue(labelsContain("Consistency \(withActivities)."), "tree reads \(labels())")
        XCTAssertTrue(labelsContain("Session consistency \(sessionsOnly),"), "tree reads \(labels())")
        XCTAssertFalse(
            labels().contains { $0.contains("Consistency \(sessionsOnly),") },
            "the climb card's number never reads as the Consistency Score; tree reads \(labels())"
        )
        _ = host
    }

    /// Intent (ADR-0037): two sessions make a full week, and the climb card says so. Ten weeks of Mondays and
    /// Thursdays read 78 on the Sunday before the next Monday (52 under the earlier goal of 3), and the card
    /// names the two sessions a week that hold the bar.
    func testTheClimbCardSaysTwoSessionsAWeekHoldsTheBar() async throws {
        // Sunday 12 July 2026: the first day of a week with no session yet.
        let sunday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 7, day: 12, hour: 12)))
        let logs = (1...10).flatMap { weeksAgo in
            [6, 3].map { daysBeforeSunday in
                // The Monday and Thursday of the week that ended `weeksAgo` Sundays back.
                let day = calendar.date(byAdding: .day, value: -(weeksAgo - 1) * 7 - daysBeforeSunday, to: sunday)!
                return WorkoutLog(
                    id: UUID(), workoutId: UUID(), completedAt: day,
                    requestedMinutes: 15, durationMinutes: 15, wasReturn: false,
                    shape: .singleFocus, focusPillar: .strength, perceivedDifficulty: nil, exercises: []
                )
            }
        }
        let viewModel = makeViewModel(logs: logs, asOf: sunday)
        await viewModel.load()
        XCTAssertEqual(viewModel.phaseProgress.map { Int($0.currentScore.rounded()) }, 78)

        let layoutSize = CGSize(width: 393, height: 3400)
        let (host, hostedWindow) = await HostedSurface.host(ProgressTabView(viewModel: viewModel), size: layoutSize)
        window = hostedWindow
        XCTAssertTrue(
            labelsContain("Session consistency 78, building toward 80+. 2\u{00A0}sessions a week holds the bar."),
            "tree reads \(labels())"
        )

        guard let root = window?.rootViewController?.view else { return XCTFail("no hosted surface") }
        let image = HostedSurface.capture(root, size: CGSize(width: layoutSize.width, height: 1500))
        let path = try EvidenceOutput.write(image, named: "climb-card-two-sessions.png", for: EvidenceOutput.Story.twiceAWeek)
        print("ADR-0037 EVIDENCE: climb-card-two-sessions.png -> \(path)")
        _ = host
    }
}
