import XCTest
@testable import RepToday

/// Building, keeping and replaying workouts of one's own without the Coach: PRD "goal plans, own workouts,
/// spoken coaching" M4 (US-OW01 to US-OW03, ADR-0031). Each test names the criterion or validation test it
/// holds.
@MainActor
final class MyWorkoutsTests: XCTestCase {

    private let asOf = TrainingDayFixtures.asOf
    private let premium = Subscription(tier: .premium, provider: .apple, expiresAt: nil, trialEndsAt: nil)

    private func library() async throws -> [Exercise] {
        try await MockExerciseService().exercises()
    }

    private func exercise(_ id: String) async throws -> Exercise {
        let movements = try await library()
        return try XCTUnwrap(movements.first { $0.id == id }, id)
    }

    /// The list as Today opens it, for `user` with `workouts` already saved.
    private func makeViewModel(
        subscription: RepToday.Subscription,
        saved workouts: [CustomWorkout] = [],
        user: User = TrainingDayFixtures.user(),
        store: (any CustomWorkoutServiceProtocol)? = nil
    ) async throws -> MyWorkoutsViewModel {
        let asOf = asOf
        let viewModel = MyWorkoutsViewModel(
            customWorkouts: store ?? InMemoryCustomWorkoutService(workouts: workouts),
            exerciseService: try MockExerciseService(),
            userService: MockUserService(user: user),
            subscriptionService: MockSubscriptionService(subscription: subscription),
            premiumSessionAuthority: PremiumSessionAuthority(),
            now: { asOf }
        )
        await viewModel.load()
        return viewModel
    }

    /// A workout the user built: two movements from the list and one typed move.
    private func garageCircuit() async throws -> CustomWorkout {
        var workout = CustomWorkout.blank(now: asOf)
        workout.title = "Garage circuit"
        workout.steps = [
            .new(try await exercise("push_one_arm")),
            .new(try await exercise("core_forearm_plank")),
            CustomWorkoutStep(id: UUID(), name: "Bear crawl", exerciseId: nil, sets: 2, reps: nil, seconds: 40, perSide: false, restSeconds: 20),
        ]
        return workout
    }

    private func accepted(_ workout: CustomWorkout) -> CustomWorkout {
        var workout = workout
        workout.acceptedAt = asOf
        return workout
    }

    // MARK: - Building (US-OW01)

    func testSavingABuiltWorkoutAcceptsItAndKeepsEveryStepWithNoCoachBehindIt() async throws {
        let viewModel = try await makeViewModel(subscription: premium)
        let built = try await garageCircuit()

        let saved = await viewModel.save(built)

        XCTAssertTrue(saved)
        let workout = try XCTUnwrap(viewModel.workouts.first)
        XCTAssertEqual(viewModel.workouts.count, 1)
        XCTAssertEqual(workout.title, "Garage circuit")
        XCTAssertEqual(workout.steps, built.steps)
        XCTAssertEqual(workout.steps.map(\.name), ["One-Arm Push-Up", "Forearm Plank", "Bear crawl"])
        XCTAssertTrue(workout.isAccepted, "saving it is accepting it, so it can play")
        XCTAssertFalse(workout.isCoachWritten)
        XCTAssertNil(workout.messageId)
        XCTAssertNotNil(viewModel.playback(of: workout))
    }

    /// "Building and saving work offline": nothing but this phone's store is asked, and the account gets it
    /// once there is a connection again.
    func testBuildingAndSavingOfflineWaitsForTheAccount() async throws {
        let stack = SyncTestStack()
        let server = FakeAccountServer()
        await server.setOffline(true)
        let viewModel = try await makeViewModel(subscription: premium, store: stack.customWorkouts)

        let saved = await viewModel.save(try await garageCircuit())

        XCTAssertTrue(saved)
        let id = try XCTUnwrap(viewModel.workouts.first).id.uuidString
        do {
            try await stack.engine(server).sync()
            XCTFail("the account is out of reach")
        } catch {}
        let waiting = try await stack.outbox()
        XCTAssertEqual(waiting, ["customWorkout:\(id)"], "still queued")

        await server.setOffline(false)
        try await stack.engine(server).sync()
        let uploaded = await server.rows(of: .customWorkout).map(\.recordId)
        XCTAssertEqual(uploaded, [id])
    }

    func testAnUnnamedWorkoutGetsANameAndAnEmptyOneIsNotSaved() async throws {
        let viewModel = try await makeViewModel(subscription: premium)
        let empty = await viewModel.save(.blank(now: asOf))
        XCTAssertFalse(empty)
        XCTAssertEqual(viewModel.workouts, [])

        var unnamed = try await garageCircuit()
        unnamed.title = "   "
        let saved = await viewModel.save(unnamed)
        XCTAssertTrue(saved)
        XCTAssertEqual(viewModel.workouts.map(\.title), ["My workout"])
    }

    /// "A typed move's name is at most 60 characters and shows as text only."
    func testATypedNameIsOneLineOfAtMostSixtyCharacters() {
        XCTAssertEqual(
            CustomWorkout.singleLineName("  Bear\ncrawl\t  to the   door ", limit: CustomWorkout.maxTypedNameLength),
            "Bear crawl to the door"
        )
        let long = String(repeating: "a", count: 61)
        XCTAssertEqual(
            CustomWorkout.singleLineName(long, limit: CustomWorkout.maxTypedNameLength),
            String(repeating: "a", count: 60)
        )
    }

    func testATypedMovePlaysAsTextOnly() async throws {
        let workout = accepted(try await garageCircuit())
        let playable = workout.playableWorkout(library: try await library(), now: asOf)
        let exercises = try XCTUnwrap(playable.blocks.first).exercises.map(\.exercise)
        XCTAssertEqual(exercises.map(\.displayName), ["One-Arm Push-Up", "Forearm Plank", "Bear crawl"])
        XCTAssertEqual(exercises.map { CustomWorkout.isTextOnly(exerciseId: $0.id) }, [false, false, true])
    }

    func testEditingKeepsItsPlaceAndWhatWasPlayedMeanwhile() async throws {
        var older = accepted(try await garageCircuit())
        older.createdAt = asOf.addingTimeInterval(-86_400)
        older.acceptedAt = older.createdAt
        var newer = accepted(try await garageCircuit())
        newer.title = "Desk break"
        let store = InMemoryCustomWorkoutService(workouts: [older, newer])
        let viewModel = try await makeViewModel(subscription: premium, store: store)

        // Played, on another device say, while it was open in the editor.
        let playedAt = asOf.addingTimeInterval(-600)
        try await store.markPlayed(id: older.id, at: playedAt)
        var edited = older
        edited.title = "Garage ladder"
        edited.steps.removeLast()
        let saved = await viewModel.save(edited)

        XCTAssertTrue(saved)
        XCTAssertEqual(viewModel.workouts.map(\.title), ["Desk break", "Garage ladder"])
        XCTAssertEqual(viewModel.workouts.last?.steps.count, 2)
        XCTAssertEqual(viewModel.workouts.last?.playedAt, [playedAt])
        XCTAssertEqual(viewModel.workouts.last?.acceptedAt, older.acceptedAt)
    }

    // MARK: - The movement list (US-OW01, VT-4.3)

    func testTheListHoldsTheHardestRungsAndNoRetiredMovement() async throws {
        let offered = MyWorkoutMovements.offered(library: try await library(), injuries: [], alongside: []).map(\.id)
        for rung in ["push_one_arm", "squat_pistol", "pull_floor_row_single_arm"] {
            XCTAssertTrue(offered.contains(rung), rung)
        }
        for retired in ["push_wall", "push_incline", "push_knee", "push_side_to_side"] {
            XCTAssertFalse(offered.contains(retired), retired)
        }
    }

    /// VT-4.3: flag an injury area, open the list: the movements it excludes are absent.
    func testAFlaggedInjuryLeavesItsMovementsOffTheList() async throws {
        let user = TrainingDayFixtures.user(injuries: [InjuryOption.wrists.rawValue])
        let viewModel = try await makeViewModel(subscription: premium, user: user)
        let offered = MyWorkoutMovements.offered(library: viewModel.library, injuries: viewModel.injuries, alongside: []).map(\.id)
        for loaded in ["push_standard", "push_one_arm", "push_pike"] {
            XCTAssertFalse(offered.contains(loaded), "\(loaded) loads the wrists")
        }
        XCTAssertTrue(offered.contains("squat_bodyweight"), "a movement that spares them stays")
    }

    /// VT-4.3: two movements that never share a session are never offered together, either way round.
    func testAPairThatNeverSharesASessionIsRefused() async throws {
        let movements = try await library()
        for (first, second) in [("core_bird_dog", "pull_bird_dog"), ("pull_floor_row", "pull_floor_row_single_arm")] {
            for (held, refused) in [(first, second), (second, first)] {
                let step = try await exercise(held)
                let offered = MyWorkoutMovements.offered(library: movements, injuries: [], alongside: [step]).map(\.id)
                XCTAssertFalse(offered.contains(refused), "\(refused) beside \(held)")
                XCTAssertTrue(offered.contains(held), "the same movement may be added twice")
            }
        }
    }

    // MARK: - Who sees and does what (US-OW02, US-OW03, VT-4.4)

    func testAFreeUserWithNoneSeesNoRow() async throws {
        let viewModel = try await makeViewModel(subscription: .free)
        XCTAssertFalse(viewModel.access.showsRow)
    }

    func testAMemberSeesTheRowAndBuilds() async throws {
        let viewModel = try await makeViewModel(subscription: premium)
        XCTAssertTrue(viewModel.access.showsRow, "a member sees it before saving a first one")
        guard case .editor(let workout, let isNew) = viewModel.build() else { return XCTFail("Build opens the builder") }
        XCTAssertTrue(isNew)
        XCTAssertEqual(workout.steps, [])
    }

    func testALapsedMemberPlaysAndDeletesButBuildingAndEditingOpenPremium() async throws {
        let saved = accepted(try await garageCircuit())
        let viewModel = try await makeViewModel(subscription: .free, saved: [saved])

        XCTAssertTrue(viewModel.access.showsRow)
        XCTAssertNotNil(viewModel.playback(of: saved))
        guard case .premium = viewModel.build() else { return XCTFail("Build opens the Premium screen") }
        guard case .premium = viewModel.edit(saved) else { return XCTFail("Edit opens the Premium screen") }

        await viewModel.delete(saved)
        XCTAssertEqual(viewModel.workouts, [])
        XCTAssertFalse(viewModel.access.showsRow, "nothing saved and no Premium: Today as it was")
    }

    /// US-OW03: "Renewing brings building and editing back with nothing lost."
    func testRenewingBringsBuildingBackWithNothingLost() async throws {
        let saved = accepted(try await garageCircuit())
        let store = InMemoryCustomWorkoutService(workouts: [saved])
        let lapsed = try await makeViewModel(subscription: .free, store: store)
        XCTAssertEqual(lapsed.access.building, .opensPremium)

        let renewed = try await makeViewModel(subscription: premium, store: store)
        XCTAssertEqual(renewed.workouts, [saved])
        guard case .editor(let workout, let isNew) = renewed.edit(saved) else { return XCTFail("Edit opens the builder") }
        XCTAssertFalse(isNew)
        XCTAssertEqual(workout, saved)
    }

    /// ADR-0026: Premium is never offered under 18, so there is no Premium screen to open.
    func testUnderEighteenIsNeverSentToThePremiumScreen() async throws {
        var user = TrainingDayFixtures.user()
        user.profile.age = 16
        let saved = accepted(try await garageCircuit())
        let viewModel = try await makeViewModel(subscription: .free, saved: [saved], user: user)
        XCTAssertEqual(viewModel.access.building, .hidden)
        XCTAssertNotNil(viewModel.playback(of: saved))
    }

    /// US-OW02: the list holds built and Coach-written workouts alike.
    func testTheListHoldsBuiltAndCoachWrittenWorkouts() async throws {
        let built = accepted(try await garageCircuit())
        var coach = CustomWorkout(draft: CoachFixture.draft, messageId: "m", proposalId: "p", library: try await library(), now: asOf.addingTimeInterval(-60))
        coach.acceptedAt = asOf
        let viewModel = try await makeViewModel(subscription: .free, saved: [built, coach])
        XCTAssertEqual(viewModel.workouts.map(\.isCoachWritten), [false, true])
    }

    // MARK: - A replay never advances a ladder (US-OW02, VT-4.2)

    /// Four clean sets at 30, the top of an intermediate's range, would clear Standard Push-Up as a Training
    /// Day. Replayed in a workout of one's own they leave Earned Reps, the rung, the Foundations and the
    /// Rotation where they were, and record one Outside Activity on the Push group.
    func testReplayingALadderMoveAtTheTopOfItsRangeMovesNoLadder() async throws {
        let services = ServiceContainer.mock()
        let user = TrainingDayFixtures.user()
        try await services.userService.save(user)
        try await services.workoutLogService.save(TrainingDayFixtures.log(
            [TrainingDayFixtures.station("push_standard", pattern: .push, value: 15, earned: 15)],
            completedAt: TrainingDayFixtures.date(daysAgo: 1)
        ))
        var workout = accepted(try await garageCircuit())
        workout.steps = [CustomWorkoutStep(id: UUID(), name: "Standard Push-Up", exerciseId: "push_standard", sets: 4, reps: 30, seconds: nil, perSide: false, restSeconds: 30)]
        try await services.customWorkoutService.save(workout)
        let before = try await standing(services)

        try await playToTheEnd(workout, services: services, user: user)

        let after = try await standing(services)
        XCTAssertEqual(after, before)
        XCTAssertEqual(after.earnedReps, 20, "one qualifying session from 15")
        XCTAssertEqual(after.rung, "push_standard")
        XCTAssertEqual(after.completedGroups, [.push])

        let activities = try await services.outsideActivityService.activities(from: nil, to: nil)
        XCTAssertEqual(activities.map(\.customWorkoutTitle), ["Garage circuit"])
        XCTAssertEqual(activities.first?.group, .push, "its main group gets a day off")
        let logs = try await services.workoutLogService.workoutLogs(from: nil, to: nil)
        XCTAssertEqual(logs.count, 1, "no session was logged")
        let played = try await services.customWorkoutService.workout(id: workout.id)
        XCTAssertEqual(played?.playedAt, [asOf])

        // The same work as a Training Day does move the ladder, so what is compared above can move.
        try await services.workoutLogService.save(TrainingDayFixtures.log(
            [TrainingDayFixtures.station("push_standard", pattern: .push, value: 30, earned: 30)], completedAt: asOf
        ))
        let trained = try await standing(services)
        XCTAssertEqual(trained.rung, "push_wide")
        XCTAssertNotEqual(trained.foundations, before.foundations)
    }

    private struct Standing: Equatable {
        var earnedReps: Int
        var rung: String?
        var foundations: [PhaseProgress.FoundationProgress]
        var completedGroups: Set<TrainingDay>
    }

    private func standing(_ services: ServiceContainer) async throws -> Standing {
        let movements = try await library()
        let logs = try await services.workoutLogService.workoutLogs(from: nil, to: nil)
        let activities = try await services.outsideActivityService.activities(from: nil, to: nil)
        let chain = movements.filter { $0.progressionChainId == "push_horizontal" }
        // The day after the replay, when both the day before and the replay itself are in the past.
        let tomorrow = TrainingDayFixtures.date(daysAgo: -1)
        return Standing(
            earnedReps: AdaptiveOverload.earned(for: try await exercise("push_standard"), level: .intermediate, recentLogs: logs),
            rung: ProgressionChainSelection.selectInChain(chain, eligibleIds: Set(chain.map(\.id)), recentLogs: logs, level: .intermediate)?.exercise.id,
            foundations: PhaseEvaluator.progress(logs: logs, library: movements, level: .intermediate, asOf: tomorrow, calendar: TrainingDayFixtures.calendar).foundations,
            completedGroups: TrainingRotation.state(logs: logs, activities: activities, asOf: tomorrow, calendar: TrainingDayFixtures.calendar).completed
        )
    }

    private func playToTheEnd(_ workout: CustomWorkout, services: ServiceContainer, user: User) async throws {
        let asOf = asOf
        let playback = try XCTUnwrap(CustomWorkoutPlayback(workout: workout, library: try await library(), user: user, now: asOf))
        let player = ActiveSessionViewModel(
            workout: playback.playable,
            user: user,
            completionService: playback.completionRecorder(services: services),
            now: { asOf }
        )
        player.start()
        for _ in 0..<4 {
            player.completeSet()
            player.skipRest()
        }
        XCTAssertTrue(player.isComplete)
        await player.completionTask?.value
    }
}
