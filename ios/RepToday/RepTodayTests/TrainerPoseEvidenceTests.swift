import XCTest
import SwiftUI
@testable import RepToday

/// Reviewer evidence for the Trainer pose art PRD (US-TP06 to US-TP11, collected by US-TP13).
///
/// Every test hosts the **production** `ActiveSessionView` (or `SettingsView`) over real catalog
/// movements and the real bundled art, at the default phone size (393x852 pt) and the small phone size
/// (375x667 pt), in dark and light. The tests named for the poses run without the Trainer's clips, as the
/// card is with Reduce Motion on; the others run with the app's own clips (ADR-0039). They:
/// - asserts the US-TP09 pose labels and the timer labels on the live accessibility tree, and that no
///   element exists per individual pose image;
/// - asserts the small-phone fit: the round tracker and the workout timer are above the controls, and on
///   the rest screen the timer, next-up text, poses and both controls stack without overlapping, all on
///   screen;
/// - writes a PNG per state, size and appearance under `artifacts/reports/US-TP13/` when run with
///   `REPTODAY_WRITE_EVIDENCE=1` (a temporary directory otherwise).
@MainActor
final class TrainerPoseEvidenceTests: XCTestCase {

    private let story = "US-TP13"
    private var window: UIWindow?
    private let noClips = ExerciseClipLibrary(folder: nil)

    private struct Variant {
        let size: CGSize
        let style: UIUserInterfaceStyle
        var suffix: String {
            "\(Int(size.width))x\(Int(size.height))-\(style == .dark ? "dark" : "light")"
        }
        var isSmall: Bool { size.width < 390 }
        /// The small variant is an iPhone SE (3rd generation): a 20 pt status bar, no home indicator.
        var safeArea: UIEdgeInsets? { isSmall ? UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0) : nil }
    }

    private let variants: [Variant] = [
        Variant(size: CGSize(width: 393, height: 852), style: .dark),
        Variant(size: CGSize(width: 393, height: 852), style: .light),
        Variant(size: CGSize(width: 375, height: 667), style: .dark),
        Variant(size: CGSize(width: 375, height: 667), style: .light),
    ]

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    // MARK: - Fixtures

    private func catalog() throws -> [String: Exercise] {
        let url = try XCTUnwrap(Bundle(for: AppState.self).url(forResource: "Exercises", withExtension: "json"))
        let list = try JSONDecoder().decode([Exercise].self, from: Data(contentsOf: url))
        return Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    }

    private func prescription(_ id: String, sets: Int = 1, seconds: Int? = nil) throws -> PrescribedExercise {
        let exercise = try XCTUnwrap(try catalog()[id], "no \(id) in the catalog")
        return PrescribedExercise(
            id: UUID(), exercise: exercise, sets: sets,
            reps: exercise.isHold ? nil : exercise.defaultReps,
            durationSeconds: exercise.isHold ? (seconds ?? exercise.defaultDurationSeconds) : nil,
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

    private func user(sex: Sex, trainer: Trainer? = nil) -> User {
        var user = MockPersistence.sampleUser
        user.profile.sex = sex
        user.profile.trainer = trainer
        return user
    }

    // MARK: - Tree helpers

    private func root() -> UIView? { window?.rootViewController?.view }

    private func labels() -> [String] {
        guard let root = root() else { return [] }
        return AccessibilityTree.labels(in: root)
    }

    private func element(_ predicate: (String) -> Bool) -> NSObject? {
        guard let root = root() else { return nil }
        return AccessibilityTree.element(whereLabel: predicate, in: root)
    }

    /// The accessibility elements of the screen as it is once still. An assertion that places several looks
    /// them all up in one reading, because each reading waits for the screen to be still again.
    private func elements() -> [NSObject] {
        guard let root = root() else { return [] }
        return AccessibilityTree.elements(in: root)
    }

    /// An element's frame in the hosted window's own coordinates, from `tree` or a reading of its own.
    private func frame(in tree: [NSObject]? = nil, _ predicate: (String) -> Bool) -> CGRect? {
        let element = (tree ?? elements()).first { $0.accessibilityLabel.map(predicate) ?? false }
        guard let frame = element?.accessibilityFrame, let origin = window?.frame.origin else { return nil }
        return frame.offsetBy(dx: -origin.x, dy: -origin.y)
    }

    private func pump(until predicate: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate() { return true }
            HostedSurface.pump(for: 0.1)
        }
        return predicate()
    }

    private func host<V: View>(_ view: V, _ variant: Variant, clips: ExerciseClipLibrary = .bundled) {
        window = nil
        let (_, hosted) = HostedSurface.host(
            view.environment(\.exerciseClips, clips), size: variant.size, settleFor: 1.5, style: variant.style, emulatingSafeArea: variant.safeArea
        )
        window = hosted
    }

    private func activate(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let root = root(), let control = AccessibilityTree.element(labeled: label, in: root) else {
            return XCTFail("no \"\(label)\" control; tree reads \(labels())", file: file, line: line)
        }
        XCTAssertTrue(control.accessibilityActivate(), "\"\(label)\" did not activate", file: file, line: line)
    }

    private func capture(_ name: String, _ variant: Variant) throws {
        guard let root = root() else { return XCTFail("no hosted surface") }
        HostedSurface.pumpUntilStill(upTo: 0.6)
        let image = HostedSurface.capture(root, size: variant.size, afterScreenUpdates: true)
        let path = try EvidenceOutput.write(image, named: "\(name)-\(variant.suffix).png", for: story)
        print("US-TP13 EVIDENCE: \(path)")
    }

    /// The pose group is one element named for the exercise, and no element exists per pose image.
    private func assertPoseLabel(_ expected: String, exerciseName: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            pump(until: { self.labels().contains(expected) }, timeout: 5),
            "expected \"\(expected)\"; tree reads \(labels())", file: file, line: line
        )
        HostedSurface.pumpUntilStill(upTo: 0.8) // let any outgoing screen finish leaving before counting stops
        let all = labels()
        XCTAssertFalse(all.contains { $0.contains("Trainer/") || $0.hasSuffix("-start") || $0.hasSuffix("-end") },
                       "an individual pose image is exposed to VoiceOver: \(all)", file: file, line: line)
        let groups = all.filter { $0.hasPrefix("\(exerciseName), trainer showing") }
        XCTAssertLessThanOrEqual(groups.count, 1, "one focus stop per pose group: \(groups)", file: file, line: line)
    }

    /// The player's scroll area in the hosted window's coordinates: what shows without scrolling.
    private func visibleScrollArea() -> CGRect? {
        guard let root = root(), let window else { return nil }
        func scrollView(in view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView { return scroll }
            return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        return scrollView(in: root).map { $0.convert($0.bounds, to: window) }
    }

    /// On every size, the round tracker (its label and set dots) and the workout timer below it sit
    /// whole inside the player's scroll area - visible without scrolling, not cut by the controls below
    /// them - and the timer is never drawn under the art or the movement name.
    private func assertTimerAboveTheFold(prefix: String, primary: String, file: StaticString = #filePath, line: UInt = #line) {
        let tree = elements()
        guard let timer = frame(in: tree, { $0.hasPrefix(prefix) }), let control = frame(in: tree, { $0 == primary }),
              let tracker = frame(in: tree, { $0.hasPrefix("Round ") || $0.hasPrefix("Set ") }),
              let visible = visibleScrollArea() else {
            return XCTFail("missing timer, \(primary), tracker or the scroll area; tree reads \(labels())", file: file, line: line)
        }
        XCTAssertLessThanOrEqual(timer.maxY, control.minY, "the timer must be visible above the controls", file: file, line: line)
        XCTAssertLessThanOrEqual(timer.maxY, visible.maxY + 0.5, "the timer is cut by the bottom of the scroll area", file: file, line: line)
        XCTAssertGreaterThanOrEqual(timer.minY, tracker.maxY - 0.5, "the timer sits below the movement and its round tracker", file: file, line: line)
        XCTAssertGreaterThan(timer.height, TimerSize.minimumHeight, "the timer must be the full workout timer", file: file, line: line)
        XCTAssertLessThanOrEqual(tracker.maxY, visible.maxY + 0.5,
                                 "the round tracker is cut by the bottom of the scroll area", file: file, line: line)
    }

    /// The rest screen stacks its timer, next-up text, poses and both controls without overlap, all
    /// inside the screen (US-TP08, decision 12).
    private func assertRestFits(heading: String, nextUpPrefix: String, posesLabel: String, _ variant: Variant,
                                file: StaticString = #filePath, line: UInt = #line) {
        let tree = elements()
        let ring = frame(in: tree) { $0.hasPrefix("\(heading), ") }
        let next = frame(in: tree) { $0.hasPrefix(nextUpPrefix) }
        let poses = frame(in: tree) { $0 == posesLabel }
        let extend = frame(in: tree) { $0.hasPrefix("Extend rest by") }
        let skip = frame(in: tree) { $0 == "Skip rest" }
        guard let ring, let next, let poses, let extend, let skip else {
            return XCTFail("rest overlay piece missing; tree reads \(labels())", file: file, line: line)
        }
        XCTAssertLessThanOrEqual(ring.maxY, next.minY + 0.5, "the timer overlaps the next-up text", file: file, line: line)
        XCTAssertLessThanOrEqual(next.maxY, poses.minY + 0.5, "next-up text overlaps the poses", file: file, line: line)
        XCTAssertLessThanOrEqual(poses.maxY, skip.minY, "poses overlap the controls", file: file, line: line)
        XCTAssertLessThanOrEqual(skip.maxY, variant.size.height, "Skip rest is off screen", file: file, line: line)
        XCTAssertLessThanOrEqual(extend.maxY, variant.size.height, "+15s is off screen", file: file, line: line)
        XCTAssertGreaterThanOrEqual(poses.height, 100, "the poses shrank past legibility", file: file, line: line)
        print("US-TP13 REST FIT \(variant.suffix): timer \(Int(ring.height))pt, poses card \(Int(poses.height))pt, controls top \(Int(skip.minY))pt")
    }

    // MARK: - Exercise card states (US-TP06/US-TP07/US-TP09)

    /// Rep work window: the female Trainer's pair fills the card; the workout timer sits below the name.
    func testRepWorkWindowShowsThePairAndTheTimer() throws {
        let session = workout([("Strength", .strength, [try prescription("hinge_glute_bridge", sets: 2), try prescription("push_wall", sets: 2)])])
        for variant in variants {
            host(ActiveSessionView(workout: session, user: user(sex: .female)), variant, clips: noClips)
            assertPoseLabel("Glute Bridge, trainer showing start and end positions", exerciseName: "Glute Bridge")
            XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Work window, ") } }, timeout: 5), "\(labels())")
            assertTimerAboveTheFold(prefix: "Work window, ", primary: "Done")
            // A roomy phone keeps about 150 pt per pose; a short one shrinks them to fit, only so far.
            if let poses = frame({ $0 == "Glute Bridge, trainer showing start and end positions" }) {
                XCTAssertGreaterThanOrEqual(poses.height, variant.isSmall ? 100 : 150, "the poses shrank too far")
            }
            try capture("01-rep-work-window-pair", variant)
        }
    }

    /// At the largest accessibility text size the long name wraps rather than truncating, and the timer
    /// stays below it.
    func testLargestDynamicTypeWrapsTheNameAboveTheTimer() throws {
        let session = workout([("Strength", .strength, [try prescription("hinge_long_lever_bridge", sets: 2)])])
        // The headline sits below the fold at this size on any phone (the controls grow too), exactly as
        // before; the default-size fold is asserted above. Hosted at full content height so the capture
        // shows the wrapped name above the timer.
        for variant in variants where variant.isSmall {
            let variant = Variant(size: CGSize(width: variant.size.width, height: 1100), style: variant.style)
            host(
                ActiveSessionView(workout: session, user: user(sex: .female))
                    .environment(\.dynamicTypeSize, .accessibility5),
                variant, clips: noClips
            )
            assertPoseLabel(
                "Long-Lever Single-Leg Bridge, trainer showing start and end positions",
                exerciseName: "Long-Lever Single-Leg Bridge"
            )
            XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Work window, ") } }, timeout: 5), "\(labels())")
            guard let ring = frame({ $0.hasPrefix("Work window, ") }),
                  let title = frame({ $0.hasPrefix("Long-Lever Single-Leg Bridge, 2 sets") }) else {
                return XCTFail("missing ring or title; tree reads \(labels())")
            }
            XCTAssertGreaterThanOrEqual(ring.minY, title.maxY - 0.5, "the timer must sit below the name, never beside or under it")
            XCTAssertGreaterThan(title.height, 120, "the long name must wrap onto several lines, not truncate")
            try capture("13-largest-dynamic-type-work-window", variant)
        }
    }

    /// A running (auto-started bookend) hold keeps the poses in the card and shows the workout timer.
    func testRunningHoldKeepsThePosesAndShowsTheTimer() throws {
        let session = workout([
            ("Warm-up", .warmup, [try prescription("mobility_deep_squat_hold")]),
            ("Strength", .strength, [try prescription("push_wall")]),
        ])
        for variant in variants {
            host(ActiveSessionView(workout: session, user: user(sex: .male)), variant, clips: noClips)
            assertPoseLabel("Deep Squat Hold, trainer showing start and end positions", exerciseName: "Deep Squat Hold")
            XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Hold, ") } }, timeout: 5), "\(labels())")
            assertTimerAboveTheFold(prefix: "Hold, ", primary: "Stop hold")
            try capture("02-running-hold-pair", variant)
        }
    }

    /// A training hold starts on its own (ADR-0010), so it opens with the poses and the running timer;
    /// after a deliberate Stop hold it is idle - the poses, a still timer VoiceOver does not count down,
    /// and "Start hold" as the way back.
    func testIdleTrainingHoldShowsThePosesAndNoCountdown() throws {
        let session = workout([("Strength", .strength, [try prescription("core_forearm_plank", sets: 2)])])
        for variant in variants {
            host(ActiveSessionView(workout: session, user: user(sex: .female)), variant, clips: noClips)
            assertPoseLabel("Forearm Plank, trainer showing start and end positions", exerciseName: "Forearm Plank")
            XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Hold, ") } }, timeout: 5), "the hold starts on its own: \(labels())")
            XCTAssertNil(element { $0.hasPrefix("Start hold") }, "no Start-hold tap is needed")

            // Stopping the hold leaves the poses, stops the countdown, and offers Start hold.
            activate("Stop hold")
            XCTAssertTrue(pump(until: { !self.labels().contains { $0.hasPrefix("Hold, ") } }, timeout: 5), "\(labels())")
            XCTAssertTrue(labels().contains("Forearm Plank, trainer showing start and end positions"))
            XCTAssertNotNil(element { $0.hasPrefix("Start hold") })
            try capture("03-idle-training-hold", variant)

            // Starting it again keeps the poses and brings the countdown back.
            activate("Start hold")
            XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Hold, ") } }, timeout: 5), "\(labels())")
            XCTAssertTrue(labels().contains("Forearm Plank, trainer showing start and end positions"))
        }
    }

    /// A rep-based warm-up stretch runs on the auto-advancing work window like a training set
    /// (ADR-0010): the poses, and the workout timer below the name with Done as the primary control.
    func testRepBasedStretchShowsThePosesAndTheWorkWindow() throws {
        let session = workout([
            ("Warm-up", .warmup, [try prescription("mobility_cat_cow")]),
            ("Strength", .strength, [try prescription("push_wall")]),
        ])
        for variant in variants {
            host(ActiveSessionView(workout: session, user: user(sex: .male)), variant, clips: noClips)
            assertPoseLabel("Cat-Cow Flow, trainer showing start and end positions", exerciseName: "Cat-Cow Flow")
            XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Work window, ") } }, timeout: 5), "a rep stretch counts down on its own: \(labels())")
            assertTimerAboveTheFold(prefix: "Work window, ", primary: "Done")
            try capture("04-rep-based-stretch", variant)
        }
    }

    /// After an in-session swap the card shows the substitute's clip, with no extra surface.
    func testSwapShowsTheSubstitute() throws {
        let session = workout([("Strength", .strength, [try prescription("push_standard", sets: 2), try prescription("squat_bodyweight", sets: 2)])])
        host(
            ActiveSessionView(
                workout: session,
                workoutEngine: OnDeviceWorkoutEngine(exerciseService: try MockExerciseService()),
                user: user(sex: .female)
            ),
            variants[0]
        )
        assertPoseLabel("Standard Push-Up, trainer showing the movement", exerciseName: "Standard Push-Up")
        activate("Swap this exercise")
        XCTAssertTrue(
            pump(until: {
                self.labels().contains { $0.hasSuffix(", trainer showing the movement") && !$0.hasPrefix("Standard Push-Up") }
            }, timeout: 10), // the swap runs the real engine off the main actor
            "the card must show the substitute after a swap; tree reads \(labels())"
        )
        XCTAssertFalse(labels().contains("Standard Push-Up, trainer showing the movement"))
        // The substitute gets a live countdown again (a fast swap once left it frozen at full).
        XCTAssertTrue(pump(until: { self.labels().contains("Pause session") }, timeout: 5),
                      "the work window must restart for the substitute; tree reads \(labels())")
    }

    /// Wall Scapular Pull, Reverse Snow Angel and Figure-Four Glute Stretch show their start/end pair for
    /// both Trainers (the two Pull movements showed only an end pose until their start poses landed).
    func testRedrawnMovementsShowTheirPairForBothTrainers() throws {
        let movements: [(id: String, name: String, session: Workout)] = [
            ("pull_wall_scapular_pull", "Wall Scapular Pull",
             workout([("Strength", .strength, [try prescription("pull_wall_scapular_pull", sets: 2)])])),
            ("pull_reverse_snow_angel", "Reverse Snow Angel",
             workout([("Strength", .strength, [try prescription("pull_reverse_snow_angel", sets: 2)])])),
            ("mobility_figure_four", "Figure-Four Glute Stretch",
             workout([
                 ("Warm-up", .warmup, [try prescription("mobility_figure_four")]),
                 ("Strength", .strength, [try prescription("push_wall")]),
             ])),
        ]
        for movement in movements {
            for sex in [Sex.male, .female] {
                for variant in variants where !variant.isSmall {
                    host(ActiveSessionView(workout: movement.session, user: user(sex: sex)), variant, clips: noClips)
                    assertPoseLabel("\(movement.name), trainer showing start and end positions", exerciseName: movement.name)
                    try capture("05-pair-\(movement.id)-\(sex.rawValue)", variant)
                }
            }
        }
    }

    /// The three movements ADR-0028 added to Pull Day - Bird Dog (its own pull entry, sharing the core
    /// Bird Dog's drawing), Scapula Push-Up and Prone Y-T-W Raises - show their start/end pair for both
    /// Trainers on every phone size, so none of them falls back to the glyph.
    func testThePullDayAdditionsShowTheirPairForBothTrainers() throws {
        let movements: [(id: String, name: String)] = [
            ("pull_bird_dog", "Bird Dog"),
            ("pull_scapula_push_up", "Scapula Push-Up"),
            ("pull_ytw", "Prone Y-T-W Raises"),
        ]
        for movement in movements {
            let session = workout([("Strength", .strength, [try prescription(movement.id, sets: 4)])])
            for sex in [Sex.male, .female] {
                for variant in variants {
                    host(ActiveSessionView(workout: session, user: user(sex: sex)), variant, clips: noClips)
                    assertPoseLabel("\(movement.name), trainer showing start and end positions", exerciseName: movement.name)
                    try capture("05-pair-\(movement.id)-\(sex.rawValue)", variant)
                }
            }
        }
    }

    /// No served movement is drawn in one pose today, but a partial art drop still renders: hosted with
    /// a lookup holding only the end pose, the illustration names the one pose it shows.
    func testSinglePoseArtNamesTheOnePose() throws {
        let resolver = TrainerPoseResolver { $0 == "Trainer/female/pull_wall_scapular_pull-end" }
        let illustration = ExerciseIllustration(prescription: try prescription("pull_wall_scapular_pull"), resolver: resolver)
            .environment(\.trainer, .female)
            .frame(width: 345, height: ExerciseDemoView.height)
        host(illustration, variants[0])
        assertPoseLabel("Wall Scapular Pull, trainer showing end position", exerciseName: "Wall Scapular Pull")
    }

    /// Gorilla Walk has no bundled art: today's glyph with today's label. It is retired with the primal
    /// pillar, but a paused session written before that still carries it and resumes with it. (Prone Y-T-W
    /// Raises played this part until ADR-0028 gave it art.)
    func testNoArtMovementKeepsTheGlyphFallback() throws {
        let session = workout([("Strength", .strength, [try prescription("primal_gorilla_walk", sets: 2)])])
        for variant in variants {
            host(ActiveSessionView(workout: session, user: user(sex: .female)), variant)
            XCTAssertTrue(pump(until: { self.labels().contains("Gorilla Walk demonstration") }, timeout: 5), "\(labels())")
            XCTAssertFalse(labels().contains { $0.hasPrefix("Gorilla Walk, trainer showing") })
            XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Work window, ") } }, timeout: 5), "\(labels())")
            assertTimerAboveTheFold(prefix: "Work window, ", primary: "Done")
            try capture("06-no-art-fallback", variant)
        }
    }

    // MARK: - Small-phone fold (decision 24)

    /// One player state the fold test visits: the session that lands on it, the pose group it shows,
    /// and the element that says the state is live.
    private struct FoldState {
        let name: String
        let session: Workout
        let posesLabel: String
        var exerciseName: String { String(posesLabel.prefix { $0 != "," }).replacingOccurrences(of: " demonstration", with: "") }
        let ready: (String) -> Bool
    }

    private func foldStates() throws -> [FoldState] {
        let clip = ", trainer showing the movement"
        return [
            // A long name wraps above its target - the tallest rep headline.
            FoldState(
                name: "rep-work-window-wrapped-name",
                session: workout([("Strength", .strength, [try prescription("hinge_long_lever_bridge", sets: 4)])]),
                posesLabel: "Long-Lever Single-Leg Bridge\(clip)",
                ready: { $0.hasPrefix("Work window, ") }
            ),
            // An auto-started per-side bookend hold adds "Side 1 of 2" under the set label.
            FoldState(
                name: "running-per-side-bookend-hold",
                session: workout([
                    ("Warm-up", .warmup, [try prescription("mobility_kneeling_hip_flexor")]),
                    ("Strength", .strength, [try prescription("push_wall")]),
                ]),
                posesLabel: "Kneeling Hip-Flexor Stretch\(clip)",
                ready: { $0.hasPrefix("Hold, ") }
            ),
            // A per-side training hold, running on its own (ADR-0010) with its timer and side line.
            FoldState(
                name: "running-per-side-training-hold",
                session: workout([("Strength", .strength, [try prescription("core_side_plank", sets: 4)])]),
                posesLabel: "Side Plank\(clip)",
                ready: { $0.hasPrefix("Hold, ") }
            ),
            FoldState(
                name: "rep-based-stretch",
                session: workout([
                    ("Warm-up", .warmup, [try prescription("mobility_cat_cow")]),
                    ("Strength", .strength, [try prescription("push_wall")]),
                ]),
                posesLabel: "Cat-Cow Flow\(clip)",
                ready: { $0.hasPrefix("Work window, ") }
            ),
            FoldState(
                name: "wall-scapular-pull",
                session: workout([("Strength", .strength, [try prescription("pull_wall_scapular_pull", sets: 4)])]),
                posesLabel: "Wall Scapular Pull\(clip)",
                ready: { $0.hasPrefix("Work window, ") }
            ),
            FoldState(
                name: "no-art-fallback",
                session: workout([("Strength", .strength, [try prescription("primal_gorilla_walk", sets: 4)])]),
                posesLabel: "Gorilla Walk demonstration",
                ready: { $0.hasPrefix("Work window, ") }
            ),
        ]
    }

    /// In every player state, the whole round tracker - its "Round N of M" / "Set N of M" label, any
    /// side line and the row of dots - and the workout timer below it show above the controls without
    /// scrolling, on the small phone as on the default one (decision 24). The small phone gets there by
    /// shrinking the card, never below `ExerciseDemoView.minHeight`, with its column at the tight rhythm
    /// in every state so the spacing never changes between stations; the default phone keeps the full
    /// rhythm and, wherever its column fits, the full card (two square poses across the column).
    func testRoundTrackerDotsStayAboveTheFoldInEveryState() throws {
        for state in try foldStates() {
            for variant in variants {
                host(ActiveSessionView(workout: state.session, user: user(sex: .female)), variant)
                XCTAssertTrue(pump(until: { self.labels().contains(where: state.ready) }, timeout: 10),
                              "\(state.name) \(variant.suffix) never became live; tree reads \(labels())")
                HostedSurface.pumpUntilStill(upTo: 0.5) // let the card settle on its fitted height
                XCTAssertTrue(labels().contains(state.posesLabel), "\(state.name): no \"\(state.posesLabel)\" in \(labels())")
                // The card sits one column gap below the block line and one above the exercise title, so
                // its height is read off those two neighbours rather than off the poses inside it (a pose
                // pair is width-bound on a roomy phone, and the glyph fallback is smaller than its card).
                guard let tracker = frame({ $0.hasPrefix("Round ") || $0.hasPrefix("Set ") }),
                      let timer = frame(state.ready),
                      let block = frame({ $0.contains(", exercise ") }),
                      let title = frame({ $0.hasPrefix(state.exerciseName + ", ") && !$0.contains("trainer showing") }),
                      let visible = visibleScrollArea() else {
                    XCTFail("\(state.name) \(variant.suffix): missing tracker, timer, block line, title or scroll area; tree reads \(labels())")
                    continue
                }
                // The column's rhythm is the gap above the block line: full, or tight on a short screen.
                let rhythm = block.minY - visible.minY
                let card = title.minY - block.maxY - 2 * rhythm
                XCTAssertLessThanOrEqual(
                    tracker.maxY, visible.maxY + 0.5,
                    "\(state.name) \(variant.suffix): the round tracker's dots sit \(tracker.maxY - visible.maxY) pt below the fold"
                )
                XCTAssertLessThanOrEqual(
                    timer.maxY, visible.maxY + 0.5,
                    "\(state.name) \(variant.suffix): the timer sits \(timer.maxY - visible.maxY) pt below the fold"
                )
                // The timer follows the round tracker at the column's rhythm on every size, so a roomy
                // phone opens no gap between the exercise and its timer.
                XCTAssertEqual(
                    timer.minY - tracker.maxY, rhythm, accuracy: 0.5,
                    "\(state.name) \(variant.suffix): the timer sits \(timer.minY - tracker.maxY) pt below the round tracker"
                )
                if variant.isSmall {
                    XCTAssertGreaterThanOrEqual(card, ExerciseDemoView.minHeight - 0.5,
                                                "\(state.name) \(variant.suffix): the card shrank below its floor")
                    XCTAssertEqual(rhythm, Theme.Spacing.sm, accuracy: 0.5,
                                   "\(state.name) \(variant.suffix): a short screen keeps the tight column rhythm")
                } else {
                    // A roomy phone keeps the full card unless the column cannot fit it (a Simulator
                    // runtime with a taller top inset can leave a long name short of room), and then
                    // the card gives up only what the timer needs: it ends just above the fold.
                    let full = ExerciseDemoView.naturalHeight(width: variant.size.width - 2 * Theme.Spacing.screenMargin)
                    let fitsFullCard = card >= min(full, ExerciseDemoView.height) - 0.5
                    let shrankOnlyToFit = visible.maxY - timer.maxY <= Theme.Spacing.sm + 0.5 && card >= ExerciseDemoView.minHeight - 0.5
                    XCTAssertTrue(fitsFullCard || shrankOnlyToFit,
                                  "\(state.name) \(variant.suffix): a roomy phone keeps the full card (card \(card) pt, timer bottom \(timer.maxY), fold \(visible.maxY))")
                    XCTAssertEqual(rhythm, Theme.Spacing.smd, accuracy: 0.5,
                                   "\(state.name) \(variant.suffix): a roomy phone keeps the full column rhythm")
                }
                print("US-TP13 FOLD \(state.name) \(variant.suffix): rhythm \(rhythm) pt, card \(card) pt, tracker bottom \(tracker.maxY), fold \(visible.maxY)")
                try capture("14-fold-\(state.name)", variant)
            }
        }
    }

    /// The card's fit reads back the height measured around it, so a measurement that only differs by
    /// floating-point noise must not count as a change: on iOS 18 the 375x667 idle training hold measured
    /// 189.66666666666669 and 189.66666666666663 in turn, and acting on each flip relaid the player out
    /// forever. A real change, down to one pixel on a 3x screen, still counts.
    func testCardFitIgnoresMeasurementNoiseButNotARealChange() {
        let noisy: (CGFloat, CGFloat) = (189.66666666666669, 189.66666666666663)
        XCTAssertNotEqual(noisy.0, noisy.1, "the iOS 18 pair must really differ, or this proves nothing")
        XCTAssertFalse(ActiveSessionView.isMeasurementChange(noisy.1, from: noisy.0))
        XCTAssertFalse(ActiveSessionView.isMeasurementChange(noisy.0, from: noisy.1))
        XCTAssertFalse(ActiveSessionView.isMeasurementChange(noisy.0, from: noisy.0))

        XCTAssertTrue(ActiveSessionView.isMeasurementChange(noisy.0, from: 0), "the first measurement counts")
        XCTAssertTrue(ActiveSessionView.isMeasurementChange(noisy.0 + 1.0 / 3, from: noisy.0), "one 3x pixel taller counts")
        XCTAssertTrue(ActiveSessionView.isMeasurementChange(noisy.0 - 1.0 / 3, from: noisy.0), "one 3x pixel shorter counts")
    }

    // MARK: - Rest overlay (US-TP08)

    /// The transition beat and the between-round rest show the upcoming movement, and fit: Bodyweight Squat in
    /// its clip, and the retired Wall Push-Up, which has none, in its poses.
    func testRestOverlayShowsTheNextMovementAndFits() throws {
        let session = workout([("Strength", .strength, [try prescription("push_wall", sets: 2), try prescription("squat_bodyweight", sets: 2)])])
        for variant in variants {
            host(ActiveSessionView(workout: session, user: user(sex: .female)), variant)
            XCTAssertTrue(pump(until: { self.labels().contains("Done") }, timeout: 5), "\(labels())")

            // Station 1 done -> the between-station transition beat, previewing station 2.
            activate("Done")
            XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Next: Bodyweight Squat") } }, timeout: 5), "\(labels())")
            assertPoseLabel("Bodyweight Squat, trainer showing the movement", exerciseName: "Bodyweight Squat")
            assertRestFits(heading: "Rest", nextUpPrefix: "Next: Bodyweight Squat",
                           posesLabel: "Bodyweight Squat, trainer showing the movement", variant)
            try capture("07-transition-beat", variant)

            // Station 2 done -> the between-round rest, previewing round 2's first movement.
            activate("Skip rest")
            XCTAssertTrue(pump(until: { self.labels().contains("Done") }, timeout: 5), "\(labels())")
            activate("Done")
            XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Next up, Wall Push-Up") } }, timeout: 5), "\(labels())")
            assertPoseLabel("Wall Push-Up, trainer showing start and end positions", exerciseName: "Wall Push-Up")
            assertRestFits(heading: "Rest", nextUpPrefix: "Next up, Wall Push-Up",
                           posesLabel: "Wall Push-Up, trainer showing start and end positions", variant)
            try capture("08-between-round-rest", variant)
        }
    }

    /// The per-side switch-sides beat shows the same stretch (decision 11), and fits.
    func testSwitchSidesBeatShowsTheSameStretch() throws {
        let session = workout([
            ("Warm-up", .warmup, [try prescription("mobility_kneeling_hip_flexor", seconds: 2)]),
            ("Strength", .strength, [try prescription("push_wall")]),
        ])
        for variant in variants {
            host(ActiveSessionView(workout: session, user: user(sex: .male)), variant)
            XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Same stretch") } }, timeout: 10), "\(labels())")
            let label = "Kneeling Hip-Flexor Stretch, trainer showing the movement"
            assertPoseLabel(label, exerciseName: "Kneeling Hip-Flexor Stretch")
            assertRestFits(heading: "Switch sides", nextUpPrefix: "Same stretch", posesLabel: label, variant)
            try capture("09-switch-sides-beat", variant)
        }
    }

    // MARK: - One-time choice (US-TP10)

    /// An "other" user is asked before any Trainer art shows and before the session starts, with the
    /// explainer waiting behind it; choosing shows that Trainer at once, stores it and lets the
    /// explainer follow, whose button starts the session.
    func testOtherUserChoosesATrainerBeforeAnyArtAndTheExplainerFollows() throws {
        let session = workout([("Strength", .strength, [try prescription("hinge_glute_bridge", sets: 2)])])
        for variant in variants {
            let defaults = try XCTUnwrap(UserDefaults(suiteName: "TrainerPoseEvidence-\(UUID().uuidString)"))
            let appState = AppState(userDefaults: defaults)
            let service = MockUserService(user: user(sex: .other))
            host(
                ActiveSessionView(workout: session, user: user(sex: .other), userService: service)
                    .environment(appState),
                variant
            )
            XCTAssertTrue(pump(until: { self.labels().contains("Choose your Trainer") || self.labels().contains { $0.hasPrefix("Choose your Trainer") } }, timeout: 5), "\(labels())")
            XCTAssertTrue(labels().contains("Male Trainer") && labels().contains("Female Trainer"), "exactly the two options: \(labels())")
            XCTAssertFalse(labels().contains { $0.contains("trainer showing") }, "no Trainer art before the choice")
            // Open Question 3: nothing counts down behind the choice - the session has not started, since
            // the choice and the first-run explainer that follows it both hold the start (ADR-0010).
            let before = labels().first { $0.hasPrefix("Work window, ") }
            HostedSurface.pump(for: 2.2)
            XCTAssertNotNil(before)
            XCTAssertEqual(labels().first { $0.hasPrefix("Work window, ") }, before, "the window must not run behind the choice")
            XCTAssertFalse(labels().contains { $0.hasPrefix("Your session drives itself") }, "never stacked with the explainer")
            if let option = element({ $0 == "Female Trainer" }) {
                XCTAssertEqual(option.accessibilityHint, TrainerChoiceCopy.optionHint)
                XCTAssertGreaterThanOrEqual(option.accessibilityFrame.height, Theme.Spacing.workoutTouchTarget)
            }
            try capture("10-trainer-choice", variant)

            activate("Female Trainer")
            XCTAssertTrue(
                pump(until: { self.labels().contains("Glute Bridge, trainer showing the movement") }, timeout: 5),
                "the chosen Trainer's art shows at once: \(labels())"
            )
            XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Your session drives itself") } }, timeout: 5),
                          "the explainer follows the choice: \(labels())")
            XCTAssertFalse(labels().contains("Choose your Trainer"))
            // The explainer holds the start: the window still has not moved, and its button starts it.
            HostedSurface.pump(for: 1.2)
            XCTAssertEqual(labels().first { $0.hasPrefix("Work window, ") }, before, "nothing runs behind the explainer")
            activate("Got it")
            XCTAssertTrue(
                pump(until: { (self.labels().first { $0.hasPrefix("Work window, ") }).map { $0 != before } ?? false }, timeout: 5),
                "the explainer's button starts the session: \(labels())"
            )
            // The choice is stored in the background (`TrainerSessionModel.choose`), so the art and the
            // explainer can show before the write lands: read the store until it does, not once.
            let storedExpectation = expectation(description: "stored")
            Task {
                var stored: Trainer?
                for _ in 0..<50 {
                    stored = try? await service.currentUser()?.profile.trainer
                    if stored == .female { break }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                XCTAssertEqual(stored, .female)
                storedExpectation.fulfill()
            }
            wait(for: [storedExpectation], timeout: 6)
        }
    }

    /// A user who has already seen the first-run explainer but whose Trainer is still unresolved is
    /// asked again on a later arrival, and the choice holds the start rather than pausing a running
    /// session - nothing counts down and `session_started` is not sent until the user chooses, and
    /// choosing starts the session with no further tap (ADR-0010).
    func testAnUnresolvedTrainerHoldsTheStartOnALaterArrival() throws {
        let session = workout([("Strength", .strength, [try prescription("hinge_glute_bridge", sets: 2)])])
        try assertChoiceHoldsTheStart(session: session, service: MockUserService(user: user(sex: .other)), choosing: "Female Trainer")
    }

    /// A force-quit behind the Trainer choice, before choosing, leaves the first-run explainer unseen:
    /// the next arrival asks for the Trainer again and the explainer still follows the choice.
    func testAForceQuitBeforeChoosingKeepsTheExplainerForTheNextArrival() throws {
        let session = workout([("Strength", .strength, [try prescription("hinge_glute_bridge", sets: 2)])])
        let suiteName = "TrainerPoseEvidence-\(UUID().uuidString)"
        let service = MockUserService(user: user(sex: .other))
        host(
            ActiveSessionView(workout: session, user: user(sex: .other), userService: service)
                .environment(AppState(userDefaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))),
            variants[0]
        )
        XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Choose your Trainer") } }, timeout: 5),
                      "the first arrival asks for the Trainer: \(labels())")
        XCTAssertFalse(labels().contains { $0.hasPrefix("Your session drives itself") }, "never stacked with the explainer")

        // The app is killed with the choice still up, and the relaunch reads the same store afresh.
        let relaunched = AppState(userDefaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))
        XCTAssertTrue(relaunched.shouldShowContinuousCircuitExplainer, "nothing has shown the explainer yet")
        host(
            ActiveSessionView(workout: session, user: user(sex: .other), userService: service)
                .environment(relaunched),
            variants[0]
        )
        XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Choose your Trainer") } }, timeout: 5),
                      "the next arrival asks again: \(labels())")
        activate("Female Trainer")
        XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Your session drives itself") } }, timeout: 5),
                      "the explainer follows the choice on the next arrival: \(labels())")
        XCTAssertFalse(relaunched.shouldShowContinuousCircuitExplainer, "once shown, it is never shown again")
    }

    /// A choice whose write failed leaves the Trainer unresolved (captain, Open Question 8), so the next
    /// arrival asks again - before its start, never by pausing a running session.
    func testAFailedTrainerWriteAsksAgainBeforeTheNextStart() throws {
        let session = workout([("Strength", .strength, [try prescription("hinge_glute_bridge", sets: 2)])])
        let service = SaveFailingUserService(user: user(sex: .other))
        try assertChoiceHoldsTheStart(session: session, service: service, choosing: "Male Trainer")
        try assertChoiceHoldsTheStart(session: session, service: service, choosing: "Male Trainer")
    }

    /// A session left mid-rest by a user whose Trainer is still unresolved (a failed write, or a
    /// force-quit before choosing) resumes with the choice holding the start too. The restored rest runs
    /// out behind it and simply ends - no window runs and nothing is banked - and choosing starts it.
    func testAResumedSessionsRestEndingBehindTheChoiceStartsNothing() throws {
        let session = workout([("Strength", .strength, [try prescription("hinge_glute_bridge", sets: 2)])])
        var state = ActiveSessionState(fresh: session)
        state.startedAt = Date().addingTimeInterval(-60)
        state.currentSet = 2
        state.completedSets = [state.slots[0].prescription.id: [CompletedSet(reps: 15, durationSeconds: nil)]]
        state.rest = ActiveSessionState.Rest(totalSeconds: 15, deadline: Date().addingTimeInterval(3), remainingWhenPaused: nil)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TrainerPoseEvidence-\(UUID().uuidString)"))
        let appState = AppState(userDefaults: defaults)
        appState.markContinuousCircuitExplainerSeen()
        host(
            ActiveSessionView(
                resuming: state,
                user: user(sex: .other),
                userService: SaveFailingUserService(user: user(sex: .other))
            )
            .environment(appState),
            variants[0]
        )
        XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Choose your Trainer") } }, timeout: 5),
                      "the unresolved Trainer is asked on the resumed arrival: \(labels())")
        XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Work window, ") } }, timeout: 8),
                      "the restored rest ends behind the choice: \(labels())")
        let before = labels().first { $0.hasPrefix("Work window, ") }
        HostedSurface.pump(for: 2.2)
        XCTAssertEqual(labels().first { $0.hasPrefix("Work window, ") }, before, "no window runs behind the choice")

        activate("Male Trainer")
        XCTAssertTrue(
            pump(until: { (self.labels().first { $0.hasPrefix("Work window, ") }).map { $0 != before } ?? false }, timeout: 5),
            "choosing starts the session: \(labels())"
        )
    }

    /// Hosts the player for an "other" user whose first-run explainer was already seen, and asserts the
    /// Trainer choice is asked over a session that has not started and that choosing starts it.
    private func assertChoiceHoldsTheStart(
        session: Workout,
        service: any UserServiceProtocol,
        choosing option: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TrainerPoseEvidence-\(UUID().uuidString)"))
        let appState = AppState(userDefaults: defaults)
        appState.markContinuousCircuitExplainerSeen()
        let analytics = MockAnalyticsService()
        host(
            ActiveSessionView(workout: session, user: user(sex: .other), analytics: analytics, userService: service)
                .environment(appState),
            variants[0]
        )
        XCTAssertTrue(pump(until: { self.labels().contains { $0.hasPrefix("Choose your Trainer") } }, timeout: 5),
                      "the unresolved Trainer is asked: \(labels())", file: file, line: line)
        let before = labels().first { $0.hasPrefix("Work window, ") }
        XCTAssertNotNil(before, file: file, line: line)
        HostedSurface.pump(for: 2.2)
        XCTAssertEqual(labels().first { $0.hasPrefix("Work window, ") }, before,
                       "the window must not run behind the choice", file: file, line: line)
        assertSessionStarted(false, analytics, "the session must not start before the choice", file: file, line: line)

        activate(option, file: file, line: line)
        XCTAssertTrue(
            pump(until: { (self.labels().first { $0.hasPrefix("Work window, ") }).map { $0 != before } ?? false }, timeout: 5),
            "choosing starts the session: \(labels())", file: file, line: line
        )
        assertSessionStarted(true, analytics, "choosing starts the session", file: file, line: line)
        XCTAssertFalse(labels().contains { $0.hasPrefix("Your session drives itself") },
                       "the explainer was already seen", file: file, line: line)
    }

    /// Whether `session_started` has been recorded, read off the actor-isolated mock.
    private func assertSessionStarted(
        _ expected: Bool,
        _ analytics: MockAnalyticsService,
        _ message: String,
        file: StaticString,
        line: UInt
    ) {
        let read = expectation(description: "recorded events")
        Task {
            let started = await analytics.recordedEvents.contains { $0.name == .sessionStarted }
            XCTAssertEqual(started, expected, message, file: file, line: line)
            read.fulfill()
        }
        wait(for: [read], timeout: 2)
    }

    /// A male- or female-answered user is never asked.
    func testMaleOrFemaleUserIsNeverAsked() throws {
        let session = workout([("Strength", .strength, [try prescription("push_wall", sets: 2)])])
        for sex in [Sex.male, .female] {
            host(ActiveSessionView(workout: session, user: user(sex: sex), userService: MockUserService(user: user(sex: sex))), variants[0])
            XCTAssertTrue(pump(until: { self.labels().contains("Wall Push-Up, trainer showing start and end positions") }, timeout: 5), "\(labels())")
            HostedSurface.pump(for: 0.5)
            XCTAssertFalse(labels().contains { $0.hasPrefix("Choose your Trainer") }, "\(sex) must never see the choice")
        }
    }

    // MARK: - Settings row (US-TP11)

    func testSettingsTrainerRowShowsTheEffectiveTrainerOrNotChosenYet() throws {
        let cases: [(String, User, String)] = [
            ("11-settings-trainer-row", user(sex: .male), "Male Trainer"),
            ("12-settings-trainer-not-chosen", user(sex: .other), "Not chosen yet"),
        ]
        for (name, stored, value) in cases {
            // Settings is a scrolling list whose Trainer section sits near the end, so each width is
            // hosted at the list's full height to show the row in context.
            for variant in variants {
                let variant = Variant(size: CGSize(width: variant.size.width, height: 1400), style: variant.style)
                let model = TrainerSettingsViewModel(userService: MockUserService(user: stored))
                host(
                    NavigationStack { SettingsView(trainerSettings: model) }
                        .environment(\.services, ServiceContainer.mock())
                        .environment(AppState.preview(isOnboarded: true, selectedTab: .profile)),
                    variant
                )
                XCTAssertTrue(pump(until: { self.element({ $0 == "Trainer" })?.accessibilityValue == value }, timeout: 5),
                              "the Trainer row reads \(String(describing: element({ $0 == "Trainer" })?.accessibilityValue))")
                // The section sits above Account, so the destructive action stays last.
                if let trainer = frame({ $0 == "Trainer" }), let delete = frame({ $0 == SettingsView.deleteDataTitle }) {
                    XCTAssertLessThan(trainer.maxY, delete.minY)
                }
                try capture(name, variant)
            }
        }
    }

    /// Settings left open on the Profile tab while the player's one-time choice stores a Trainer: back on
    /// the tab, the row shows the stored Trainer rather than the "Not chosen yet" it first read.
    func testSettingsTrainerRowRereadsWhenTheTabReturns() throws {
        let service = MockUserService(user: user(sex: .other))
        let tabs = SettingsTabHarness.Selection()
        host(
            SettingsTabHarness(selection: tabs, settings: TrainerSettingsViewModel(userService: service))
                .environment(\.services, ServiceContainer.mock())
                .environment(AppState.preview(isOnboarded: true, selectedTab: .profile)),
            Variant(size: CGSize(width: 393, height: 1400), style: .dark)
        )
        let trainerValue = { self.element({ $0 == "Trainer" })?.accessibilityValue }
        XCTAssertTrue(pump(until: { trainerValue() == "Not chosen yet" }, timeout: 5), "row reads \(String(describing: trainerValue()))")

        tabs.tab = .today
        HostedSurface.pump(for: 0.5)
        // A synchronous test, so the screen's own `.task` runs while the run loop is pumped.
        let written = WriteFlag()
        Task {
            _ = try await service.saveTrainerChoice(.female)
            written.landed = true
        }
        XCTAssertTrue(pump(until: { written.landed }, timeout: 5), "the player-side write never landed")

        tabs.tab = .profile
        XCTAssertTrue(pump(until: { trainerValue() == "Female Trainer" }, timeout: 5),
                      "the row still reads \(String(describing: trainerValue())) after the Trainer was chosen elsewhere")
    }
}

/// Set once a write made from a test's `Task` has landed.
@MainActor
private final class WriteFlag {
    var landed = false
}

/// Settings pushed on a Profile tab beside a Today tab, with the selected tab driven from the test - the
/// shape a user leaves Settings open in while they go and train.
private struct SettingsTabHarness: View {
    enum Tab { case today, profile }

    @Observable
    final class Selection {
        var tab: Tab = .profile
    }

    @Bindable var selection: Selection
    let settings: TrainerSettingsViewModel

    var body: some View {
        TabView(selection: $selection.tab) {
            Text("Today").tag(Tab.today).tabItem { Text("Today") }
            NavigationStack { SettingsView(trainerSettings: settings) }
                .tag(Tab.profile)
                .tabItem { Text("Profile") }
        }
    }
}

/// The least height of the workout timer (its label, its 108 pt numerals at the narrowest and its bar),
/// so the fit assertion can tell the full timer from anything smaller.
private enum TimerSize {
    static let minimumHeight: CGFloat = 100
}
