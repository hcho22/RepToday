import SwiftUI
import XCTest
@testable import RepToday

extension AccountAgeGate {
    /// A gate for a known adult, for suites that are not about age.
    @MainActor static var adult: AccountAgeGate { known(34) }

    @MainActor static func known(_ age: Int?) -> AccountAgeGate {
        AccountAgeGate(knownAge: { age }, saveAnswer: { _ in }, refusedAge: { nil }, keepRefusal: { _ in })
    }
}

/// The age rules (ADR-0026) on the phone: the app from 13, an account from 16, the Coach and any Premium
/// offer from 18, and an unknown age counted as too young. `convex/sync.test.ts` and `convex/coach.test.ts`
/// cover the server's half of the same rules.
@MainActor
final class AgeRulesTests: XCTestCase {

    private static let now = CoachFixture.now
    private static let identity = AccountIdentity(userId: "user_stub_apple", email: nil, method: .apple)

    private static func user(age: Int, createdAt: Date = now) -> User {
        var user = MockPersistence.sampleUser
        user.createdAt = createdAt
        user.profile.age = age
        return user
    }

    private func makeAppState() throws -> AppState {
        let suite = "AgeRulesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return AppState(userDefaults: defaults)
    }

    // MARK: - The policy

    func testTheBoundaries() {
        let expected: [(age: Int?, account: Bool, coach: Bool, premium: Bool, ruledOut: Bool)] = [
            (nil, false, false, false, false),
            (12, false, false, false, true),
            (13, false, false, false, true),
            (15, false, false, false, true),
            (16, true, false, false, false),
            (17, true, false, false, false),
            (18, true, true, true, false),
        ]
        for row in expected {
            let name = row.age.map(String.init) ?? "unknown"
            XCTAssertEqual(AgePolicy.mayHaveAccount(row.age), row.account, name)
            XCTAssertEqual(AgePolicy.mayUseCoach(row.age), row.coach, name)
            XCTAssertEqual(AgePolicy.mayBeOfferedPremium(row.age), row.premium, name)
            XCTAssertEqual(AgePolicy.rulesOutAccount(row.age), row.ruledOut, name)
        }
        XCTAssertFalse(AgePolicy.answerRange.contains(12), "setup offers no age under 13")
        XCTAssertTrue(AgePolicy.answerRange.contains(13))
    }

    func testARecordedAgeGrowsByFullYearsAndNeverEarly() throws {
        let given = Date(timeIntervalSince1970: 1_780_000_000)
        let year = AgePolicy.ageingYear
        XCTAssertEqual(AgePolicy.age(recorded: 15, at: given, asOf: given), 15)
        XCTAssertEqual(AgePolicy.age(recorded: 15, at: given, asOf: given + year - 1), 15)
        XCTAssertEqual(AgePolicy.age(recorded: 15, at: given, asOf: given + year), 16)
        XCTAssertEqual(AgePolicy.age(recorded: 15, at: given, asOf: given + 3 * year), 18)
        XCTAssertEqual(AgePolicy.age(recorded: 15, at: given, asOf: given - year), 15, "a clock set back adds nothing")
        XCTAssertEqual(AgePolicy.age(recorded: 15, at: Date(timeIntervalSince1970: 0), asOf: given), 15, "a date before Rep Today adds nothing")
        for implausible in [-1, 0, 121] {
            XCTAssertNil(AgePolicy.age(recorded: implausible, at: given, asOf: given))
        }
        // An age answered after setup is counted from then, not from when the profile was made.
        var user = Self.user(age: 17, createdAt: given)
        user.profile.ageRecordedAt = given + 2 * year
        XCTAssertEqual(user.age(asOf: given + 2 * year), 17)
    }

    func testAProfileFromBeforeTheAgeDateStillDecodes() throws {
        let encoded = try JSONEncoder().encode(Self.user(age: 34).profile)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("ageRecordedAt"))
        let profile = try JSONDecoder().decode(UserProfile.self, from: encoded)
        XCTAssertNil(profile.ageRecordedAt)
    }

    // MARK: - Signing in

    /// Counts everything that would reach the sign-in provider.
    private actor SpyAuth: AccountAuthServiceProtocol {
        nonisolated let isConfigured = true
        private(set) var calls: [String] = []

        func currentIdentity() async -> AccountIdentity? { calls.append("session"); return nil }
        func signInWithApple() async throws -> AccountIdentity { calls.append("apple"); return AgeRulesTests.identity }
        func signInWithGoogle() async throws -> AccountIdentity { calls.append("google"); return AgeRulesTests.identity }
        func sendEmailCode(to email: String) async throws -> EmailCodeChallenge {
            calls.append("email")
            return EmailCodeChallenge(email: email)
        }
        func verifyEmailCode(_ code: String, for challenge: EmailCodeChallenge) async throws -> AccountIdentity {
            calls.append("code")
            return AgeRulesTests.identity
        }
        func sessionToken() async throws -> String? { calls.append("token"); return nil }
        func signOut() async { calls.append("signOut") }
    }

    private func tryEverySignIn(_ vm: AccountSignInViewModel) async {
        await vm.load()
        await vm.signInWithApple()
        await vm.signInWithGoogle()
        vm.email = "riley@example.com"
        await vm.sendCode()
        vm.code = "424242"
        await vm.verifyCode()
        await vm.retryFinishing()
    }

    func testNothingReachesTheSignInProviderUnder16() async {
        for age in [12, 13, 15] {
            let auth = SpyAuth()
            var finished = 0
            let vm = AccountSignInViewModel(auth: auth, ageGate: .known(age), context: .existingUser) { _ in finished += 1 }
            await tryEverySignIn(vm)
            XCTAssertEqual(vm.phase, .tooYoung, "\(age)")
            let calls = await auth.calls
            XCTAssertEqual(calls, [], "\(age)")
            XCTAssertEqual(finished, 0)
        }
    }

    func testAnUnknownAgeIsAskedBeforeAnythingIsSent() async {
        let auth = SpyAuth()
        let vm = AccountSignInViewModel(auth: auth, ageGate: .known(nil), context: .existingUser) { _ in }
        await tryEverySignIn(vm)
        XCTAssertEqual(vm.phase, .askingAge)
        XCTAssertTrue(vm.isAboutAge)
        XCTAssertFalse(vm.showsScreenHeading, "nothing is said about an account before the age is known")
        let calls = await auth.calls
        XCTAssertEqual(calls, [])
    }

    func testSixteenAndOverSignInAsBefore() async {
        for age in [16, 17, 18, 34] {
            let auth = SpyAuth()
            let vm = AccountSignInViewModel(auth: auth, ageGate: .known(age), context: .existingUser) { _ in }
            await vm.load()
            XCTAssertEqual(vm.phase, .choosing)
            await vm.signInWithApple()
            let calls = await auth.calls
            XCTAssertEqual(calls, ["session", "apple"], "\(age)")
        }
    }

    func testAnAnswerUnder16CannotBeTriedAgain() async throws {
        let appState = try makeAppState()
        var current: Int?
        func gate() -> AccountAgeGate {
            AccountAgeGate(
                knownAge: { current },
                saveAnswer: { current = $0 },
                refusedAge: { appState.refusedAccountAge?.age(asOf: Self.now) },
                keepRefusal: { appState.keepRefusedAccountAge($0, at: Self.now) }
            )
        }
        let auth = SpyAuth()
        let vm = AccountSignInViewModel(auth: auth, ageGate: gate(), context: .onboarding) { _ in }
        await vm.load()
        await vm.answerAge(15)
        XCTAssertEqual(vm.phase, .tooYoung)
        await vm.answerAge(30)
        XCTAssertEqual(vm.phase, .tooYoung)

        // Not by changing the answer, and not in a new flow after closing the app.
        current = 30
        let again = AccountSignInViewModel(auth: auth, ageGate: gate(), context: .existingUser) { _ in }
        await tryEverySignIn(again)
        XCTAssertEqual(again.phase, .tooYoung)
        let calls = await auth.calls
        XCTAssertEqual(calls, [])

        // Erasing the phone's data starts over.
        appState.unlinkAccount()
        XCTAssertNil(appState.refusedAccountAge)
    }

    func testAnAnswerOf16GoesStraightToTheSignInOptions() async {
        let auth = SpyAuth()
        let vm = AccountSignInViewModel(auth: auth, ageGate: .known(nil), context: .onboarding) { _ in }
        await vm.load()
        var known: Int?
        let gate = AccountAgeGate(knownAge: { known }, saveAnswer: { known = $0 }, refusedAge: { nil }, keepRefusal: { _ in })
        let asked = AccountSignInViewModel(auth: auth, ageGate: gate, context: .onboarding) { _ in }
        await asked.load()
        XCTAssertEqual(asked.phase, .askingAge)
        await asked.answerAge(16)
        XCTAssertEqual(asked.phase, .choosing)
        XCTAssertEqual(known, 16)
    }

    func testTheAnswerForAProfileWithNoAgeIsKeptOnTheProfile() async throws {
        let appState = try makeAppState()
        let users = MockUserService(user: Self.user(age: 0))
        let gate = AccountAgeGate.live(userService: users, appState: appState, now: { Self.now })
        var standing = await gate.standing()
        XCTAssertEqual(standing, .needsAge)
        standing = await gate.answer(34)
        XCTAssertEqual(standing, .allowed)
        let saved = try await users.currentUser()
        XCTAssertEqual(saved?.age(asOf: Self.now), 34)
        XCTAssertEqual(saved?.profile.ageRecordedAt, Self.now)
        // A known age is never replaced by an answer.
        await ProfileAge.save(13, through: users, now: Self.now)
        let kept = try await users.currentUser()
        XCTAssertEqual(kept?.profile.age, 34)
    }

    /// Signing in is refused at 15 and open a year later, however often it was tried in between.
    func testSomeoneWhoTurns16MaySignIn() async throws {
        let appState = try makeAppState()
        let users = MockUserService(user: Self.user(age: 15))
        var clock = Self.now
        let gate = AccountAgeGate.live(userService: users, appState: appState, now: { clock })
        for day in [0.0, 200, 365] {
            clock = Self.now + day * 86_400
            let standing = await gate.standing()
            XCTAssertEqual(standing, .tooYoung)
        }
        clock = Self.now + AgePolicy.ageingYear
        let standing = await gate.standing()
        XCTAssertEqual(standing, .allowed)
    }

    // MARK: - Onboarding

    private func onboarding(users: MockUserService = MockUserService(user: nil), refused: Int? = nil, kept: @escaping (Int) -> Void = { _ in }) -> OnboardingViewModel {
        OnboardingViewModel(
            userService: users,
            sessionPolicyService: MockSessionPolicyService(),
            now: { Self.now },
            refusedAge: { refused },
            keepRefusedAge: kept
        )
    }

    func testSetupHoldsNoAgeUntilOneIsGiven() {
        let vm = onboarding()
        XCTAssertNil(vm.age)
        while vm.step != .basics { vm.advance() }
        vm.displayName = "Riley"
        XCTAssertFalse(vm.canAdvance)
        vm.age = 13
        XCTAssertTrue(vm.canAdvance)
    }

    func testUnder16SaveYourPlanOffersNoSignInAndFinishesWithoutAnAccount() async throws {
        for age in [13, 15] {
            let users = MockUserService(user: nil)
            var kept: [Int] = []
            let vm = onboarding(users: users) { kept.append($0) }
            vm.displayName = "Riley"
            vm.age = age
            while vm.step != .saveYourPlan { vm.advance() }
            let auth = SpyAuth()
            let signIn = AccountSignInViewModel(auth: auth, ageGate: vm.ageGate, context: .onboarding) { _ in }
            await tryEverySignIn(signIn)
            XCTAssertEqual(signIn.phase, .tooYoung)
            XCTAssertTrue(vm.isAgeFixed, "going back does not offer the question again")
            XCTAssertEqual(Set(kept), [age])
            let calls = await auth.calls
            XCTAssertEqual(calls, [])
            let finished = await vm.skipSignIn()
            XCTAssertTrue(finished)
            let user = try await users.currentUser()
            XCTAssertEqual(user?.profile.age, age)
        }
    }

    func testSomeoneUnder16SigningInFromTheWelcomeStepGoesOnToTheQuestions() async {
        let vm = onboarding()
        vm.goToSignIn()
        let signIn = AccountSignInViewModel(auth: SpyAuth(), ageGate: vm.ageGate, context: .onboarding) { _ in }
        await signIn.load()
        XCTAssertEqual(signIn.phase, .askingAge)
        await signIn.answerAge(15)
        XCTAssertEqual(signIn.phase, .tooYoung)
        vm.continueToQuestions()
        XCTAssertEqual(vm.step, .basics)
        XCTAssertEqual(vm.age, 15, "the answer is not asked for again")
        XCTAssertTrue(vm.isAgeFixed)
        while vm.step != .saveYourPlan { vm.advance() }
        XCTAssertTrue(vm.offersSkip)
    }

    func testAnAdultSigningInFromTheWelcomeStepAnswersOnce() async {
        let vm = onboarding()
        vm.goToSignIn()
        let auth = SpyAuth()
        let signIn = AccountSignInViewModel(auth: auth, ageGate: vm.ageGate, context: .onboarding) { _ in }
        await signIn.load()
        await signIn.answerAge(40)
        XCTAssertEqual(signIn.phase, .choosing)
        XCTAssertEqual(vm.age, 40)
        XCTAssertTrue(vm.isAgeFixed)
    }

    func testAnAgeEnteredBeforeSigningInFromTheWelcomeStepCannotBeChangedAfterwards() async throws {
        let vm = onboarding()
        while vm.step != .basics { vm.advance() }
        vm.displayName = "Riley"
        vm.age = 20
        XCTAssertFalse(vm.isAgeFixed)
        while vm.step != .welcome { vm.goBack() }
        vm.goToSignIn()
        var completion: OnboardingViewModel.Completion?
        let signIn = AccountSignInViewModel(auth: SpyAuth(), ageGate: vm.ageGate, context: .onboarding) {
            completion = try await vm.completeSignIn(as: $0)
        }
        await signIn.load()
        await signIn.signInWithApple()
        XCTAssertEqual(completion, .needsAnswers)
        XCTAssertEqual(vm.step, .basics)
        XCTAssertEqual(vm.age, 20)
        XCTAssertTrue(vm.isAgeFixed)
    }

    func testClosingTheAppDoesNotForgetAnAnswerUnder16() {
        let vm = onboarding(refused: 14)
        XCTAssertEqual(vm.age, 14)
        XCTAssertTrue(vm.isAgeFixed)
    }

    // MARK: - An account already signed in

    private struct Linked {
        let stack: SyncTestStack
        let server: FakeAccountServer
        let appState: AppState
        let coordinator: AccountSyncCoordinator
        let auth: StubAccountAuthService
        let cursor: InMemorySyncCursorStore
        let engine: SyncEngine
    }

    private func linked(age: Int) async throws -> Linked {
        let stack = SyncTestStack()
        var user = SyncFixtures.user()
        user.createdAt = Self.now
        user.profile.age = age
        try await stack.users.save(user)
        try await stack.logs.save(SyncFixtures.log(daysAgo: 1))
        let appState = try makeAppState()
        try appState.linkAccount(Self.identity)
        appState.isOnboarded = true
        let server = FakeAccountServer()
        let cursor = InMemorySyncCursorStore(cursor: 3)
        let engine = stack.engine(server, cursor: cursor)
        let users = stack.users
        let coordinator = AccountSyncCoordinator(
            engine: engine,
            store: stack.store,
            appState: appState,
            migrator: LegacyAccountMigrator(appState: appState, store: stack.store),
            isAgeRestricted: { AgePolicy.rulesOutAccount(try? await users.currentUser()?.age(asOf: Self.now)) },
            beginBackgroundWork: { _ in {} },
            onRemoteChangesApplied: {}
        )
        return Linked(
            stack: stack, server: server, appState: appState, coordinator: coordinator,
            auth: StubAccountAuthService(isConfigured: true, identity: Self.identity, token: "t"), cursor: cursor, engine: engine
        )
    }

    func testARecordedAgeUnder16StopsSyncAndKeepsEverything() async throws {
        for age in [12, 13, 15] {
            let linked = try await linked(age: age)
            await linked.coordinator.syncNow()
            XCTAssertEqual(linked.coordinator.status, .ageRestricted)
            XCTAssertTrue(linked.appState.isAccountAgeRestricted)
            let pushes = await linked.server.pushCalls
            let pulls = await linked.server.pullCalls
            let deletes = await linked.server.deleteCalls
            XCTAssertEqual([pushes, pulls, deletes], [0, 0, 0])
            XCTAssertNotNil(linked.appState.account, "nothing is signed out or deleted by itself")
            let user = try await linked.stack.users.currentUser()
            XCTAssertNotNil(user)
        }
    }

    func testSixteenAndOverKeepSyncing() async throws {
        for age in [16, 17, 18, 0] {
            let linked = try await linked(age: age)
            await linked.coordinator.syncNow()
            XCTAssertEqual(linked.coordinator.status, .upToDate, "\(age)")
            XCTAssertFalse(linked.appState.isAccountAgeRestricted)
        }
    }

    func testTheServersAgeRefusalStopsSyncAndIsNotRetried() async throws {
        let linked = try await linked(age: 34)
        await linked.server.failPush(call: 1, with: .rejected(code: "age_restricted", message: ""))
        await linked.coordinator.syncNow()
        XCTAssertEqual(linked.coordinator.status, .ageRestricted)
        await linked.coordinator.syncNow()
        let pushes = await linked.server.pushCalls
        XCTAssertEqual(pushes, 1)
        XCTAssertTrue(linked.appState.isAccountAgeRestricted)
    }

    func testAProfileAgeThatDropsAfterSigningInStopsTheNextSync() async throws {
        let linked = try await linked(age: 34)
        await linked.coordinator.syncNow()
        XCTAssertEqual(linked.coordinator.status, .upToDate)
        let current = try await linked.stack.users.currentUser()
        var user = try XCTUnwrap(current)
        user.profile.age = 15
        try await linked.stack.users.save(user)
        await linked.coordinator.syncNow()
        XCTAssertEqual(linked.coordinator.status, .ageRestricted)
    }

    func testThePhotoIsNotUploadedUnder16() async throws {
        let linked = try await linked(age: 15)
        let store = InMemoryProfilePhotoStore()
        let remote = FakeAccountProfileImageService(sessionUserId: Self.identity.userId)
        let users = linked.stack.users
        let appState = linked.appState
        let model = ProfilePhotoModel(store: store, sync: ProfilePhotoSync(store: store, remote: remote)) {
            guard !AgePolicy.rulesOutAccount(try? await users.currentUser()?.age(asOf: Self.now)) else { return nil }
            return appState.account?.userId
        }
        model.setPhoto(ProfilePhotoFixtures.jpeg())
        await model.syncNow()
        let uploads = await remote.setCalls
        XCTAssertEqual(uploads, 0)
        XCTAssertTrue(model.hasPhoto, "the photo stays on the phone")
    }

    func testSigningOutOfAHeldAccountKeepsThePhonesPlanAndSendsNoData() async throws {
        let linked = try await linked(age: 15)
        await linked.coordinator.syncNow()
        let service = AccountSignOutService(
            engine: linked.engine, syncStore: linked.stack.store, eraser: ServiceContainer.mock().accountDeletionService,
            auth: linked.auth, cursorStore: linked.cursor
        )
        let model = AccountSignOutViewModel(service: service, appState: linked.appState)
        model.signOutTapped()
        XCTAssertTrue(model.isConfirmationPresented)
        await model.confirmSignOut()

        XCTAssertNil(linked.appState.account)
        XCTAssertTrue(linked.appState.hasSkippedAccountSignIn, "nobody is asked to sign in again")
        XCTAssertTrue(linked.appState.isOnboarded, "the app stays open")
        XCTAssertFalse(linked.appState.isAccountAgeRestricted)
        let signOuts = await linked.auth.signOutCount
        XCTAssertEqual(signOuts, 1)
        let user = try await linked.stack.users.currentUser()
        XCTAssertNotNil(user)
        let logs = try await linked.stack.logs.workoutLogs(from: nil, to: nil)
        XCTAssertEqual(logs.count, 1)
        let pushes = await linked.server.pushCalls
        let deletes = await linked.server.deleteCalls
        XCTAssertEqual([pushes, deletes], [0, 0])
        XCTAssertFalse(model.isBusy)
    }

    func testTheAccountScreenSaysWhatIsHeldAndWhereToGo() {
        let presentation = AccountStatusPresentation(
            account: Self.identity, status: .ageRestricted, pendingCount: 2, lastSyncedAt: nil, migrationStage: nil, now: Self.now
        )
        XCTAssertEqual(presentation.headline, AgeRulesCopy.heldTitle)
        XCTAssertTrue(presentation.offersSettings)
        XCTAssertFalse(presentation.offersSignIn)
        XCTAssertFalse(presentation.offersErase)
    }

    func testTheAccountScreenInvitesNoSignInUnder16() {
        let presentation = AccountStatusPresentation(
            account: nil, status: .signedOut, pendingCount: 0, lastSyncedAt: nil, migrationStage: nil, isTooYoung: true, now: Self.now
        )
        XCTAssertFalse(presentation.offersFirstSignIn)
        XCTAssertEqual(presentation.detail, AgeRulesCopy.noAccountNote)
        XCTAssertNil(presentation.footer)
    }

    // MARK: - The Coach and Premium

    func testTheCoachIsOnlyForPeopleKnownToBe18() async {
        for age in [12, 13, 15, 16, 17] {
            for premium in [false, true] {
                let fixture = CoachFixture(premium: premium, user: Self.user(age: age))
                await fixture.viewModel.load()
                XCTAssertEqual(fixture.viewModel.access, .adultsOnly(ownsPremium: false), "\(age)")
                XCTAssertFalse(fixture.viewModel.canSend)
                fixture.viewModel.draft = "hi"
                await fixture.viewModel.send()
                let sent = await fixture.coach.sent
                XCTAssertTrue(sent.isEmpty)
            }
        }
        let adult = CoachFixture(premium: true, user: Self.user(age: 18))
        await adult.viewModel.load()
        XCTAssertEqual(adult.viewModel.access, .premium)
        let free = CoachFixture(premium: false, user: Self.user(age: 18))
        await free.viewModel.load()
        XCTAssertEqual(free.viewModel.access, .free)
    }

    func testUnder18PremiumAlreadyOwnedIsNamedAndNothingIsLinkedToTheAccount() async {
        let owned = Subscription(tier: .premium, provider: .apple, expiresAt: nil, trialEndsAt: nil)
        let fixture = CoachFixture(premium: false, subscription: owned, user: Self.user(age: 17))
        await fixture.viewModel.load()
        XCTAssertEqual(fixture.viewModel.access, .adultsOnly(ownsPremium: true))
        let linked = await fixture.entitlements.linked
        XCTAssertTrue(linked.isEmpty)

        await fixture.viewModel.restorePurchases()
        XCTAssertEqual(fixture.viewModel.restoreNote, AgeRulesCopy.restoredPremium)
    }

    func testARestoreThatFindsNothingUnder18SaysSo() async {
        let fixture = CoachFixture(premium: false, simulatesPurchase: false, user: Self.user(age: 17))
        await fixture.viewModel.restorePurchases()
        XCTAssertEqual(fixture.viewModel.access, .adultsOnly(ownsPremium: false))
        XCTAssertNotNil(fixture.viewModel.restoreNote)
    }

    func testAnUnknownAgeIsAskedForAndOpensTheCoachOnlyFrom18() async throws {
        for (answer, access) in [(17, CoachViewModel.Access.adultsOnly(ownsPremium: false)), (18, .premium)] {
            let fixture = CoachFixture(premium: true, user: Self.user(age: 0))
            await fixture.viewModel.load()
            XCTAssertEqual(fixture.viewModel.access, .needsAge)
            await fixture.viewModel.answerAge(answer)
            XCTAssertEqual(fixture.viewModel.access, access)
            let saved = try await fixture.userService.currentUser()
            XCTAssertEqual(saved?.profile.age, answer)
        }
    }

    private static func refusingCoach() -> MockCoachService {
        MockCoachService(now: { CoachFixture.now }, reply: { _ in throw CoachServiceError.ageRestricted })
    }

    private func saveAge(_ age: Int, in fixture: CoachFixture) async throws {
        let current = try await fixture.userService.currentUser()
        var user = try XCTUnwrap(current)
        user.profile.age = age
        try await fixture.userService.save(user)
    }

    func testTheServersAgeRefusalClosesTheCoachWhenThePhoneRecordsUnder18() async throws {
        XCTAssertEqual(CoachServiceError(.rejected(code: "age_restricted", message: "")), .ageRestricted)
        let fixture = CoachFixture(coach: Self.refusingCoach(), premium: true, user: Self.user(age: 34))
        await fixture.viewModel.load()
        try await saveAge(17, in: fixture)
        fixture.viewModel.draft = "hi"
        await fixture.viewModel.send()
        XCTAssertEqual(fixture.viewModel.access, .adultsOnly(ownsPremium: false))
        XCTAssertTrue(fixture.viewModel.messages.isEmpty)
        XCTAssertFalse(fixture.viewModel.canRetry)
    }

    func testAnAdultTheServerDoesNotKnowYetKeepsTheMessageAndCanRetry() async throws {
        for (recorded, answered) in [(18, nil), (34, nil), (0, 18)] as [(Int, Int?)] {
            let fixture = CoachFixture(coach: Self.refusingCoach(), premium: true, user: Self.user(age: recorded))
            await fixture.viewModel.load()
            if let answered { await fixture.viewModel.answerAge(answered) }
            fixture.viewModel.draft = "hi"
            await fixture.viewModel.send()
            XCTAssertEqual(fixture.viewModel.access, .premium, "\(recorded)")
            XCTAssertEqual(fixture.viewModel.messages.map(\.text), ["hi"])
            XCTAssertNotNil(fixture.viewModel.errorMessage)
            XCTAssertTrue(fixture.viewModel.canRetry)

            await fixture.coach.setReply { _ in ("Hello.", []) }
            await fixture.viewModel.retry()
            XCTAssertEqual(fixture.viewModel.messages.map(\.text), ["hi", "Hello."])
            XCTAssertNil(fixture.viewModel.errorMessage)
            XCTAssertFalse(fixture.viewModel.canRetry)
        }
    }

    func testAnUnreadableProfileOffersAnotherTryAndSendsNothing() async {
        let fixture = CoachFixture(premium: true, user: Self.user(age: 34))
        await fixture.userService.setReadFailure(URLError(.unknown))
        await fixture.viewModel.load()
        XCTAssertEqual(fixture.viewModel.access, .profileUnreadable)
        fixture.viewModel.draft = "hi"
        await fixture.viewModel.send()
        let sent = await fixture.coach.sent
        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(fixture.viewModel.draft, "hi")

        await fixture.userService.setReadFailure(nil)
        await fixture.viewModel.load()
        XCTAssertEqual(fixture.viewModel.access, .premium)
    }

    func testARefusalWhileTheProfileIsUnreadableKeepsTheMessage() async {
        let fixture = CoachFixture(coach: Self.refusingCoach(), premium: true, user: Self.user(age: 34))
        await fixture.viewModel.load()
        await fixture.userService.setReadFailure(URLError(.unknown))
        fixture.viewModel.draft = "hi"
        await fixture.viewModel.send()
        XCTAssertEqual(fixture.viewModel.access, .profileUnreadable)

        await fixture.userService.setReadFailure(nil)
        await fixture.viewModel.load()
        XCTAssertTrue(fixture.viewModel.canRetry)
        await fixture.viewModel.retry()
        XCTAssertEqual(fixture.viewModel.messages.map(\.text), ["hi"])
        XCTAssertTrue(fixture.viewModel.canRetry)
    }

    func testAPurchaseWhoseProfileCannotBeReadDoesNotNameAnAge() async throws {
        let users = MockUserService(user: Self.user(age: 34))
        await users.setReadFailure(URLError(.unknown))
        let paywall = PaywallViewModel(
            subscriptionService: MockSubscriptionService(),
            mayOfferPremium: { AgePolicy.mayBeOfferedPremium(try await users.currentUser()?.age(asOf: Self.now)) }
        )
        await paywall.purchase(try XCTUnwrap(SubscriptionPlan.samples.first))
        XCTAssertNil(paywall.unlockedGrant)
        XCTAssertEqual(paywall.message, PaywallViewModel.purchaseFailedMessage)
    }

    func testPremiumIsOfferedOnlyFrom18() async {
        for (age, offered) in [(12, false), (13, false), (16, false), (17, false), (0, false), (18, true)] {
            let services = ServiceContainer.mock()
            let progress = ProgressViewModel(
                userService: MockUserService(user: Self.user(age: age)),
                workoutLogService: services.workoutLogService,
                exerciseService: services.exerciseService,
                subscriptionService: MockSubscriptionService(),
                now: { Self.now }
            )
            await progress.load()
            XCTAssertEqual(progress.offersPremium, offered, "\(age)")
        }
    }

    func testUnder18PremiumAlreadyOwnedKeepsItsProgressLayer() async {
        let owned = Subscription(tier: .premium, provider: .apple, expiresAt: nil, trialEndsAt: nil)
        let services = ServiceContainer.mock()
        let progress = ProgressViewModel(
            userService: MockUserService(user: Self.user(age: 16)),
            workoutLogService: services.workoutLogService,
            exerciseService: services.exerciseService,
            subscriptionService: MockSubscriptionService(subscription: owned),
            now: { Self.now }
        )
        await progress.load()
        XCTAssertTrue(progress.isPremium)
    }

    func testThePaywallBuysNothingForSomeoneItMayNotBeOfferedTo() async throws {
        let analytics = MockAnalyticsService()
        let paywall = PaywallViewModel(
            subscriptionService: MockSubscriptionService(), analytics: analytics, mayOfferPremium: { false }
        )
        await paywall.purchase(try XCTUnwrap(SubscriptionPlan.samples.first))
        XCTAssertNil(paywall.unlockedGrant)
        XCTAssertNil(paywall.planAwaitingSignIn, "nor is sign-in asked for")
        XCTAssertEqual(paywall.message, AgeRulesCopy.premiumAdultsOnly)
        await paywall.restore()
        XCTAssertTrue(paywall.didUnlockPremium, "what is already owned is still restored")
    }

    // MARK: - The disclosure

    func testTheDisclosureNamesEverythingSentAndIsAskedAgain() throws {
        for text in [CoachDataDisclosureCopy.whatIsSent, CoachDataDisclosureCopy.settingsFooter] {
            XCTAssertTrue(text.contains("weekly goal"), text)
            XCTAssertTrue(text.contains("usual session length"), text)
        }
        for text in [CoachDataDisclosureCopy.notStored, CoachDataDisclosureCopy.settingsFooter] {
            XCTAssertTrue(text.contains("30 days, or longer when the law requires it"), text)
            XCTAssertTrue(text.contains("protect people or OpenAI's services from harm"), text)
        }
        XCTAssertTrue(CoachDataDisclosureCopy.settingsFooter.contains("18 and over"))
        XCTAssertEqual(AppState.coachDataSharingDisclosureVersion, 5)
    }
}
