import XCTest
import SwiftUI
import UIKit
@testable import RepToday

/// The "just crossed into `.strength`" detector behind the US-SP06 graduation reveal.
///
/// Two layers of coverage: the crossing *decision* against a controllable phase service (earned
/// Strength -> reveal; still Discipline -> no reveal; a missing user -> no reveal), and one true
/// end-to-end pass that drives the **real** deterministic `PhaseEvaluatorService` over the **real**
/// catalog with logs that actually clear the earn threshold - the PRD Validation Test's "a user whose
/// logs just crossed the earn threshold" setup. The once-only / survives-relaunch half of the
/// validation lives in `AppStateTests` (the persisted one-shot flag).
@MainActor
final class StrengthGraduationViewModelTests: XCTestCase {

    // MARK: - Crossing decision (controllable phase service)

    func testEarnedStrengthTriggersTheReveal() async {
        let userService = CountingUserService(user: MockPersistence.sampleUser)
        let viewModel = StrengthGraduationViewModel(
            userService: userService,
            workoutLogService: MockWorkoutLogService(logs: []),
            phaseService: StubPhaseService(earned: .strength)
        )

        await viewModel.evaluate()

        XCTAssertTrue(viewModel.earnedStrength, "a user the evaluator resolves to .strength should trigger the reveal")
        XCTAssertEqual(viewModel.fitnessLevel, MockPersistence.sampleUser.profile.fitnessLevel,
                       "the reveal is told the user's level so it names what actually opens for them")
        let persistedPhase = await userService.user?.phase
        let phaseAdvanceCount = await userService.phaseAdvanceCount
        let saveCount = await userService.saveCount
        XCTAssertEqual(persistedPhase, .strength, "the app-open lifecycle persists the transition")
        XCTAssertEqual(phaseAdvanceCount, 1)
        XCTAssertEqual(saveCount, 0, "app-open reconciliation uses the phase-only persistence path")
    }

    func testStillDisciplineDoesNotTriggerTheReveal() async {
        let userService = CountingUserService(user: MockPersistence.sampleUser)
        let viewModel = StrengthGraduationViewModel(
            userService: userService,
            workoutLogService: MockWorkoutLogService(logs: []),
            phaseService: StubPhaseService(earned: .discipline)
        )

        await viewModel.evaluate()

        XCTAssertFalse(viewModel.earnedStrength, "a user still earning Strength must not trigger the reveal")
        let phaseAdvanceCount = await userService.phaseAdvanceCount
        XCTAssertEqual(phaseAdvanceCount, 0, "an unchanged phase must not produce a user write")
    }

    func testPersistedStrengthIsNeverReevaluatedDowngradedOrRewritten() async {
        var user = MockPersistence.sampleUser
        user.phase = .strength
        let userService = CountingUserService(user: user)
        let phaseService = StubPhaseService(earned: .discipline)
        let viewModel = StrengthGraduationViewModel(
            userService: userService,
            workoutLogService: MockWorkoutLogService(logs: []),
            phaseService: phaseService
        )

        await viewModel.evaluate()

        XCTAssertTrue(viewModel.earnedStrength, "persisted Strength remains the effective earned phase")
        let persistedPhase = await userService.user?.phase
        let phaseAdvanceCount = await userService.phaseAdvanceCount
        let phaseCallCount = await phaseService.phaseCallCount
        XCTAssertEqual(persistedPhase, .strength)
        XCTAssertEqual(phaseAdvanceCount, 0, "a current phase must not be rewritten")
        XCTAssertEqual(phaseCallCount, 0, "a current phase needs no reevaluation")
    }

    func testNoUserDoesNotTriggerTheReveal() async {
        let viewModel = StrengthGraduationViewModel(
            userService: MockUserService(user: nil),
            workoutLogService: MockWorkoutLogService(logs: []),
            phaseService: StubPhaseService(earned: .strength)
        )

        await viewModel.evaluate()

        XCTAssertFalse(viewModel.earnedStrength, "with no profile there is nothing to congratulate; the reveal must stay closed")
    }

    /// The path with no Welcome Page - straight after onboarding - still waits behind the preparation
    /// state. A cold launch waits behind the Welcome Page instead
    /// (`testTheWelcomePageCoversTheLaunchAndHoldsTheGraduationUntilLetsGo`).
    func testRootWaitsForReconciliationBeforeGeneratingPhaseDependentTabs() async throws {
        let suiteName = "StrengthGraduationViewModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appState = AppState(userDefaults: defaults)
        try appState.linkAccount(AccountIdentity(userId: "user_test", email: nil, method: .email))
        appState.isOnboarded = true
        appState.markWelcomeSeen()
        let userService = GatedPhaseUserService(user: MockPersistence.sampleUser)
        let phaseService = StubPhaseService(earned: .strength)
        let base = ServiceContainer.mock()
        let services = ServiceContainer(
            exerciseService: base.exerciseService,
            workoutEngine: base.workoutEngine,
            sessionPolicyService: base.sessionPolicyService,
            consistencyService: base.consistencyService,
            phaseService: phaseService,
            userService: userService,
            workoutLogService: base.workoutLogService,
            activeSessionStore: base.activeSessionStore,
            sessionCompletionService: base.sessionCompletionService,
            healthKitService: base.healthKitService,
            subscriptionService: base.subscriptionService,
            premiumSessionAuthority: base.premiumSessionAuthority,
            authService: base.authService,
            analyticsService: base.analyticsService,
            accountDeletionService: base.accountDeletionService
        )

        let (host, window) = HostedSurface.host(
            RootView()
                .environment(\.services, services)
                .environment(appState),
            size: CGSize(width: 393, height: 852),
            settleFor: HostedSurface.settleInterval
        )
        defer {
            window.isHidden = true
            _ = host
        }

        await userService.waitUntilPhaseAdvanceStarts()
        let labelsBeforeRelease = AccessibilityTree.labels(in: host.view)
        XCTAssertTrue(labelsBeforeRelease.contains("Preparing today’s session"))
        XCTAssertFalse(labelsBeforeRelease.contains("Today"))

        await userService.releasePhaseAdvance()
        try? await Task.sleep(nanoseconds: 100_000_000)
        HostedSurface.pump(for: 0.2)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        HostedSurface.pump(for: 0.1)

        let labelsAfterRelease = AccessibilityTree.labels(in: host.view)
        let persistedPhase = await userService.user?.phase
        XCTAssertTrue(labelsAfterRelease.contains("Today"), "tabs never appeared: \(labelsAfterRelease)")
        XCTAssertFalse(
            labelsAfterRelease.contains("Preparing today’s session"),
            "preparation remained after reconciliation: \(labelsAfterRelease)"
        )
        XCTAssertEqual(persistedPhase, .strength)
    }

    /// US-HO01: on a cold launch the Welcome Page replaces the launch spinner - the reconciliation runs
    /// behind it with "Let's go" waiting - and a graduation reveal decided meanwhile waits for "Let's go"
    /// rather than stacking on the page, its one-shot flag untouched until it is shown.
    func testTheWelcomePageCoversTheLaunchAndHoldsTheGraduationUntilLetsGo() async throws {
        let suiteName = "StrengthGraduationViewModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appState = AppState(userDefaults: defaults)
        try appState.linkAccount(AccountIdentity(userId: "user_test", email: nil, method: .email))
        appState.isOnboarded = true
        XCTAssertTrue(appState.isWelcomePending)
        let userService = GatedPhaseUserService(user: MockPersistence.sampleUser)
        let base = ServiceContainer.mock()
        let services = ServiceContainer(
            exerciseService: base.exerciseService,
            workoutEngine: base.workoutEngine,
            sessionPolicyService: base.sessionPolicyService,
            consistencyService: base.consistencyService,
            phaseService: StubPhaseService(earned: .strength),
            userService: userService,
            workoutLogService: base.workoutLogService,
            activeSessionStore: base.activeSessionStore,
            sessionCompletionService: base.sessionCompletionService,
            healthKitService: base.healthKitService,
            subscriptionService: base.subscriptionService,
            premiumSessionAuthority: base.premiumSessionAuthority,
            authService: base.authService,
            analyticsService: base.analyticsService,
            accountDeletionService: base.accountDeletionService
        )

        let (host, window) = HostedSurface.host(
            RootView()
                .environment(\.services, services)
                .environment(appState),
            size: CGSize(width: 393, height: 852),
            settleFor: HostedSurface.settleInterval
        )
        defer {
            window.isHidden = true
            _ = host
        }

        await userService.waitUntilPhaseAdvanceStarts()
        let labelsBeforeRelease = AccessibilityTree.labels(in: host.view)
        XCTAssertTrue(labelsBeforeRelease.contains(WelcomeCopy.letsGo), "\(labelsBeforeRelease)")
        XCTAssertFalse(labelsBeforeRelease.contains("Preparing today’s session"), "the Welcome Page replaces the spinner")
        XCTAssertFalse(labelsBeforeRelease.contains("Today"), "the tabs wait for the reconciliation")

        await userService.releasePhaseAdvance()
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            HostedSurface.pump(for: 0.05)
            if AccessibilityTree.labels(in: host.view).contains("Today") { break }
        }
        let spokenBehindWelcome = AccessibilityTree.spokenStrings(in: host.view)
        XCTAssertTrue(appState.isWelcomePending)
        XCTAssertFalse(appState.hasCelebratedStrengthGraduation, "nothing is shown over the Welcome Page")
        XCTAssertFalse(spokenBehindWelcome.contains { $0.localizedCaseInsensitiveContains("You've earned the Strength Phase") })

        appState.markWelcomeSeen()
        var spoken: [String] = []
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            HostedSurface.pump(for: 0.05)
            spoken = AccessibilityTree.spokenStrings(in: host.view)
            if spoken.contains(where: { $0.localizedCaseInsensitiveContains("You've earned the Strength Phase") }) { break }
        }
        XCTAssertTrue(spoken.contains { $0.localizedCaseInsensitiveContains("You've earned the Strength Phase") }, "\(spoken)")
        XCTAssertTrue(appState.hasCelebratedStrengthGraduation)
        XCTAssertFalse(AccessibilityTree.labels(in: host.view).contains(WelcomeCopy.letsGo))
    }

    func testPastCelebrationDoesNotPromoteAUserWhoNoLongerQualifies() async throws {
        let suiteName = "StrengthGraduationViewModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appState = AppState(userDefaults: defaults)
        try appState.linkAccount(AccountIdentity(userId: "user_test", email: nil, method: .email))
        appState.isOnboarded = true
        appState.markStrengthGraduationCelebrated()
        let userService = CountingUserService(user: MockPersistence.sampleUser)
        let phaseService = StubPhaseService(earned: .discipline)
        let viewModel = StrengthGraduationViewModel(
            userService: userService,
            workoutLogService: MockWorkoutLogService(logs: []),
            phaseService: phaseService
        )

        await viewModel.evaluate()

        let persistedPhase = await userService.user?.phase
        let phaseAdvanceCount = await userService.phaseAdvanceCount
        let phaseCallCount = await phaseService.phaseCallCount
        XCTAssertTrue(appState.hasCelebratedStrengthGraduation)
        XCTAssertFalse(viewModel.earnedStrength)
        XCTAssertEqual(persistedPhase, .discipline)
        XCTAssertEqual(phaseAdvanceCount, 0)
        XCTAssertEqual(phaseCallCount, 1)
    }

    /// Product-level evidence for the production reconciliation path: a persisted Discipline user
    /// with qualifying durable history opens the real app shell, waits behind the preparation state,
    /// is ratcheted to Strength through the real evaluator, and sees the graduation reveal. The same
    /// reloaded aggregate then reaches the difficulty-five catalog skill that US-SP01 gates on phase.
    func testRealAppOpenPersistsStrengthPresentsGraduationAndUnlocksHarderWork() async throws {
        let suiteName = "StrengthGraduationViewModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appState = AppState(userDefaults: defaults)
        try appState.linkAccount(AccountIdentity(userId: "user_test", email: nil, method: .email))
        appState.isOnboarded = true
        // Past the cold-launch Welcome Page ("Let's go"), where the graduation reveal is shown.
        appState.markWelcomeSeen()

        let persistence = MockPersistence.controller()
        let userService = CoreDataUserService(context: persistence.viewContext)
        let workoutLogService = CoreDataWorkoutLogService(context: persistence.viewContext)
        let disciplineUser = MockPersistence.sampleUser
        try await userService.save(disciplineUser)

        let exerciseService = try MockExerciseService()
        let library = try await exerciseService.exercises()
        let logs = Self.sustainedHistory(weeks: 10) + Self.competenceLogs(library: library)
        for log in logs {
            try await workoutLogService.save(log)
        }

        let phaseService = PhaseEvaluatorService(
            exerciseService: exerciseService,
            now: { Self.asOf },
            calendar: Self.calendar
        )
        let base = ServiceContainer.mock()
        let services = ServiceContainer(
            exerciseService: exerciseService,
            workoutEngine: base.workoutEngine,
            sessionPolicyService: base.sessionPolicyService,
            consistencyService: base.consistencyService,
            phaseService: phaseService,
            userService: userService,
            workoutLogService: workoutLogService,
            activeSessionStore: base.activeSessionStore,
            sessionCompletionService: base.sessionCompletionService,
            healthKitService: base.healthKitService,
            subscriptionService: base.subscriptionService,
            premiumSessionAuthority: base.premiumSessionAuthority,
            authService: base.authService,
            analyticsService: base.analyticsService,
            accountDeletionService: base.accountDeletionService
        )

        let (host, window) = HostedSurface.host(
            RootView()
                .environment(\.services, services)
                .environment(appState),
            size: CGSize(width: 393, height: 852),
            settleFor: HostedSurface.settleInterval
        )
        defer {
            window.isHidden = true
            _ = host
        }

        var spoken: [String] = []
        var persisted = disciplineUser
        for _ in 0..<30 {
            try await Task.sleep(nanoseconds: 100_000_000)
            HostedSurface.pump(for: 0.05)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()

            let reloaded = try await userService.currentUser()
            persisted = try XCTUnwrap(reloaded)
            spoken = AccessibilityTree.spokenStrings(in: host.view)
            if persisted.phase == .strength,
               spoken.contains(where: { $0.localizedCaseInsensitiveContains("You've earned the Strength Phase") }) {
                break
            }
        }

        XCTAssertEqual(persisted.phase, .strength, "app-open reconciliation must persist the earned phase")
        XCTAssertTrue(
            spoken.contains(where: { $0.localizedCaseInsensitiveContains("You've earned the Strength Phase") }),
            "the user must see the graduation after reconciliation; spoke: \(spoken)"
        )
        XCTAssertTrue(appState.hasCelebratedStrengthGraduation, "the reveal must be one-shot before presentation")
        XCTAssertEqual(disciplineUser.profile.fitnessLevel, .intermediate)
        XCTAssertTrue(
            spoken.contains(where: { $0.localizedCaseInsensitiveContains("not only the classics") }),
            "an intermediate user, held to the staples until now, is told every movement opens; spoke: \(spoken)"
        )

        let eligibleIds = ExercisePoolFilter
            .eligiblePool(from: library, user: persisted, recentLogs: logs)
            .map(\.id)
        XCTAssertTrue(
            eligibleIds.contains("push_one_arm"),
            "the persisted Strength phase must engage US-SP01's real difficulty-five skill"
        )

        HostedSurface.pump(for: 0.2)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        let image = HostedSurface.capture(host.view, size: CGSize(width: 393, height: 852))
        let imagePath = try EvidenceOutput.write(
            image,
            named: "01-real-app-open-strength-graduation.png",
            for: "persist-earned-phase-transition"
        )
        let transcript = """
        # Earned-phase production lifecycle

        - Entry surface: `RootView` for an onboarded account
        - Persistence: in-memory `CoreDataUserService` and `CoreDataWorkoutLogService`
        - Evaluator: real `PhaseEvaluatorService` over the bundled exercise catalog
        - Durable qualifying history: \(logs.count) workout logs
        - Phase before app open: \(disciplineUser.phase.rawValue)
        - Phase reloaded after reconciliation: \(persisted.phase.rawValue)
        - One-shot graduation marked before presentation: \(appState.hasCelebratedStrengthGraduation)
        - Downstream real catalog skill `push_one_arm` eligible: \(eligibleIds.contains("push_one_arm"))
        - User-visible VoiceOver surface: \(spoken.joined(separator: " | "))
        - Screenshot: \(imagePath)
        """
        _ = try EvidenceOutput.write(
            transcript + "\n",
            named: "02-lifecycle-and-unlock-transcript.md",
            for: "persist-earned-phase-transition"
        )
    }

    // MARK: - The weekly goal moves to two (ADR-0037)

    /// Intent (ADR-0037): an existing user who trains twice a week and qualifies under the two-session week earns
    /// the Strength Phase on their next open, and their stored weekly goal of 3 moves to 2. The user record is
    /// written as a build before ADR-0037 saved it (a weekly goal of 3, no revision) into the Core Data store,
    /// beside thirteen weeks of Monday-and-Thursday sessions the production engine played.
    func testAnExistingTwiceAWeekUserMovesToTwoAndEarnsTheStrengthPhaseOnOpen() async throws {
        let played = try await SteadyTraining.play(
            user: SteadyTraining.newUser(level: .beginner),
            minutes: 15,
            days: 0..<(13 * 7),
            sessionDays: [0, 3]
        )
        let lastDay = SteadyTraining.day(of: try XCTUnwrap(played.logs.last).completedAt)
        let asOf = SteadyTraining.date(day: lastDay)
        let exerciseService = try MockExerciseService()
        let library = try await exerciseService.exercises()
        XCTAssertEqual(
            PhaseEvaluator.evaluate(logs: played.logs, weeklyGoal: 3, library: library, level: .beginner, asOf: asOf, calendar: SteadyTraining.calendar),
            .discipline,
            "under a weekly goal of 3 this history never qualifies, so only the move can earn it"
        )

        let persistence = MockPersistence.controller()
        let context = persistence.viewContext
        let userService = CoreDataUserService(context: context)
        let workoutLogService = CoreDataWorkoutLogService(context: context)
        var stored = SteadyTraining.newUser(level: .beginner)
        stored.consistency.score = 67
        try await userService.save(stored)
        try await context.perform {
            let record = try XCTUnwrap(try context.fetch(CDUser.fetchRequest()).first)
            record.consistencyData = Data(
                #"{"weeklyGoal":3,"score":67,"workoutsThisWeek":2,"longestChain":0,"totalWorkoutsCompleted":26,"totalMinutesExercised":390}"#.utf8
            )
            try context.save()
        }
        for log in played.logs {
            try await workoutLogService.save(log)
        }

        let viewModel = StrengthGraduationViewModel(
            userService: userService,
            workoutLogService: workoutLogService,
            phaseService: PhaseEvaluatorService(exerciseService: exerciseService, now: { asOf }, calendar: SteadyTraining.calendar),
            consistencyService: ConsistencyScoreService(now: { asOf }, calendar: SteadyTraining.calendar)
        )
        await viewModel.evaluate()

        let loaded = try await userService.currentUser()
        let reloaded = try XCTUnwrap(loaded)
        XCTAssertTrue(viewModel.earnedStrength)
        XCTAssertEqual(reloaded.phase, .strength)
        XCTAssertEqual(reloaded.consistency.weeklyGoal, 2)
        XCTAssertEqual(reloaded.consistency.weeklyGoalRevision, Consistency.currentWeeklyGoalRevision)
        XCTAssertEqual(Int(reloaded.consistency.score.rounded()), 100, "the moved record's score is recounted on the two-session week")
        let savedJSON = try await context.perform {
            String(decoding: try XCTUnwrap(try context.fetch(CDUser.fetchRequest()).first?.consistencyData), as: UTF8.self)
        }
        XCTAssertTrue(savedJSON.contains(#""weeklyGoal":2"#), savedJSON)
        XCTAssertTrue(savedJSON.contains(#""weeklyGoalRevision":1"#), savedJSON)
    }

    /// A failed history read moves nothing: a score is never recounted over a history that did not load.
    func testAFailedHistoryReadLeavesAStoredLegacyGoalUnsaved() async throws {
        var user = MockPersistence.sampleUser
        user.consistency.weeklyGoalRevision = Consistency.legacyWeeklyGoalRevision
        let userService = CountingUserService(user: user)
        let viewModel = StrengthGraduationViewModel(
            userService: userService,
            workoutLogService: FailingWorkoutLogService(),
            phaseService: StubPhaseService(earned: .discipline),
            consistencyService: ConsistencyScoreService()
        )

        await viewModel.evaluate()

        let saveCount = await userService.saveCount
        XCTAssertEqual(saveCount, 0)
    }

    /// The move saves onto a fresh read and changes only the consistency record: it runs beside the launch
    /// sync, and a profile pulled while the history loads (here an injury flag set on another device) must
    /// survive it rather than be overwritten and re-uploaded as newer.
    func testTheWeeklyGoalMoveKeepsAProfilePulledWhileTheHistoryLoads() async throws {
        var user = MockPersistence.sampleUser
        user.consistency.weeklyGoalRevision = Consistency.legacyWeeklyGoalRevision
        user.profile.injuries = []
        let userService = CountingUserService(user: user)
        let onAnotherDevice = user
        let viewModel = StrengthGraduationViewModel(
            userService: userService,
            workoutLogService: PullingWorkoutLogService {
                var pulled = onAnotherDevice
                pulled.profile.injuries = ["knee"]
                try await userService.save(pulled)
            },
            phaseService: StubPhaseService(earned: .discipline),
            consistencyService: ConsistencyScoreService()
        )

        await viewModel.evaluate()

        let stored = await userService.user
        let saved = try XCTUnwrap(stored)
        XCTAssertEqual(saved.profile.injuries, ["knee"])
        XCTAssertEqual(saved.consistency.weeklyGoalRevision, Consistency.currentWeeklyGoalRevision)
    }

    // MARK: - End to end over the real evaluator + real catalog (the PRD Validation setup)

    /// Logs that have just crossed the real earn threshold - sustained consistency over the full window
    /// plus every foundation's entry tier cleared - make the real `PhaseEvaluatorService` report
    /// `.strength`, and the view model fires. This proves the wiring reaches the same gate the engine
    /// uses, not just a stub.
    func testRealLogsCrossingTheEarnThresholdTriggerTheReveal() async throws {
        let exerciseService = try MockExerciseService()
        let library = try await exerciseService.exercises()
        let logs = Self.sustainedHistory(weeks: 10) + Self.competenceLogs(library: library)
        let userService = CountingUserService(user: MockPersistence.sampleUser)

        let viewModel = StrengthGraduationViewModel(
            userService: userService,
            workoutLogService: MockWorkoutLogService(logs: logs),
            phaseService: PhaseEvaluatorService(exerciseService: exerciseService, now: { Self.asOf }, calendar: Self.calendar)
        )

        await viewModel.evaluate()

        XCTAssertTrue(viewModel.earnedStrength, "real earn-threshold logs should resolve to .strength and fire the reveal")
        let persistedPhase = await userService.user?.phase
        XCTAssertEqual(persistedPhase, .strength, "the real evaluator's result is persisted")
    }

    /// The ratchet under the new foundations (ADR-0006): a user who already *earned* Strength keeps it
    /// even though their history, recalculated under Push/Pull/Legs/Core, no longer clears a foundation
    /// (here Pull, which the old rules never asked for). The real evaluator, asked directly, reads the
    /// same history as Discipline - and the persisted phase is neither re-evaluated down nor rewritten.
    func testEarnedStrengthSurvivesTheNewFoundationsRecalculation() async throws {
        let exerciseService = try MockExerciseService()
        let library = try await exerciseService.exercises()
        let logs = Self.sustainedHistory(weeks: 10) + Self.competenceLogs(library: library, excluding: [.pull])

        let evaluator = PhaseEvaluatorService(exerciseService: exerciseService, now: { Self.asOf }, calendar: Self.calendar)
        var user = MockPersistence.sampleUser
        let recalculated = try await evaluator.phase(for: user, recentLogs: logs)
        XCTAssertEqual(recalculated, .discipline, "under the new rules this history no longer clears Pull")

        user.phase = .strength
        let userService = CountingUserService(user: user)
        let viewModel = StrengthGraduationViewModel(
            userService: userService,
            workoutLogService: MockWorkoutLogService(logs: logs),
            phaseService: evaluator
        )

        await viewModel.evaluate()

        XCTAssertTrue(viewModel.earnedStrength, "an earned Strength Phase is never revoked by a rule change")
        let persistedPhase = await userService.user?.phase
        let phaseAdvanceCount = await userService.phaseAdvanceCount
        XCTAssertEqual(persistedPhase, .strength)
        XCTAssertEqual(phaseAdvanceCount, 0, "and it is not rewritten")
    }

    /// Real end to end: with sustained consistency, every foundation but Legs' hinge side does not
    /// earn Strength - the gate reads the real catalog's Legs as two required sides.
    func testRealHistoryMissingOneLegsSideDoesNotEarnStrength() async throws {
        let exerciseService = try MockExerciseService()
        let library = try await exerciseService.exercises()
        let hingeLine = try XCTUnwrap(StrengthFoundation.legs.lines.last)
        let logs = Self.sustainedHistory(weeks: 10) + Self.competenceLogs(library: library)
            .filter { $0.exercises.first?.movementPattern != hingeLine.pattern }

        let phase = try await PhaseEvaluatorService(exerciseService: exerciseService, now: { Self.asOf }, calendar: Self.calendar)
            .phase(for: MockPersistence.sampleUser, recentLogs: logs)

        XCTAssertEqual(phase, .discipline)
    }

    /// The negative end-to-end control: a fresh user with no history stays Discipline through the real
    /// evaluator, so the reveal never fires - guarding against a wiring that always reports Strength.
    func testRealFreshHistoryDoesNotTriggerTheReveal() async throws {
        let exerciseService = try MockExerciseService()

        let viewModel = StrengthGraduationViewModel(
            userService: MockUserService(user: MockPersistence.sampleUser),
            workoutLogService: MockWorkoutLogService(logs: []),
            phaseService: PhaseEvaluatorService(exerciseService: exerciseService, now: { Self.asOf }, calendar: Self.calendar)
        )

        await viewModel.evaluate()

        XCTAssertFalse(viewModel.earnedStrength, "a user with no history has earned nothing yet")
    }

    // MARK: - Real earn-threshold fixture

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 1
        return calendar
    }()

    private static let asOf = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 7, day: 8, hour: 12))!

    private static func date(weeksAgo: Int, dayOffset: Int = 0) -> Date {
        calendar.date(byAdding: .day, value: -(weeksAgo * 7 + dayOffset), to: asOf)!
    }

    /// `weeklyGoal` on-goal show-up sessions per week across `weeks` weeks - a fully sustained history
    /// whose Consistency Score clears the bar over the full ~8-week window.
    private static func sustainedHistory(weeks: Int, weeklyGoal: Int = 3) -> [WorkoutLog] {
        (0..<weeks).flatMap { w in
            (0..<weeklyGoal).map { d in
                WorkoutLog(
                    id: UUID(), workoutId: UUID(),
                    completedAt: date(weeksAgo: w, dayOffset: d),
                    requestedMinutes: 15, durationMinutes: 15, wasReturn: false,
                    shape: .singleFocus, focusPillar: .strength, perceivedDifficulty: nil,
                    exercises: []
                )
            }
        }
    }

    /// One clearing log per foundation line (Push, Pull, both sides of Legs, Core), each derived from
    /// the **real** catalog: it takes the line's first counting entry rung and logs a generous,
    /// non-skipped performance that clears whatever `advancementCriteria` that entry carries - so the
    /// fixture stays correct as the catalog evolves rather than hard-coding exercise ids. `excluding`
    /// leaves a foundation uncleared.
    private static func competenceLogs(library: [Exercise], excluding: Set<StrengthFoundation> = []) -> [WorkoutLog] {
        StrengthFoundation.allLines.compactMap { line in
            guard !excluding.contains(line.foundation),
                  let entry = line.countingExercises(in: library).first else { return nil }
            let pattern = line.pattern

            // Five generous sets each carrying both a big rep count and a big hold, so it clears any
            // "{sets}x{target}" criteria whether the entry is rep-based or a hold.
            let sets = (0..<5).map { _ in CompletedSet(reps: 1000, durationSeconds: 1000) }
            return WorkoutLog(
                id: UUID(), workoutId: UUID(),
                completedAt: date(weeksAgo: 0, dayOffset: 0),
                requestedMinutes: 20, durationMinutes: 20, wasReturn: false,
                shape: .singleFocus, focusPillar: .strength, perceivedDifficulty: nil,
                exercises: [
                    LoggedExercise(
                        id: UUID(), exerciseId: entry.id, pillar: entry.pillar,
                        movementPattern: pattern, completedSets: sets, skipped: false
                    )
                ]
            )
        }
    }
}

/// A `PhaseServiceProtocol` that reports a fixed earned phase, so the crossing decision can be tested
/// without standing up the real evaluator and its earn-threshold fixture.
private actor StubPhaseService: PhaseServiceProtocol {
    let earned: Phase
    private(set) var phaseCallCount = 0

    init(earned: Phase) {
        self.earned = earned
    }

    func phase(for user: User, recentLogs: [WorkoutLog]) async throws -> Phase {
        phaseCallCount += 1
        return earned
    }

    func progress(for user: User, recentLogs: [WorkoutLog]) async throws -> PhaseProgress {
        PhaseProgress(
            activeWeeks: 0, requiredWeeks: PhaseEvaluator.sustainedWeeks,
            currentScore: 0, scoreThreshold: PhaseEvaluator.consistencyThreshold, foundations: []
        )
    }
}

private struct FailingWorkoutLogService: WorkoutLogServiceProtocol {
    struct ReadFailed: Error {}

    func workoutLogs(from startDate: Date?, to endDate: Date?) async throws -> [WorkoutLog] { throw ReadFailed() }
    func save(_ log: WorkoutLog) async throws {}
    func deleteLog(id: UUID) async throws {}
    func deleteAllLogs() async throws {}
}

/// Stands in for a sync pull that lands while the history is read.
private struct PullingWorkoutLogService: WorkoutLogServiceProtocol {
    let pull: @Sendable () async throws -> Void

    func workoutLogs(from startDate: Date?, to endDate: Date?) async throws -> [WorkoutLog] {
        try await pull()
        return []
    }
    func save(_ log: WorkoutLog) async throws {}
    func deleteLog(id: UUID) async throws {}
    func deleteAllLogs() async throws {}
}

private actor CountingUserService: UserServiceProtocol {
    private(set) var user: User?
    private(set) var saveCount = 0
    private(set) var phaseAdvanceCount = 0

    init(user: User?) {
        self.user = user
    }

    func currentUser() async throws -> User? { user }

    func save(_ user: User) async throws {
        saveCount += 1
        let persistedPhase = self.user?.phase
        self.user = persistedPhase.map { user.advancingPhase(to: $0) } ?? user
    }

    func advancePhase(to earnedPhase: Phase, for userId: String) async throws -> User? {
        phaseAdvanceCount += 1
        guard let user, user.id == userId else { return nil }
        let advanced = user.advancingPhase(to: earnedPhase)
        self.user = advanced
        return advanced
    }

    func deleteCurrentUser() async throws {
        user = nil
    }
}

private actor GatedPhaseUserService: UserServiceProtocol {
    private(set) var user: User?
    private var phaseAdvanceStarted = false
    private var phaseAdvanceReleased = false
    private var startedContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    init(user: User?) {
        self.user = user
    }

    func currentUser() async throws -> User? { user }

    func save(_ user: User) async throws {
        let persistedPhase = self.user?.phase
        self.user = persistedPhase.map { user.advancingPhase(to: $0) } ?? user
    }

    func advancePhase(to earnedPhase: Phase, for userId: String) async throws -> User? {
        phaseAdvanceStarted = true
        startedContinuation?.resume()
        startedContinuation = nil
        if !phaseAdvanceReleased {
            await withCheckedContinuation { releaseContinuation = $0 }
        }
        guard let user, user.id == userId else { return nil }
        let advanced = user.advancingPhase(to: earnedPhase)
        self.user = advanced
        return advanced
    }

    func deleteCurrentUser() async throws { user = nil }

    func waitUntilPhaseAdvanceStarts() async {
        if phaseAdvanceStarted { return }
        await withCheckedContinuation { startedContinuation = $0 }
    }

    func releasePhaseAdvance() {
        phaseAdvanceReleased = true
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}
