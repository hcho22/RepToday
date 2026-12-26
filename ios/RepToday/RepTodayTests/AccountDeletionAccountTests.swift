import XCTest
@testable import RepToday

/// US-AU05: deleting the account removes its server data and its Clerk user (`accounts:deleteAccount`)
/// and then everything on the device, in that order. A failure before the server step completes
/// changes nothing anywhere; a repeat after it completes skips it; and nothing is uploaded once
/// deletion has started.
final class AccountDeletionAccountTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "AccountDeletionAccountTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private static let identity = AccountIdentity(userId: "user_delete_me", email: "sam@example.com", method: .google)

    private struct Fixture {
        let stack: SyncTestStack
        let server: FakeAccountServer
        let auth: StubAccountAuthService
        let cursor: InMemorySyncCursorStore
        let service: AccountDeletionService
        let appState: AppState
    }

    private func makeFixture(
        remote: (any SyncRemote)? = nil,
        identity: AccountIdentity = AccountDeletionAccountTests.identity,
        appleConfirmation: (any AppleDeletionConfirming)? = nil,
        activeSessionStore: (any ActiveSessionStore)? = nil
    ) async throws -> Fixture {
        let stack = SyncTestStack()
        let user = SyncFixtures.user()
        try await stack.users.save(user)
        try await stack.logs.save(SyncFixtures.log(daysAgo: 1))
        try await stack.activities.save(SyncFixtures.activity(daysAgo: 1))
        try await stack.policies.save(.default, for: user.id)
        let server = FakeAccountServer()
        let cursor = InMemorySyncCursorStore()
        try await stack.engine(server, cursor: cursor).sync()
        // A change made since the last sync, still waiting.
        try await stack.logs.save(SyncFixtures.log(daysAgo: 0))
        cursor.setCursor(42)

        let auth = StubAccountAuthService(isConfigured: true, identity: identity, token: "session-token")
        let service = AccountDeletionService(
            userService: stack.users,
            workoutLogService: stack.logs,
            sessionPolicyStore: stack.policies,
            activeSessionStore: activeSessionStore ?? stack.activeSessions,
            authService: MockAuthService(),
            outsideActivityService: stack.activities,
            account: AccountDeletionService.AccountTeardown(
                remote: remote ?? server,
                auth: auth,
                syncStore: stack.store,
                cursorStore: cursor,
                engine: stack.engine(server, cursor: cursor),
                defaults: defaults,
                appleConfirmation: appleConfirmation
            )
        )
        let appState = try await MainActor.run { () throws -> AppState in
            let state = AppState(userDefaults: defaults)
            try state.linkAccount(identity)
            state.isOnboarded = true
            return state
        }
        return Fixture(stack: stack, server: server, auth: auth, cursor: cursor, service: service, appState: appState)
    }

    func testDeletesTheAccountOnTheServerThenEverythingOnTheDevice() async throws {
        let fixture = try await makeFixture()

        try await fixture.service.deleteAccount(appState: fixture.appState)

        let deleteCalls = await fixture.server.deleteCalls
        XCTAssertEqual(deleteCalls, 1)
        let serverRows = await fixture.server.rows
        XCTAssertTrue(serverRows.isEmpty, "the account's server data is gone")
        let user = try await fixture.stack.users.currentUser()
        XCTAssertNil(user)
        let logs = try await fixture.stack.logs.workoutLogs(from: nil, to: nil)
        XCTAssertTrue(logs.isEmpty)
        let activities = try await fixture.stack.activities.activities(from: nil, to: nil)
        XCTAssertTrue(activities.isEmpty)
        let outbox = try await fixture.stack.outbox()
        XCTAssertEqual(outbox, [], "nothing waits to upload to whichever account signs in next")
        XCTAssertEqual(fixture.cursor.cursor(), 0)
        let signOuts = await fixture.auth.signOutCount
        XCTAssertEqual(signOuts, 1, "the session on the device is ended")
        await MainActor.run {
            XCTAssertNil(fixture.appState.account)
            XCTAssertNil(fixture.appState.legacyMigrationStage)
            XCTAssertFalse(fixture.appState.isOnboarded)
            XCTAssertFalse(fixture.appState.isAccountDeletionInProgress)
        }
        XCTAssertNil(defaults.string(forKey: AccountDeletionService.AccountTeardown.remoteDeletionMarkerKey))
    }

    func testOfflineDeletionChangesNothingAndSaysItNeedsAConnection() async throws {
        let fixture = try await makeFixture()
        await fixture.server.setOffline(true)

        do {
            try await fixture.service.deleteAccount(appState: fixture.appState)
            XCTFail("deletion needs a connection")
        } catch {
            XCTAssertEqual(error as? AccountDeletionError, .needsConnection)
        }

        let user = try await fixture.stack.users.currentUser()
        XCTAssertNotNil(user, "nothing on the device was deleted")
        let logs = try await fixture.stack.logs.workoutLogs(from: nil, to: nil)
        XCTAssertEqual(logs.count, 2)
        let outbox = try await fixture.stack.outbox()
        XCTAssertFalse(outbox.isEmpty, "the waiting change is still queued")
        let serverRows = await fixture.server.rows
        XCTAssertFalse(serverRows.isEmpty, "nothing on the server was deleted")
        let deleteCalls = await fixture.server.deleteCalls
        XCTAssertEqual(deleteCalls, 1)
        await MainActor.run {
            XCTAssertEqual(fixture.appState.account, Self.identity)
            XCTAssertTrue(fixture.appState.isOnboarded)
            XCTAssertFalse(fixture.appState.isAccountDeletionInProgress, "sync resumes")
        }
    }

    func testNoSessionForTheLinkedAccountAsksForSignInAndChangesNothing() async throws {
        let fixture = try await makeFixture()
        await fixture.server.failDeletion(with: .notSignedIn)
        do {
            try await fixture.service.deleteAccount(appState: fixture.appState)
            XCTFail("with no session the request never leaves the phone")
        } catch {
            XCTAssertEqual(error as? AccountDeletionError, .needsSignIn)
        }
        let user = try await fixture.stack.users.currentUser()
        XCTAssertNotNil(user)
        XCTAssertNil(defaults.string(forKey: AccountDeletionService.AccountTeardown.remoteDeletionRequestedKey))
    }

    // MARK: - Committed once sent

    /// The server committed the deletion and the answer was lost on the way back: the phone wipes
    /// itself as on success and says the deletion is under way.
    func testAResponseLostAfterTheServerCommittedStillWipesThePhone() async throws {
        let fixture = try await makeFixture()
        await fixture.server.loseDeletionResponse()

        try await fixture.service.deleteAccount(appState: fixture.appState)

        try await assertWipedWithDeletionUnderWay(fixture)
    }

    /// An ambiguous answer after the request was sent (the server may have marked the account first)
    /// counts as committed too.
    func testAnAmbiguousAnswerAfterTheRequestWasSentCountsAsCommitted() async throws {
        for error in [SyncRemoteError.rejected(code: nil, message: "Server Error"), .invalidResponse, .noResponse] {
            let fixture = try await makeFixture()
            await fixture.server.failDeletion(with: error)

            try await fixture.service.deleteAccount(appState: fixture.appState)

            try await assertWipedWithDeletionUnderWay(fixture)
        }
    }

    /// The request went out on an earlier attempt and the job has since deleted the Clerk user, so no
    /// session can be had: the retry finishes the deletion on the phone rather than asking for a
    /// sign-in that can never succeed.
    func testARetryAfterTheClerkUserIsGoneFinishesOnThePhone() async throws {
        let fixture = try await makeFixture()
        defaults.set(Self.identity.userId, forKey: AccountDeletionService.AccountTeardown.remoteDeletionRequestedKey)
        await fixture.server.failDeletion(with: .notSignedIn)

        try await fixture.service.deleteAccount(appState: fixture.appState)

        try await assertWipedWithDeletionUnderWay(fixture)
    }

    /// A first request that never left the phone is forgotten, so the next attempt online is an
    /// ordinary deletion.
    func testARequestThatNeverLeftThePhoneIsNotTreatedAsSent() async throws {
        let fixture = try await makeFixture()
        await fixture.server.setOffline(true)
        _ = try? await fixture.service.deleteAccount(appState: fixture.appState)
        XCTAssertNil(defaults.string(forKey: AccountDeletionService.AccountTeardown.remoteDeletionRequestedKey))

        await fixture.server.setOffline(false)
        try await fixture.service.deleteAccount(appState: fixture.appState)

        let user = try await fixture.stack.users.currentUser()
        XCTAssertNil(user)
        await MainActor.run { XCTAssertFalse(fixture.appState.showAccountDeletionUnderWay) }
    }

    /// Answers that provably come before the server marks anything delete nothing and say so.
    func testARefusalBeforeTheMarkDeletesNothing() async throws {
        let refusals: [(SyncRemoteError, AccountDeletionError)] = [
            (.unauthenticated, .needsSignIn),
            (.rejected(code: "deletion_unavailable", message: "Account deletion is not configured on this deployment."), .unavailable),
        ]
        for (refusal, expected) in refusals {
            let fixture = try await makeFixture()
            await fixture.server.failDeletion(with: refusal)
            do {
                try await fixture.service.deleteAccount(appState: fixture.appState)
                XCTFail("\(refusal) must not count as a committed deletion")
            } catch {
                XCTAssertEqual(error as? AccountDeletionError, expected)
            }
            try await assertNothingDeleted(fixture)
        }
    }

    /// Offline, the session token cannot be refreshed, so the request is never built: nothing is
    /// deleted and the phone says deletion needs a connection.
    func testAnOfflineSessionTokenFetchDeletesNothing() async throws {
        let offlineRemote = ConvexSyncRemote(client: ConvexHTTPClient(deploymentURL: URL(string: "https://a-b-1.convex.cloud")!) {
            throw URLError(.notConnectedToInternet)
        })
        let fixture = try await makeFixture(remote: offlineRemote)
        do {
            try await fixture.service.deleteAccount(appState: fixture.appState)
            XCTFail("a request that was never built must not count as sent")
        } catch {
            XCTAssertEqual(error as? AccountDeletionError, .needsConnection)
        }
        try await assertNothingDeleted(fixture)
    }

    // MARK: - A relaunch with the request recorded

    /// The app was closed while the request was out: the next launch sends it again and finishes the
    /// teardown, telling the user once that the deletion is under way.
    func testARelaunchWithTheRequestRecordedFinishesTheDeletion() async throws {
        let fixture = try await makeFixture()
        defaults.set(Self.identity.userId, forKey: AccountDeletionService.AccountTeardown.remoteDeletionRequestedKey)

        try await fixture.service.resumeRequestedDeletion(appState: fixture.appState)

        let deleteCalls = await fixture.server.deleteCalls
        XCTAssertEqual(deleteCalls, 1)
        try await assertWipedWithDeletionUnderWay(fixture)

        await MainActor.run { fixture.appState.showAccountDeletionUnderWay = false }
        try await fixture.service.resumeRequestedDeletion(appState: fixture.appState)
        await MainActor.run { XCTAssertFalse(fixture.appState.showAccountDeletionUnderWay, "the message shows once") }
    }

    func testARelaunchWithNoRequestForTheLinkedAccountChangesNothing() async throws {
        for recorded in [nil, "user_someone_else"] {
            let fixture = try await makeFixture()
            defaults.set(recorded, forKey: AccountDeletionService.AccountTeardown.remoteDeletionRequestedKey)

            try await fixture.service.resumeRequestedDeletion(appState: fixture.appState)

            let deleteCalls = await fixture.server.deleteCalls
            XCTAssertEqual(deleteCalls, 0)
            let user = try await fixture.stack.users.currentUser()
            XCTAssertNotNil(user)
            await MainActor.run {
                XCTAssertEqual(fixture.appState.account, Self.identity)
                XCTAssertFalse(fixture.appState.showAccountDeletionUnderWay)
            }
        }
    }

    /// The account already answered that it is being deleted (from another device), so its Clerk user
    /// may be gone and no session can be had: Delete account sends nothing and goes straight to the
    /// device teardown, never asking for a sign-in or a connection.
    func testDeletingAnAccountAlreadyBeingDeletedWipesThePhoneWithoutARequest() async throws {
        let failingToken = ConvexSyncRemote(client: ConvexHTTPClient(deploymentURL: URL(string: "https://a-b-1.convex.cloud")!) {
            throw URLError(.notConnectedToInternet)
        })
        let noToken = ConvexSyncRemote(client: ConvexHTTPClient(deploymentURL: URL(string: "https://a-b-1.convex.cloud")!) { nil })
        for remote in [failingToken, noToken] {
            let fixture = try await makeFixture(remote: remote)
            await MainActor.run { fixture.appState.markLinkedAccountBeingDeleted() }

            try await fixture.service.deleteAccount(appState: fixture.appState)

            try await assertWipedWithDeletionUnderWay(fixture)
            await MainActor.run { XCTAssertFalse(fixture.appState.isLinkedAccountBeingDeleted) }
        }
    }

    private func assertNothingDeleted(_ fixture: Fixture, file: StaticString = #filePath, line: UInt = #line) async throws {
        let user = try await fixture.stack.users.currentUser()
        XCTAssertNotNil(user, file: file, line: line)
        let logs = try await fixture.stack.logs.workoutLogs(from: nil, to: nil)
        XCTAssertEqual(logs.count, 2, file: file, line: line)
        await MainActor.run {
            XCTAssertEqual(fixture.appState.account, Self.identity, file: file, line: line)
            XCTAssertTrue(fixture.appState.isOnboarded, file: file, line: line)
            XCTAssertFalse(fixture.appState.showAccountDeletionUnderWay, file: file, line: line)
        }
        XCTAssertNil(defaults.string(forKey: AccountDeletionService.AccountTeardown.remoteDeletionRequestedKey), file: file, line: line)
    }

    private func assertWipedWithDeletionUnderWay(_ fixture: Fixture, file: StaticString = #filePath, line: UInt = #line) async throws {
        let user = try await fixture.stack.users.currentUser()
        XCTAssertNil(user, file: file, line: line)
        let logs = try await fixture.stack.logs.workoutLogs(from: nil, to: nil)
        XCTAssertTrue(logs.isEmpty, file: file, line: line)
        let outbox = try await fixture.stack.outbox()
        XCTAssertEqual(outbox, [], file: file, line: line)
        await MainActor.run {
            XCTAssertTrue(fixture.appState.showAccountDeletionUnderWay, file: file, line: line)
            XCTAssertNil(fixture.appState.account, file: file, line: line)
            XCTAssertFalse(fixture.appState.isOnboarded, file: file, line: line)
        }
        XCTAssertNil(defaults.string(forKey: AccountDeletionService.AccountTeardown.remoteDeletionRequestedKey), file: file, line: line)
    }

    func testARepeatAfterTheServerStepSkipsItAndFinishesOnTheDevice() async throws {
        let fixture = try await makeFixture()
        // The server step finished on an earlier attempt, which then stopped before the device teardown.
        defaults.set(Self.identity.userId, forKey: AccountDeletionService.AccountTeardown.remoteDeletionMarkerKey)
        await fixture.server.failDeletion(with: .unauthenticated)

        try await fixture.service.deleteAccount(appState: fixture.appState)

        let deleteCalls = await fixture.server.deleteCalls
        XCTAssertEqual(deleteCalls, 0, "a deleted account's session cannot reach the server again, and need not")
        let user = try await fixture.stack.users.currentUser()
        XCTAssertNil(user)
        await MainActor.run { XCTAssertFalse(fixture.appState.isOnboarded) }
    }

    func testDeletingTwiceIsSafe() async throws {
        let fixture = try await makeFixture()
        try await fixture.service.deleteAccount(appState: fixture.appState)
        try await fixture.service.deleteAccount(appState: fixture.appState)
        let deleteCalls = await fixture.server.deleteCalls
        XCTAssertEqual(deleteCalls, 1, "the second run has no account to delete on the server")
        let user = try await fixture.stack.users.currentUser()
        XCTAssertNil(user)
    }

    func testABuildWithNoAccountBackendDeletesOnTheDeviceOnly() async throws {
        let stack = SyncTestStack()
        try await stack.users.save(SyncFixtures.user())
        let service = AccountDeletionService(
            userService: stack.users,
            workoutLogService: stack.logs,
            sessionPolicyStore: stack.policies,
            activeSessionStore: stack.activeSessions,
            authService: MockAuthService(),
            outsideActivityService: stack.activities,
            account: AccountDeletionService.AccountTeardown(
                remote: nil,
                auth: StubAccountAuthService(),
                syncStore: stack.store,
                cursorStore: InMemorySyncCursorStore(),
                defaults: defaults
            )
        )
        let appState = try await MainActor.run { () throws -> AppState in
            let state = AppState(userDefaults: defaults)
            try state.linkAccount(Self.identity)
            state.isOnboarded = true
            return state
        }
        try await service.deleteAccount(appState: appState)
        let user = try await stack.users.currentUser()
        XCTAssertNil(user)
        let outbox = try await stack.outbox()
        XCTAssertEqual(outbox, [])
    }

    // MARK: - Clerk not reachable yet

    /// The server committed the deletion but could not reach Clerk: the phone wipes its data exactly as
    /// on success and says the sign-in removal finishes on its own, instead of claiming nothing changed.
    func testAPendingSignInRemovalStillWipesThePhoneAndSaysSo() async throws {
        let fixture = try await makeFixture()
        await fixture.server.answerDeletion(with: .underWay)

        try await fixture.service.deleteAccount(appState: fixture.appState)

        let user = try await fixture.stack.users.currentUser()
        XCTAssertNil(user)
        let logs = try await fixture.stack.logs.workoutLogs(from: nil, to: nil)
        XCTAssertTrue(logs.isEmpty)
        let outbox = try await fixture.stack.outbox()
        XCTAssertEqual(outbox, [])
        await MainActor.run {
            XCTAssertTrue(fixture.appState.showAccountDeletionUnderWay)
            XCTAssertNil(fixture.appState.account)
            XCTAssertFalse(fixture.appState.isOnboarded)
        }
        XCTAssertFalse(defaults.bool(forKey: AccountDeletionService.AccountTeardown.deletionUnderWayKey))
        XCTAssertEqual(
            RootView.deletionNoticeMessage(appleGuidance: false, deletionUnderWay: true),
            "Your Rep Today data is deleted from this phone. Your account is being deleted, and that finishes on its own - there's nothing more you need to do."
        )
    }

    func testACompleteDeletionShowsNoPendingNote() async throws {
        let fixture = try await makeFixture()

        try await fixture.service.deleteAccount(appState: fixture.appState)

        await MainActor.run { XCTAssertFalse(fixture.appState.showAccountDeletionUnderWay) }
    }

    // MARK: - Ending Apple access (ADR-0025)

    private static let appleIdentity = AccountIdentity(userId: "user_delete_me", email: nil, method: .apple)
    private static let ended = RemoteAccountDeletion(isComplete: true, appleAccessEnded: true)

    /// Apple is asked once the person has confirmed and before anything is sent; its code goes with that one
    /// request, and with access ended there is nothing left for the person to do.
    func testAsksAppleThenDeletesAndShowsNoStepsWhenAccessEnded() async throws {
        let server = FakeAccountServer()
        let confirmation = SpyAppleConfirmation(code: "apple-code")
        let fixture = try await makeFixture(remote: server, identity: Self.appleIdentity, appleConfirmation: confirmation)
        await server.answerDeletion(with: Self.ended)
        await confirmation.whileAsking { [defaults] in
            let calls = await server.deleteCalls
            XCTAssertEqual(calls, 0, "Apple is asked before the request")
            XCTAssertNil(
                defaults?.string(forKey: AccountDeletionService.AccountTeardown.remoteDeletionRequestedKey),
                "closing the app on Apple's sheet must not look like a request that went out"
            )
            let user = try? await fixture.stack.users.currentUser()
            XCTAssertNotNil(user, "nothing is deleted while Apple is asking")
        }

        try await fixture.service.deleteAccount(appState: fixture.appState, appleAccess: .linkedToAccount)

        let asked = await confirmation.askCount
        XCTAssertEqual(asked, 1)
        let codes = await server.deletionCodes
        XCTAssertEqual(codes, ["apple-code"])
        try await assertDeleted(fixture, showsAppleSteps: false)
        XCTAssertFalse(everythingKept().contains("apple-code"), "the code is never kept")
    }

    /// Cancelling Apple's sheet, the server not confirming, and a lost answer all still delete the account,
    /// and all show the manual steps.
    func testDeletesAndShowsTheStepsWheneverAccessWasNotConfirmedEnded() async throws {
        // The person closed Apple's sheet: the request goes out with no code.
        let canceled = FakeAccountServer()
        var fixture = try await makeFixture(remote: canceled, identity: Self.appleIdentity, appleConfirmation: SpyAppleConfirmation(code: nil))
        try await fixture.service.deleteAccount(appState: fixture.appState, appleAccess: .linkedToAccount)
        let codes = await canceled.deletionCodes
        XCTAssertEqual(codes, [nil])
        try await assertDeleted(fixture, showsAppleSteps: true)

        // The server could not end it.
        let refused = FakeAccountServer()
        fixture = try await makeFixture(remote: refused, identity: Self.appleIdentity, appleConfirmation: SpyAppleConfirmation(code: "apple-code"))
        try await fixture.service.deleteAccount(appState: fixture.appState, appleAccess: .linkedToAccount)
        try await assertDeleted(fixture, showsAppleSteps: true)

        // The answer was lost, so whether it ended is unknown.
        let lost = FakeAccountServer()
        fixture = try await makeFixture(remote: lost, identity: Self.appleIdentity, appleConfirmation: SpyAppleConfirmation(code: "apple-code"))
        await lost.loseDeletionResponse()
        try await fixture.service.deleteAccount(appState: fixture.appState, appleAccess: .linkedToAccount)
        try await assertDeleted(fixture, showsAppleSteps: true)
        await MainActor.run { XCTAssertTrue(fixture.appState.showAccountDeletionUnderWay) }
        XCTAssertFalse(everythingKept().contains("apple-code"))
    }

    /// Apple linked beside another method is asked too; without Apple, or with only an identifier from
    /// before accounts, nobody is asked.
    func testAsksOnlyWhenAppleIsLinkedToTheAccount() async throws {
        for (access, asks, steps) in [
            (AppleAccessAtDeletion.linkedToAccount, 1, true),
            (.manualSteps, 0, true),
            (.none, 0, false),
        ] {
            let confirmation = SpyAppleConfirmation(code: nil)
            let fixture = try await makeFixture(identity: Self.identity, appleConfirmation: confirmation)
            try await fixture.service.deleteAccount(appState: fixture.appState, appleAccess: access)
            let asked = await confirmation.askCount
            XCTAssertEqual(asked, asks, "\(access)")
            try await assertDeleted(fixture, showsAppleSteps: steps)
        }
    }

    /// Offline still refuses as it always did - nothing deleted, no steps - and the next try asks Apple
    /// again, because the first code was not kept.
    func testARefusalBeforeTheMarkShowsNoStepsAndAsksAgainNextTime() async throws {
        let server = FakeAccountServer()
        let confirmation = SpyAppleConfirmation(code: "apple-code")
        let fixture = try await makeFixture(remote: server, identity: Self.appleIdentity, appleConfirmation: confirmation)
        let refusals: [(SyncRemoteError, AccountDeletionError)] = [
            (.unreachable, .needsConnection),
            (.notSignedIn, .needsSignIn),
            (.unauthenticated, .needsSignIn),
            (.rejected(code: "deletion_unavailable", message: ""), .unavailable),
        ]
        for (refusal, expected) in refusals {
            await server.failDeletion(with: refusal)
            do {
                try await fixture.service.deleteAccount(appState: fixture.appState, appleAccess: .linkedToAccount)
                XCTFail("\(refusal) must not delete")
            } catch {
                XCTAssertEqual(error as? AccountDeletionError, expected)
            }
            await MainActor.run {
                XCTAssertFalse(fixture.appState.showAppleSignOutGuidance)
                XCTAssertEqual(fixture.appState.account, Self.appleIdentity)
            }
            XCTAssertNil(defaults.object(forKey: AccountDeletionService.AccountTeardown.appleStepsOwedKey))
        }
        XCTAssertFalse(everythingKept().contains("apple-code"))

        await server.failDeletion(with: nil)
        await server.answerDeletion(with: Self.ended)
        try await fixture.service.deleteAccount(appState: fixture.appState, appleAccess: .linkedToAccount)
        let asked = await confirmation.askCount
        XCTAssertEqual(asked, refusals.count + 1)
        try await assertDeleted(fixture, showsAppleSteps: false)
    }

    /// The server step finished and the device teardown then failed: the retry asks nothing, and goes by
    /// what the server answered the first time.
    func testARetryAfterTheServerStepAsksNothingAndKeepsItsAnswer() async throws {
        for ended in [true, false] {
            let confirmation = SpyAppleConfirmation(code: "apple-code")
            let fixture = try await makeFixture(identity: Self.appleIdentity, appleConfirmation: confirmation)
            defaults.set(Self.appleIdentity.userId, forKey: AccountDeletionService.AccountTeardown.remoteDeletionMarkerKey)
            defaults.set(!ended, forKey: AccountDeletionService.AccountTeardown.appleStepsOwedKey)

            try await fixture.service.deleteAccount(appState: fixture.appState, appleAccess: .linkedToAccount)

            let asked = await confirmation.askCount
            XCTAssertEqual(asked, 0)
            try await assertDeleted(fixture, showsAppleSteps: !ended)
        }
    }

    /// A deletion finished at the next launch shows the steps when they were owed, and never opens Apple's
    /// sheet. A request sent by an older version recorded nothing, so the account's own method answers.
    func testADeletionFinishedAtTheNextLaunchShowsTheStepsWhenOwed() async throws {
        for (identity, recorded, steps) in [
            (Self.appleIdentity, true as Bool?, true),
            (Self.appleIdentity, false, false),
            (Self.appleIdentity, nil, true),
            (Self.identity, true, true),
            (Self.identity, nil, false),
        ] {
            let confirmation = SpyAppleConfirmation(code: "apple-code")
            let fixture = try await makeFixture(identity: identity, appleConfirmation: confirmation)
            defaults.set(identity.userId, forKey: AccountDeletionService.AccountTeardown.remoteDeletionRequestedKey)
            if let recorded {
                defaults.set(recorded, forKey: AccountDeletionService.AccountTeardown.appleStepsOwedKey)
            }

            try await fixture.service.resumeRequestedDeletion(appState: fixture.appState)

            let asked = await confirmation.askCount
            XCTAssertEqual(asked, 0)
            try await assertDeleted(fixture, showsAppleSteps: steps)
            await MainActor.run { XCTAssertTrue(fixture.appState.showAccountDeletionUnderWay) }
        }
    }

    /// An account another device is already deleting: no request, so no sheet, and the steps show.
    func testAnAccountAlreadyBeingDeletedAsksNothingAndShowsTheSteps() async throws {
        let confirmation = SpyAppleConfirmation(code: "apple-code")
        let fixture = try await makeFixture(identity: Self.appleIdentity, appleConfirmation: confirmation)
        await MainActor.run { fixture.appState.markLinkedAccountBeingDeleted() }
        try await fixture.service.deleteAccount(appState: fixture.appState, appleAccess: .linkedToAccount)
        let asked = await confirmation.askCount
        XCTAssertEqual(asked, 0)
        try await assertDeleted(fixture, showsAppleSteps: true)
    }

    /// The steps survive the app being closed while they show, until they are answered.
    func testTheStepsComeBackAtTheNextLaunchUntilAnswered() async throws {
        let fixture = try await makeFixture(identity: Self.appleIdentity, appleConfirmation: SpyAppleConfirmation(code: nil))
        try await fixture.service.deleteAccount(appState: fixture.appState, appleAccess: .linkedToAccount)
        await MainActor.run {
            let relaunched = AppState(userDefaults: defaults)
            XCTAssertTrue(relaunched.showAppleSignOutGuidance)
            relaunched.showAppleSignOutGuidance = false
            XCTAssertFalse(AppState(userDefaults: defaults).showAppleSignOutGuidance)
        }
    }

    /// Signing out or erasing the phone deletes no account, so neither asks Apple nor shows its steps.
    func testErasingThisDeviceShowsNoAppleSteps() async throws {
        let confirmation = SpyAppleConfirmation(code: "apple-code")
        let fixture = try await makeFixture(identity: Self.appleIdentity, appleConfirmation: confirmation)
        try await fixture.service.eraseThisDevice(appState: fixture.appState)
        let asked = await confirmation.askCount
        XCTAssertEqual(asked, 0)
        await MainActor.run { XCTAssertFalse(fixture.appState.showAppleSignOutGuidance) }
    }

    /// The server deleted the account, the phone cleanup then failed, and the person erased or signed out
    /// instead of retrying: the steps still show when the server did not end Apple's access, and only then.
    func testErasingAfterTheAccountIsDeletedKeepsTheOwedAppleSteps() async throws {
        for ended in [true, false] {
            let fixture = try await makeFixture(
                remote: AnsweringRemote(outcome: RemoteAccountDeletion(isComplete: true, appleAccessEnded: ended)),
                identity: Self.appleIdentity,
                appleConfirmation: SpyAppleConfirmation(code: "apple-code"),
                activeSessionStore: FailsFirstClearStore()
            )
            do {
                try await fixture.service.deleteAccount(appState: fixture.appState, appleAccess: .linkedToAccount)
                XCTFail("the phone cleanup should have failed")
            } catch {}

            try await fixture.service.eraseThisDevice(appState: fixture.appState)

            try await assertDeleted(fixture, showsAppleSteps: !ended)
        }
    }

    /// Steps recorded for another account's deletion are not this account's.
    func testErasingIgnoresStepsOwedForAnotherAccount() async throws {
        let fixture = try await makeFixture(identity: Self.appleIdentity)
        defaults.set("user_someone_else", forKey: AccountDeletionService.AccountTeardown.remoteDeletionMarkerKey)
        defaults.set(true, forKey: AccountDeletionService.AccountTeardown.appleStepsOwedKey)

        try await fixture.service.eraseThisDevice(appState: fixture.appState)

        try await assertDeleted(fixture, showsAppleSteps: false)
    }

    func testOnlyABuildWithABackendAndAConfirmationCanEndAppleAccess() async throws {
        let with = try await makeFixture(appleConfirmation: SpyAppleConfirmation(code: nil))
        XCTAssertTrue(with.service.canEndAppleAccess)
        let without = try await makeFixture()
        XCTAssertFalse(without.service.canEndAppleAccess)
    }

    func testTheNoticeNamesApplesOwnSteps() {
        XCTAssertEqual(RootView.deletionNoticeTitle(appleGuidance: true), "One more step")
        XCTAssertEqual(
            RootView.deletionNoticeMessage(appleGuidance: true, deletionUnderWay: false),
            "Your Rep Today data is deleted. Your Apple Account may still list Rep Today. To remove it, open Settings, "
                + "tap your name, then Sign in with Apple. Choose Rep Today, then Delete."
        )
        let underWay = RootView.deletionNoticeMessage(appleGuidance: true, deletionUnderWay: true)
        XCTAssertTrue(underWay.contains("Your account is being deleted, and that finishes on its own."))
        XCTAssertTrue(underWay.hasSuffix("Choose Rep Today, then Delete."))
        XCTAssertFalse(underWay.contains("nothing more you need to do"), "there is one more thing to do")
        XCTAssertEqual(RootView.appleStepsURL.absoluteString, "https://support.apple.com/102571")
    }

    /// Everything the app kept in its settings, as text.
    private func everythingKept() -> String {
        String(describing: defaults.persistentDomain(forName: suiteName) ?? [:])
    }

    private func assertDeleted(
        _ fixture: Fixture, showsAppleSteps: Bool, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let user = try await fixture.stack.users.currentUser()
        XCTAssertNil(user, file: file, line: line)
        await MainActor.run {
            XCTAssertNil(fixture.appState.account, file: file, line: line)
            XCTAssertFalse(fixture.appState.isOnboarded, file: file, line: line)
            XCTAssertEqual(fixture.appState.showAppleSignOutGuidance, showsAppleSteps, file: file, line: line)
            // Each case starts clean: the fixture's `AppState` is built over the same defaults.
            fixture.appState.showAppleSignOutGuidance = false
        }
        for key in [
            AccountDeletionService.AccountTeardown.appleStepsOwedKey,
            AccountDeletionService.AccountTeardown.remoteDeletionRequestedKey,
            AccountDeletionService.AccountTeardown.remoteDeletionMarkerKey,
        ] {
            XCTAssertNil(defaults.object(forKey: key), key, file: file, line: line)
        }
    }

    /// Erasing the phone, when its data belongs to another account, does not delete that account.
    func testErasingThisDeviceDeletesNoAccount() async throws {
        let fixture = try await makeFixture()

        try await fixture.service.eraseThisDevice(appState: fixture.appState)

        let deleteCalls = await fixture.server.deleteCalls
        XCTAssertEqual(deleteCalls, 0)
        let logs = try await fixture.stack.logs.workoutLogs(from: nil, to: nil)
        XCTAssertTrue(logs.isEmpty)
        let outbox = try await fixture.stack.outbox()
        XCTAssertEqual(outbox, [])
        await MainActor.run {
            XCTAssertNil(fixture.appState.account)
            XCTAssertFalse(fixture.appState.isOnboarded)
            XCTAssertFalse(fixture.appState.isAccountDeletionInProgress)
        }
    }

    @MainActor
    func testNothingSyncsWhileDeletionIsInProgress() async throws {
        let stack = SyncTestStack()
        try await stack.users.save(SyncFixtures.user())
        let appState = AppState(userDefaults: defaults)
        try appState.linkAccount(Self.identity)
        appState.isOnboarded = true
        let server = FakeAccountServer()
        let cursor = InMemorySyncCursorStore()
        let coordinator = AccountSyncCoordinator(
            engine: stack.engine(server, cursor: cursor),
            store: stack.store,
            appState: appState,
            migrator: LegacyAccountMigrator(appState: appState, store: stack.store),
            beginBackgroundWork: { _ in {} },
            onRemoteChangesApplied: {}
        )
        appState.isAccountDeletionInProgress = true
        await coordinator.syncNow()
        let pushes = await server.pushCalls
        XCTAssertEqual(pushes, 0)
        appState.isAccountDeletionInProgress = false
        await coordinator.syncNow()
        let pushesAfter = await server.pushCalls
        XCTAssertEqual(pushesAfter, 1)
    }
}

private struct AnsweringRemote: SyncRemote {
    let outcome: RemoteAccountDeletion
    func push(_ changes: [PendingSyncChange]) async throws -> SyncPushResult? { throw SyncRemoteError.unreachable }
    func pull(since: Int, limit: Int) async throws -> SyncPullPage { throw SyncRemoteError.unreachable }
    func deleteAccount(appleAuthorizationCode: String?) async throws -> RemoteAccountDeletion { outcome }
}

/// Fails its first wholesale clear, as a store that could not be saved would.
private actor FailsFirstClearStore: ActiveSessionStore {
    private struct ClearFailed: Error {}
    private var hasFailed = false
    func load(for userId: String) async throws -> ActiveSessionState? { nil }
    func save(_ state: ActiveSessionState, for userId: String) async throws {}
    func clear(for userId: String) async throws {}
    func clearAll() async throws {
        guard hasFailed else {
            hasFailed = true
            throw ClearFailed()
        }
    }
}

/// Stands in for Apple's sheet: counts how often it opens and answers with a code, or `nil` as when the
/// person closes it.
private actor SpyAppleConfirmation: AppleDeletionConfirming {
    private let code: String?
    private(set) var askCount = 0
    private var observer: (@Sendable () async -> Void)?

    init(code: String?) {
        self.code = code
    }

    func whileAsking(_ observer: @escaping @Sendable () async -> Void) {
        self.observer = observer
    }

    func authorizationCode() async -> String? {
        askCount += 1
        await observer?()
        return code
    }
}
