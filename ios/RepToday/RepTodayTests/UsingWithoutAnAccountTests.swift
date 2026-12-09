import XCTest
@testable import RepToday

/// ADR-0024: Rep Today works without an account. Skipping sign-in lasts, nothing is sent while no account
/// is linked, and signing in later keeps everything: it uploads once to an empty account, and asks before
/// combining with an account that already has a plan.
@MainActor
final class UsingWithoutAnAccountTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "UsingWithoutAnAccountTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private static let identity = AccountIdentity(userId: "user_later", email: "riley@example.com", method: .google)

    private func skippedAppState() -> AppState {
        let appState = AppState(userDefaults: defaults)
        appState.skipAccountSignIn()
        appState.isOnboarded = true
        return appState
    }

    // MARK: - The skip

    func testSkippingLastsAcrossRelaunchesAndNobodyIsAskedAgain() {
        let appState = skippedAppState()
        XCTAssertFalse(appState.needsAccountSignIn)
        for _ in 0..<3 {
            let relaunched = AppState(userDefaults: defaults)
            XCTAssertTrue(relaunched.isOnboarded)
            XCTAssertFalse(relaunched.needsAccountSignIn)
            XCTAssertNil(relaunched.account)
        }
    }

    func testAPreAccountUserIsOfferedSignInOnceAndCanSkipIt() {
        defaults.set(true, forKey: AppState.Keys.isOnboarded)
        let appState = AppState(userDefaults: defaults)
        XCTAssertTrue(appState.needsAccountSignIn)
        appState.skipAccountSignIn()
        XCTAssertFalse(appState.needsAccountSignIn)
        XCTAssertFalse(AppState(userDefaults: defaults).needsAccountSignIn)
        XCTAssertEqual(appState.legacyMigrationStage, .awaitingSignIn, "their history still moves if they sign in later")
    }

    /// The previous build reads what this one writes: an onboarded phone with no account is the state it
    /// showed its own sign-in to, with every record in place.
    func testTheSkipAddsNoStateThePreviousBuildCannotRead() {
        _ = skippedAppState()
        XCTAssertTrue(defaults.bool(forKey: AppState.Keys.isOnboarded))
        XCTAssertNil(defaults.string(forKey: AppState.Keys.accountUserId))
        _ = AppState(userDefaults: defaults)
        XCTAssertEqual(LegacyAccountMigrationStage.resolved(in: defaults), .awaitingSignIn)
    }

    func testLinkingAndUnlinkingClearTheSkip() throws {
        let appState = skippedAppState()
        try appState.linkAccount(Self.identity)
        XCTAssertFalse(appState.hasSkippedAccountSignIn)
        appState.skipAccountSignIn()
        appState.unlinkAccount()
        XCTAssertFalse(appState.hasSkippedAccountSignIn, "whoever sets this phone up next chooses for themselves")
    }

    // MARK: - Nothing is sent

    func testNothingReachesAnAccountWhileNoneIsLinked() async throws {
        let stack = SyncTestStack()
        try await stack.users.save(SyncFixtures.user())
        try await stack.logs.save(SyncFixtures.log(daysAgo: 1))
        let server = FakeAccountServer()
        let appState = skippedAppState()
        let coordinator = coordinator(stack, appState, server)

        coordinator.requestSync(after: .zero)
        await coordinator.syncNow()

        XCTAssertEqual(coordinator.status, .signedOut)
        let pushes = await server.pushCalls
        let pulls = await server.pullCalls
        XCTAssertEqual(pushes, 0)
        XCTAssertEqual(pulls, 0)
        let logs = try await stack.logs.workoutLogs(from: nil, to: nil)
        XCTAssertEqual(logs.count, 1)
    }

    /// A session left on the phone - signed in to, then not gone on with - is never used while no account
    /// is linked.
    func testALeftoverSessionSendsNothing() async throws {
        let auth = StubAccountAuthService(isConfigured: true, identity: Self.identity, token: "some-token")
        StubConvexProtocol.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubConvexProtocol.self]
        let client = ConvexHTTPClient(
            deploymentURL: URL(string: "https://example.convex.cloud")!,
            session: URLSession(configuration: configuration)
        ) { try await auth.sessionToken(forLinkedAccount: nil) }
        do {
            _ = try await ConvexPremiumEntitlementService(client: client).status()
            XCTFail("no account is linked")
        } catch {
            XCTAssertEqual(error as? PremiumEntitlementError, .signedOut)
        }
        XCTAssertTrue(StubConvexProtocol.requests.isEmpty)
    }

    func testClerkIsNotStartedForSomeoneWhoHasNeverSignedIn() async throws {
        let clerk = ClerkAccountAuthService(publishableKey: "pk_test_unused", defaults: defaults)
        XCTAssertFalse(clerk.mayHaveSession)
        let identity = await clerk.currentIdentity()
        XCTAssertNil(identity)
        let token = try await clerk.sessionToken()
        XCTAssertNil(token)
        await clerk.signOut()
        await clerk.endUnlinkedSession()
        XCTAssertFalse(clerk.mayHaveSession, "asking changes nothing, and nothing was started")
    }

    // MARK: - Signing in later to an empty account

    func testSigningInToANewAccountUploadsThePhonesHistoryExactlyOnce() async throws {
        let phone = try await seedPhone()
        let server = FakeAccountServer()
        let appState = skippedAppState()
        let coordinator = coordinator(phone.stack, appState, server)

        try await linker(phone.stack, appState, server, coordinator).link(Self.identity)
        await coordinator.syncNow()

        XCTAssertEqual(appState.legacyMigrationStage, .complete)
        XCTAssertEqual(coordinator.status, .upToDate)
        let logs = await server.rows(of: .workoutLog)
        XCTAssertEqual(Set(logs.map(\.recordId)), Set(phone.logs.map(\.id.uuidString)))
        let activities = await server.rows(of: .outsideActivity)
        XCTAssertEqual(activities.count, 1)
        let uploaded = await server.appliedWrites
        await coordinator.syncNow()
        let afterAnotherSync = await server.appliedWrites
        XCTAssertEqual(afterAnotherSync, uploaded, "nothing uploads twice")
        let user = try await phone.stack.users.currentUser()
        XCTAssertEqual(user, phone.user, "the phone's plan is untouched")
    }

    func testAnAccountThatCannotBeCheckedIsNotLinked() async throws {
        let phone = try await seedPhone()
        let server = FakeAccountServer()
        await server.setOffline(true)
        let appState = skippedAppState()
        do {
            try await linker(phone.stack, appState, server, nil).link(Self.identity)
            XCTFail("the account could not be checked")
        } catch {
            XCTAssertEqual(error as? SyncRemoteError, .unreachable)
        }
        XCTAssertNil(appState.account)
        XCTAssertNil(AppState(userDefaults: defaults).account)
        let pushes = await server.pushCalls
        XCTAssertEqual(pushes, 0)
    }

    // MARK: - Signing in later to an account that already has a plan

    func testAnAccountWithAPlanLinksNothingUntilTheUserAgrees() async throws {
        let phone = try await seedPhone()
        let (server, _) = try await seededAccount()
        let before = await server.rows
        let appState = skippedAppState()
        let coordinator = coordinator(phone.stack, appState, server)
        do {
            try await linker(phone.stack, appState, server, coordinator).link(Self.identity)
            XCTFail("the user has to agree first")
        } catch {
            XCTAssertEqual(error as? AccountLinkError, .accountHasPlan)
        }
        await coordinator.syncNow()

        XCTAssertNil(appState.account)
        let after = await server.rows
        XCTAssertEqual(after, before, "nothing on the account changed")
        let user = try await phone.stack.users.currentUser()
        XCTAssertEqual(user, phone.user, "nothing on the phone changed")
    }

    func testCombiningKeepsEverySessionAndTheAccountsPlanWins() async throws {
        // The phone's plan is far newer than the account's, as it always is after a session.
        let phone = try await seedPhone()
        let (server, account) = try await seededAccount()
        let appState = skippedAppState()
        let coordinator = coordinator(phone.stack, appState, server)

        try linker(phone.stack, appState, server, coordinator).combine(Self.identity)
        await coordinator.syncNow()

        XCTAssertEqual(coordinator.status, .upToDate)
        XCTAssertEqual(appState.legacyMigrationStage, .complete)

        let user = try await unwrapUser(phone.stack)
        XCTAssertEqual(user.id, phone.user.id, "the phone's user id is never rekeyed")
        XCTAssertEqual(user.displayName, account.user.displayName)
        XCTAssertEqual(user.why, account.user.why)
        XCTAssertEqual(user.duration, account.user.duration)
        XCTAssertEqual(user.profile.focusAreas, account.user.profile.focusAreas)
        XCTAssertEqual(user.consistency.weeklyGoal, account.user.consistency.weeklyGoal)
        XCTAssertEqual(user.phase, .strength, "the account's earned phase is kept")
        XCTAssertEqual(Set(user.profile.injuries), ["knees", "shoulders"], "injury areas from both, each once")

        let logs = try await phone.stack.logs.workoutLogs(from: nil, to: nil)
        let everyLog = Set((phone.logs + account.logs).map(\.id))
        XCTAssertEqual(Set(logs.map(\.id)), everyLog)
        XCTAssertEqual(logs.count, everyLog.count, "no duplicates on the phone")
        XCTAssertEqual(user.consistency.totalWorkoutsCompleted, everyLog.count, "recounted from the combined history")
        let policy = try await phone.stack.policies.policy(for: phone.user.id)
        XCTAssertEqual(policy?.version, account.policy.version, "the account's policy wins")
        let activities = try await phone.stack.activities.activities(from: nil, to: nil)
        XCTAssertEqual(Set(activities.map(\.id)), Set([phone.activity.id, account.activity.id]))

        // The account holds the same.
        let serverLogs = await server.rows(of: .workoutLog)
        XCTAssertEqual(Set(serverLogs.map(\.recordId)), Set(everyLog.map(\.uuidString)))
        let profile = await server.rows(of: .profile)
        guard case .profile(let payload, _)? = profile.first?.content else { return XCTFail("profile missing") }
        let uploaded = try SyncPayloadCoder.decode(User.self, from: payload)
        XCTAssertEqual(uploaded.displayName, account.user.displayName)
        XCTAssertEqual(uploaded.phase, .strength)
        XCTAssertEqual(Set(uploaded.profile.injuries), ["knees", "shoulders"])
        guard case .sessionPolicy(let policyPayload)? = await server.rows(of: .sessionPolicy).first?.content else { return XCTFail("policy missing") }
        XCTAssertEqual(try SyncPayloadCoder.decode(SessionPolicy.self, from: policyPayload).version, account.policy.version)
    }

    /// An account written before the 30-minute cap can still hold a 60-minute default (US-SC02): the phone
    /// reads it as 30 and tells the account once, so the account's copy reads 30 too.
    func testAnAccountsSixtyMinuteDefaultReadsAsThirtyAndTheAccountIsToldOnce() async throws {
        let phone = try await seedPhone()
        let (server, account) = try await seededAccount(
            duration: User.Duration(defaultMinutes: 60, onboardingSeedMinutes: 60, completedDurationEWMA: 52.5)
        )
        let appState = skippedAppState()
        let coordinator = coordinator(phone.stack, appState, server)

        try linker(phone.stack, appState, server, coordinator).combine(Self.identity)
        await coordinator.syncNow()

        XCTAssertEqual(coordinator.status, .upToDate)
        let user = try await unwrapUser(phone.stack)
        XCTAssertEqual(user.duration, User.Duration(defaultMinutes: 30, onboardingSeedMinutes: 30, completedDurationEWMA: 30))
        XCTAssertEqual(user.profile.typicalAvailableMinutes, account.user.profile.typicalAvailableMinutes,
                       "the profile's typical availability is not rewritten")

        let profile = await server.rows(of: .profile)
        guard case .profile(let payload, _)? = profile.first?.content else { return XCTFail("profile missing") }
        struct StoredDuration: Decodable { var duration: User.Duration.Stored }
        let stored = try SyncPayloadCoder.decode(StoredDuration.self, from: payload).duration
        XCTAssertEqual(stored.defaultMinutes, 30, "the account's copy is rewritten, snapped")
        XCTAssertEqual(stored.onboardingSeedMinutes, 30)
        XCTAssertEqual(stored.completedDurationEWMA, 30)
    }

    func testThePhonesHigherPhaseIsKeptAndReachesTheAccount() async throws {
        let phone = try await seedPhone(phase: .strength)
        let (server, _) = try await seededAccount(phase: .discipline)
        let appState = skippedAppState()
        let coordinator = coordinator(phone.stack, appState, server)
        try linker(phone.stack, appState, server, coordinator).combine(Self.identity)
        await coordinator.syncNow()

        let user = try await unwrapUser(phone.stack)
        XCTAssertEqual(user.phase, .strength)
        guard case .profile(let payload, _)? = await server.rows(of: .profile).first?.content else { return XCTFail("profile missing") }
        XCTAssertEqual(try SyncPayloadCoder.decode(User.self, from: payload).phase, .strength)
    }

    /// Cut off at any point - before the account was read, half-way through reading it, or half-way
    /// through uploading - combining picks up where it stopped with nothing lost or doubled.
    func testAnInterruptedCombineResumesWithNothingLostOrDuplicated() async throws {
        for interruption in 1...4 {
            let phone = try await seedPhone(logCount: 30)
            let (server, account) = try await seededAccount(logCount: 12)
            let name = "\(suiteName).\(interruption)"
            let ownDefaults = try XCTUnwrap(UserDefaults(suiteName: name))
            defer { ownDefaults.removePersistentDomain(forName: name) }
            let appState = AppState(userDefaults: ownDefaults)
            appState.skipAccountSignIn()
            appState.isOnboarded = true
            switch interruption {
            case 1: await server.failPull(call: 1, with: .unreachable)
            case 2: await server.failPull(call: 2, with: .noResponse)
            case 3: await server.failPush(call: 1, with: .unreachable)
            default: await server.failPush(call: 2, with: .noResponse)
            }
            try linker(phone.stack, appState, server, nil).combine(Self.identity)
            await coordinator(phone.stack, appState, server, pullPageSize: 5).syncNow()
            XCTAssertNotEqual(appState.legacyMigrationStage, .complete, "interruption \(interruption)")

            // The app is killed and relaunched.
            let relaunched = AppState(userDefaults: ownDefaults)
            XCTAssertEqual(relaunched.account, Self.identity)
            let resumed = coordinator(phone.stack, relaunched, server, pullPageSize: 5)
            await resumed.syncNow()

            XCTAssertEqual(relaunched.legacyMigrationStage, .complete, "interruption \(interruption)")
            let expected = Set((phone.logs + account.logs).map(\.id))
            let logs = try await phone.stack.logs.workoutLogs(from: nil, to: nil)
            XCTAssertEqual(logs.count, expected.count, "interruption \(interruption)")
            XCTAssertEqual(Set(logs.map(\.id)), expected)
            let serverLogs = await server.rows(of: .workoutLog)
            XCTAssertEqual(Set(serverLogs.map(\.recordId)), Set(expected.map(\.uuidString)))
            let user = try await unwrapUser(phone.stack)
            XCTAssertEqual(user.displayName, account.user.displayName, "interruption \(interruption)")
            XCTAssertEqual(Set(user.profile.injuries), ["knees", "shoulders"], "interruption \(interruption)")
            XCTAssertEqual(user.consistency.totalWorkoutsCompleted, expected.count)
            guard case .profile(let payload, _)? = await server.rows(of: .profile).first?.content else { return XCTFail("profile missing") }
            XCTAssertEqual(Set(try SyncPayloadCoder.decode(User.self, from: payload).profile.injuries), ["knees", "shoulders"], "interruption \(interruption)")
        }
    }

    // MARK: - Erasing during a combine

    private func assertNothingComesBack(
        _ phone: Phone, _ appState: AppState, _ server: FakeAccountServer, _ cursor: InMemorySyncCursorStore,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let user = try await phone.stack.users.currentUser()
        XCTAssertNil(user, file: file, line: line)
        let logs = try await phone.stack.logs.workoutLogs(from: nil, to: nil)
        XCTAssertTrue(logs.isEmpty, file: file, line: line)
        let activities = try await phone.stack.activities.activities(from: nil, to: nil)
        XCTAssertTrue(activities.isEmpty, file: file, line: line)
        let outbox = try await phone.stack.outbox()
        XCTAssertEqual(outbox, [], file: file, line: line)
        XCTAssertEqual(cursor.cursor(), 0, file: file, line: line)
        XCTAssertNil(appState.account, file: file, line: line)
        let pushes = await server.pushCalls
        XCTAssertEqual(pushes, 0, file: file, line: line)
    }

    private func eraser(
        _ phone: Phone, _ server: FakeAccountServer, _ engine: SyncEngine, _ cursor: InMemorySyncCursorStore
    ) -> AccountDeletionService {
        AccountDeletionService(
            userService: phone.stack.users,
            workoutLogService: phone.stack.logs,
            sessionPolicyStore: phone.stack.policies,
            activeSessionStore: phone.stack.activeSessions,
            authService: MockAuthService(),
            outsideActivityService: phone.stack.activities,
            account: AccountDeletionService.AccountTeardown(
                remote: server, auth: StubAccountAuthService(isConfigured: true), syncStore: phone.stack.store,
                cursorStore: cursor, engine: engine, defaults: defaults
            )
        )
    }

    private func waitUntil(_ condition: () -> Bool) async {
        while !condition() { await Task.yield() }
    }

    func testErasingWhileACombineIsBeingReadBringsNothingBack() async throws {
        let phone = try await seedPhone()
        let (server, _) = try await seededAccount()
        let appState = skippedAppState()
        let cursor = InMemorySyncCursorStore()
        let engine = phone.stack.engine(server, cursor: cursor)
        let coordinator = coordinator(phone.stack, appState, server, engine: engine)
        await server.holdPulls()
        try appState.linkAccount(Self.identity)
        let cycle = Task { await coordinator.syncNow() }
        await server.waitForHeldPull()

        let erase = Task { try await self.eraser(phone, server, engine, cursor).eraseThisDevice(appState: appState) }
        await waitUntil { appState.isAccountDeletionInProgress }
        try await Task.sleep(for: .milliseconds(100))
        await server.releasePulls()
        try await erase.value
        await cycle.value

        try await assertNothingComesBack(phone, appState, server, cursor)
        let pulls = await server.pullCalls
        XCTAssertEqual(pulls, 1, "the cycle stopped after the combine")
    }

    func testErasingDuringTheRecountWaitsForItAndBringsNothingBack() async throws {
        let phone = try await seedPhone()
        let (server, _) = try await seededAccount()
        let appState = skippedAppState()
        let cursor = InMemorySyncCursorStore()
        let engine = phone.stack.engine(server, cursor: cursor)
        let recountStarted = expectation(description: "recount started")
        let gate = AsyncStream<Void>.makeStream()
        let users = phone.stack.users
        let coordinator = coordinator(phone.stack, appState, server, engine: engine) {
            let user = try await users.currentUser()
            recountStarted.fulfill()
            for await _ in gate.stream { break }
            if let user { try await users.save(user) }
        }
        try appState.linkAccount(Self.identity)
        let cycle = Task { await coordinator.syncNow() }
        await fulfillment(of: [recountStarted], timeout: 10)

        let erase = Task { try await self.eraser(phone, server, engine, cursor).eraseThisDevice(appState: appState) }
        await waitUntil { appState.isAccountDeletionInProgress }
        try await Task.sleep(for: .milliseconds(100))
        let stillThere = try await phone.stack.users.currentUser()
        XCTAssertNotNil(stillThere, "the erase waits")
        gate.continuation.yield()
        try await erase.value
        await cycle.value

        try await assertNothingComesBack(phone, appState, server, cursor)
    }

    func testACombineStoppedByAnEraseThatFailedResumes() async throws {
        let phone = try await seedPhone()
        let (server, account) = try await seededAccount()
        let appState = skippedAppState()
        let coordinator = coordinator(phone.stack, appState, server)
        await server.holdPulls()
        try appState.linkAccount(Self.identity)
        let cycle = Task { await coordinator.syncNow() }
        await server.waitForHeldPull()
        appState.isAccountDeletionInProgress = true
        await server.releasePulls()
        await cycle.value
        XCTAssertEqual(appState.legacyMigrationStage, .queuingUpload)
        let pushes = await server.pushCalls
        XCTAssertEqual(pushes, 0)

        appState.isAccountDeletionInProgress = false
        await coordinator.syncNow()
        XCTAssertEqual(appState.legacyMigrationStage, .complete)
        let logs = try await phone.stack.logs.workoutLogs(from: nil, to: nil)
        XCTAssertEqual(Set(logs.map(\.id)), Set((phone.logs + account.logs).map(\.id)))
    }

    /// Once combined, ordinary sync rules are back: an edit on this phone is not undone.
    func testAnEditAfterCombiningIsKept() async throws {
        let phone = try await seedPhone()
        let (server, _) = try await seededAccount()
        let appState = skippedAppState()
        let coordinator = coordinator(phone.stack, appState, server)
        try linker(phone.stack, appState, server, coordinator).combine(Self.identity)
        await coordinator.syncNow()
        var user = try await unwrapUser(phone.stack)
        user.displayName = "Renamed here"
        try await phone.stack.users.save(user)
        await coordinator.syncNow()
        let kept = try await unwrapUser(phone.stack)
        XCTAssertEqual(kept.displayName, "Renamed here")
    }

    // MARK: - The question

    func testCombineNotNowAndADifferentAccount() async {
        let auth = StubAccountAuthService(isConfigured: true)
        var combined: [AccountIdentity] = []
        var leftAfterNotNow = 0
        let vm = AccountSignInViewModel(
            auth: auth, ageGate: .adult,
            context: .existingUser,
            combine: { combined.append($0) },
            onNotNow: { leftAfterNotNow += 1 }
        ) { _ in throw AccountLinkError.accountHasPlan }

        await vm.signInWithGoogle()
        guard case .accountHasPlan(let identity) = vm.phase else { return XCTFail("\(vm.phase)") }
        XCTAssertEqual(identity.email, "you@example.com")
        XCTAssertTrue(combined.isEmpty, "nothing is linked before the answer")

        await vm.useDifferentAccount()
        XCTAssertEqual(vm.phase, .choosing)
        var signOuts = await auth.signOutCount
        XCTAssertEqual(signOuts, 1)

        await vm.signInWithGoogle()
        await vm.declineCombine()
        XCTAssertEqual(vm.phase, .choosing)
        XCTAssertEqual(leftAfterNotNow, 1)
        signOuts = await auth.signOutCount
        XCTAssertEqual(signOuts, 2)
        XCTAssertTrue(combined.isEmpty)

        await vm.signInWithGoogle()
        await vm.confirmCombine()
        XCTAssertEqual(combined.count, 1)
    }

    /// On a small phone the heading would push the button under the keyboard.
    func testTheHeadingStepsAsideForTypingAndForTheQuestion() async {
        let vm = AccountSignInViewModel(auth: StubAccountAuthService(isConfigured: true), ageGate: .adult, context: .existingUser) { _ in
            throw AccountLinkError.accountHasPlan
        }
        XCTAssertFalse(vm.showsScreenHeading, "nothing is said about an account until the age allows one")
        await vm.load()
        XCTAssertTrue(vm.showsScreenHeading)
        vm.chooseEmail()
        XCTAssertFalse(vm.showsScreenHeading)
        vm.email = "riley@example.com"
        await vm.sendCode()
        XCTAssertFalse(vm.showsScreenHeading)
        vm.showChoices()
        XCTAssertTrue(vm.showsScreenHeading)
        await vm.signInWithGoogle()
        XCTAssertFalse(vm.showsScreenHeading)
    }

    func testClosingTheScreenEndsASessionNobodyWentOnWith() async {
        let auth = StubAccountAuthService(isConfigured: true, identity: Self.identity, token: "t")
        let vm = AccountSignInViewModel(auth: auth, ageGate: .adult, context: .existingUser) { _ in throw SyncRemoteError.unreachable }
        await vm.load()
        await vm.abandon()
        XCTAssertEqual(vm.phase, .choosing)
        let left = await auth.currentIdentity()
        XCTAssertNil(left)
        let signOuts = await auth.signOutCount
        await vm.abandon()
        let again = await auth.signOutCount
        XCTAssertEqual(again, signOuts, "with no session there is nothing to end")
    }

    func testNothingElseRunsWhileNotNowSignsOut() async {
        let auth = HeldSignOutAuthService()
        var combined = 0
        let vm = AccountSignInViewModel(auth: auth, ageGate: .adult, context: .existingUser, combine: { _ in combined += 1 }) { _ in
            throw AccountLinkError.accountHasPlan
        }
        await vm.signInWithGoogle()
        let notNow = Task { await vm.declineCombine() }
        await auth.waitForSignOut()
        XCTAssertTrue(vm.isWorking)
        await vm.confirmCombine()
        await vm.useDifferentAccount()
        XCTAssertEqual(combined, 0)
        await auth.releaseSignOut()
        await notNow.value
        XCTAssertFalse(vm.isWorking)
        XCTAssertEqual(vm.phase, .choosing)

        await vm.signInWithGoogle()
        let different = Task { await vm.useDifferentAccount() }
        await auth.waitForSignOut()
        XCTAssertTrue(vm.isWorking)
        await vm.confirmCombine()
        XCTAssertEqual(combined, 0)
        await auth.releaseSignOut()
        await different.value
        XCTAssertFalse(vm.isWorking)
    }

    // MARK: - Buying Premium and restoring it

    func testBuyingAsksForSignInAndClosingItBuysNothing() async throws {
        let subscription = MockSubscriptionService()
        let paywall = PaywallViewModel(subscriptionService: subscription, isAccountLinked: { false })
        let plan = try XCTUnwrap(SubscriptionPlan.samples.first)

        await paywall.purchase(plan)
        XCTAssertEqual(paywall.planAwaitingSignIn, plan)
        XCTAssertFalse(paywall.didUnlockPremium)
        XCTAssertTrue(paywall.asksForSignInToBuy)

        await paywall.signInEnded()
        XCTAssertNil(paywall.planAwaitingSignIn)
        XCTAssertFalse(paywall.didUnlockPremium, "closing the sign-in leaves the paywall as it was")
        XCTAssertNil(paywall.message)
    }

    func testSigningInCarriesOnWithThePlanThatWasTapped() async throws {
        var linked = false
        let paywall = PaywallViewModel(subscriptionService: MockSubscriptionService(), isAccountLinked: { linked })
        await paywall.purchase(try XCTUnwrap(SubscriptionPlan.samples.first))
        XCTAssertFalse(paywall.didUnlockPremium)
        linked = true
        await paywall.signInEnded()
        XCTAssertTrue(paywall.didUnlockPremium)
    }

    private func paywallAfterSigningIn(
        _ entitlements: MockPremiumEntitlementService
    ) async throws -> (PaywallViewModel, SubscriptionPlan, MockAnalyticsService) {
        var linked = false
        let analytics = MockAnalyticsService()
        let paywall = PaywallViewModel(
            subscriptionService: MockSubscriptionService(),
            analytics: analytics,
            entitlements: entitlements,
            isAccountLinked: { linked }
        )
        let plan = try XCTUnwrap(SubscriptionPlan.samples.first)
        await paywall.purchase(plan)
        linked = true
        await paywall.signInEnded()
        return (paywall, plan, analytics)
    }

    func testSigningInToAnAccountThatAlreadyHasPremiumSaysSoBeforeBuying() async throws {
        let (paywall, plan, analytics) = try await paywallAfterSigningIn(MockPremiumEntitlementService(premium: true))
        XCTAssertFalse(paywall.didUnlockPremium)
        XCTAssertFalse(paywall.isBusy)
        XCTAssertEqual(paywall.message, PaywallViewModel.accountAlreadyPremiumMessage)
        let events = await analytics.recordedEvents
        XCTAssertTrue(events.isEmpty)

        await paywall.purchase(plan)
        XCTAssertTrue(paywall.didUnlockPremium, "tapping a plan again goes ahead")
    }

    func testSigningInToAFreeAccountGoesOnToThePurchase() async throws {
        let (paywall, _, _) = try await paywallAfterSigningIn(MockPremiumEntitlementService(premium: false))
        XCTAssertTrue(paywall.didUnlockPremium)
    }

    func testAFailedPremiumCheckGoesOnToThePurchase() async throws {
        let entitlements = MockPremiumEntitlementService(premium: true)
        await entitlements.failStatus(with: .offline)
        let (paywall, _, _) = try await paywallAfterSigningIn(entitlements)
        XCTAssertTrue(paywall.didUnlockPremium)
        XCTAssertNil(paywall.message)
    }

    func testRestoringAPurchaseAlreadyOwnedNeedsNoSignIn() async {
        let paywall = PaywallViewModel(subscriptionService: MockSubscriptionService(), isAccountLinked: { false })
        await paywall.restore()
        XCTAssertTrue(paywall.didUnlockPremium, "Premium on this phone unlocks from the App Store alone")
        XCTAssertNil(paywall.planAwaitingSignIn)
    }

    // MARK: - The Coach

    func testTheCoachAsksForSignInAndContactsNobody() async {
        let fixture = CoachFixture(premium: true, isAccountLinked: { false })
        await fixture.entitlements.holdStatus()
        await fixture.viewModel.load()
        XCTAssertEqual(fixture.viewModel.access, .signedOut(ownsPremium: false))
        let waiting = await fixture.entitlements.waitingOnStatus
        XCTAssertEqual(waiting, 0, "the server was not asked")
        fixture.viewModel.draft = "hello"
        await fixture.viewModel.send()
        let sent = await fixture.coach.sent
        XCTAssertTrue(sent.isEmpty)
    }

    func testPremiumOwnedOnThisPhoneOpensTheCoachOnceSignedIn() async {
        let premium = Subscription(tier: .premium, provider: .apple, expiresAt: nil, trialEndsAt: nil)
        var linked = false
        let fixture = CoachFixture(premium: false, subscription: premium, isAccountLinked: { linked })
        await fixture.viewModel.load()
        XCTAssertEqual(fixture.viewModel.access, .signedOut(ownsPremium: true))
        linked = true
        await fixture.viewModel.load()
        XCTAssertEqual(fixture.viewModel.access, .premium, "the purchase is linked to the account")
    }

    func testARestoreOnTheSignedOutPreviewSaysWhatItFound() async {
        let fixture = CoachFixture(premium: false, simulatesPurchase: false, isAccountLinked: { false })
        await fixture.viewModel.restorePurchases()
        XCTAssertEqual(fixture.viewModel.access, .signedOut(ownsPremium: false))
        XCTAssertEqual(fixture.viewModel.restoreNote, CoachCopy.noSubscriptionFound)
    }

    // MARK: - Deleting with no account

    func testDeletingWithNoAccountErasesThePhoneAndSendsNothing() async throws {
        let phone = try await seedPhone()
        let server = FakeAccountServer()
        let auth = StubAccountAuthService(isConfigured: true)
        let service = AccountDeletionService(
            userService: phone.stack.users,
            workoutLogService: phone.stack.logs,
            sessionPolicyStore: phone.stack.policies,
            activeSessionStore: phone.stack.activeSessions,
            authService: MockAuthService(),
            outsideActivityService: phone.stack.activities,
            account: AccountDeletionService.AccountTeardown(
                remote: server, auth: auth, syncStore: phone.stack.store,
                cursorStore: InMemorySyncCursorStore(), engine: phone.stack.engine(server), defaults: defaults
            )
        )
        let appState = skippedAppState()
        try await service.deleteAccount(appState: appState)

        let deletes = await server.deleteCalls
        let signOuts = await auth.signOutCount
        XCTAssertEqual(deletes, 0)
        XCTAssertEqual(signOuts, 0)
        let user = try await phone.stack.users.currentUser()
        XCTAssertNil(user)
        let outbox = try await phone.stack.outbox()
        XCTAssertEqual(outbox, [], "nothing waits for whoever signs in next")
        XCTAssertFalse(appState.isOnboarded, "it lands on the first onboarding screen")
        XCTAssertFalse(appState.hasSkippedAccountSignIn)
        XCTAssertFalse(appState.showAccountDeletionUnderWay)
    }

    // MARK: - The photo

    private func photoSync(photo: Data?, pending: ProfilePhotoRecord.AccountChange?, accountImage: Data?) -> (InMemoryProfilePhotoStore, FakeAccountProfileImageService, ProfilePhotoSync) {
        let store = InMemoryProfilePhotoStore(
            photo: photo, record: ProfilePhotoRecord(pendingChange: pending, revision: UUID(), adoptionCheckedFor: nil)
        )
        let remote = FakeAccountProfileImageService(sessionUserId: Self.identity.userId, image: accountImage)
        return (store, remote, ProfilePhotoSync(store: store, remote: remote))
    }

    func testCombiningKeepsTheAccountsPhotoAndOtherwiseThePhones() async throws {
        let red = ProfilePhotoFixtures.jpeg(.red)
        let blue = ProfilePhotoFixtures.jpeg(.blue)
        let (store, remote, sync) = photoSync(photo: red, pending: .upload, accountImage: blue)
        try store.prepareForFirstLink(accountPhotoWins: true)
        let outcome = try await sync.run(linkedAccount: Self.identity.userId) { true }
        XCTAssertEqual(outcome, .adopted)
        let sets = await remote.setCalls
        XCTAssertEqual(sets, 0, "the account's photo is never overwritten")
        let color = try XCTUnwrap(ProfilePhotoFixtures.centerColor(of: try XCTUnwrap(store.photo())))
        XCTAssertGreaterThan(color.blue, 0.8)

        let (own, emptyRemote, ownSync) = photoSync(photo: red, pending: .upload, accountImage: nil)
        try own.prepareForFirstLink(accountPhotoWins: true)
        let uploaded = try await ownSync.run(linkedAccount: Self.identity.userId) { true }
        XCTAssertEqual(uploaded, .uploaded)
        let image = await emptyRemote.image
        XCTAssertEqual(image, red)
    }

    func testAPhotoRemovedWithNoAccountNeverRemovesTheAccountsPhoto() async throws {
        let blue = ProfilePhotoFixtures.jpeg(.blue)
        for combining in [true, false] {
            let (store, remote, sync) = photoSync(photo: nil, pending: .remove, accountImage: blue)
            try store.prepareForFirstLink(accountPhotoWins: combining)
            _ = try await sync.run(linkedAccount: Self.identity.userId) { true }
            let removes = await remote.removeCalls
            XCTAssertEqual(removes, 0)
        }
    }

    func testTheFilePhotoStoreFollowsTheSameRules() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("photo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileProfilePhotoStore(directory: directory)
        try store.setPhoto(ProfilePhotoFixtures.jpeg(.red))
        try store.prepareForFirstLink(accountPhotoWins: true)
        XCTAssertEqual(store.record().pendingChange, .uploadUnlessAccountHasOne)
        let stale = UUID()
        XCTAssertFalse(try store.replace(with: ProfilePhotoFixtures.jpeg(.blue), from: "u", ifRevision: stale))
        XCTAssertTrue(try store.replace(with: ProfilePhotoFixtures.jpeg(.blue), from: "u", ifRevision: store.record().revision))
        XCTAssertNil(store.record().pendingChange)
        try store.removePhoto()
        try store.prepareForFirstLink(accountPhotoWins: false)
        XCTAssertNil(store.record().pendingChange)
    }

    // MARK: - Helpers

    private struct Phone {
        let stack: SyncTestStack
        let user: User
        let logs: [WorkoutLog]
        let activity: OutsideActivity
    }

    private struct SeededAccount {
        let user: User
        let logs: [WorkoutLog]
        let activity: OutsideActivity
        let policy: SessionPolicy
    }

    /// A phone used without an account: every record written the ordinary way, so the outbox holds them
    /// at today's date.
    private func seedPhone(logCount: Int = 3, phase: Phase = .discipline) async throws -> Phone {
        let stack = SyncTestStack()
        var user = SyncFixtures.user(id: "phone-user", name: "Phone plan", phase: phase)
        user.profile.injuries = ["Knee"]
        user.profile.focusAreas = [.abs]
        user.consistency.weeklyGoal = 2
        try await stack.users.save(user)
        let logs = (1...logCount).map { SyncFixtures.log(daysAgo: $0) }
        for log in logs { try await stack.logs.save(log) }
        let activity = SyncFixtures.activity(daysAgo: 1)
        try await stack.activities.save(activity)
        var policy = SessionPolicy.default
        policy.version = 2
        try await stack.policies.save(policy, for: user.id)
        return Phone(stack: stack, user: user, logs: logs, activity: activity)
    }

    /// An account with an older plan of its own, whose record id differs from the phone's.
    private func seededAccount(
        logCount: Int = 5, phase: Phase = .strength, duration: User.Duration = .seeded(minutes: 20)
    ) async throws -> (FakeAccountServer, SeededAccount) {
        let server = FakeAccountServer()
        var user = SyncFixtures.user(id: "account-user", name: "Account plan", phase: phase)
        user.profile.injuries = ["knees", "shoulders"]
        user.profile.focusAreas = []
        user.consistency.weeklyGoal = 4
        user.duration = duration
        let logs = (10..<(10 + logCount)).map { SyncFixtures.log(daysAgo: $0) }
        let activity = SyncFixtures.activity(daysAgo: 12)
        var policy = SessionPolicy.default
        policy.version = 7
        // The profile lands last, as it does on a real account: every session rewrites it.
        for log in logs {
            await server.seed(.workoutLog, recordId: log.id.uuidString, clientUpdatedAt: SyncFixtures.base,
                              content: .workoutLog(payload: try SyncFixtures.payload(log), completedAt: log.completedAt))
        }
        await server.seed(.outsideActivity, recordId: activity.id.uuidString, clientUpdatedAt: SyncFixtures.base,
                          content: .outsideActivity(payload: try SyncFixtures.payload(activity), date: activity.date))
        await server.seed(.sessionPolicy, recordId: user.id, clientUpdatedAt: SyncFixtures.base,
                          content: .sessionPolicy(payload: try SyncFixtures.payload(policy)))
        await server.seed(.profile, recordId: user.id, clientUpdatedAt: SyncFixtures.base,
                          content: .profile(payload: try SyncFixtures.payload(user), focusAreas: []))
        return (server, SeededAccount(user: user, logs: logs, activity: activity, policy: policy))
    }

    private func unwrapUser(_ stack: SyncTestStack) async throws -> User {
        let user = try await stack.users.currentUser()
        return try XCTUnwrap(user)
    }

    private func linker(
        _ stack: SyncTestStack, _ appState: AppState, _ server: FakeAccountServer, _ coordinator: AccountSyncCoordinator?
    ) -> AccountLinker {
        AccountLinker(
            appState: appState, checker: stack.engine(server), photoStore: InMemoryProfilePhotoStore(), syncCoordinator: coordinator
        )
    }

    private func coordinator(
        _ stack: SyncTestStack, _ appState: AppState, _ server: FakeAccountServer, pullPageSize: Int = 100,
        engine sharedEngine: SyncEngine? = nil, recount: (@Sendable () async throws -> Void)? = nil
    ) -> AccountSyncCoordinator {
        let engine = sharedEngine ?? stack.engine(server, pushBatchSize: 10, pullPageSize: pullPageSize)
        return AccountSyncCoordinator(
            engine: engine,
            store: stack.store,
            appState: appState,
            migrator: LegacyAccountMigrator(
                appState: appState,
                store: stack.store,
                engine: engine,
                recountConsistency: recount ?? LegacyAccountMigrator.recount(
                    users: stack.users, logs: stack.logs, consistency: ConsistencyScoreService()
                )
            ),
            beginBackgroundWork: { _ in {} },
            onRemoteChangesApplied: {}
        )
    }
}

/// A sign-in service whose sign-out waits until the test releases it, like one on a slow network.
actor HeldSignOutAuthService: AccountAuthServiceProtocol {
    nonisolated let isConfigured = true
    private let stub = StubAccountAuthService(isConfigured: true)
    private var held: CheckedContinuation<Void, Never>?

    func waitForSignOut() async {
        while held == nil { await Task.yield() }
    }

    func releaseSignOut() {
        held?.resume()
        held = nil
    }

    func currentIdentity() async -> AccountIdentity? { await stub.currentIdentity() }
    func signInWithApple() async throws -> AccountIdentity { try await stub.signInWithApple() }
    func signInWithGoogle() async throws -> AccountIdentity { try await stub.signInWithGoogle() }
    func sendEmailCode(to email: String) async throws -> EmailCodeChallenge { try await stub.sendEmailCode(to: email) }
    func verifyEmailCode(_ code: String, for challenge: EmailCodeChallenge) async throws -> AccountIdentity {
        try await stub.verifyEmailCode(code, for: challenge)
    }
    func sessionToken() async throws -> String? { try await stub.sessionToken() }
    func signOut() async {
        await withCheckedContinuation { held = $0 }
        await stub.signOut()
    }
}
