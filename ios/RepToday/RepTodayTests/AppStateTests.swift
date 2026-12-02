import XCTest
#if canImport(UIKit)
import UIKit
#endif
@testable import RepToday

final class AppStateTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "RepToday.AppStateTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testDefaultsRouteToOnboardingAndHomeTab() {
        let appState = AppState(userDefaults: defaults)

        XCTAssertFalse(appState.isOnboarded)
        XCTAssertEqual(appState.selectedTab, .home)
    }

    func testStatePersistsToUserDefaults() {
        let appState = AppState(userDefaults: defaults)
        appState.isOnboarded = true
        appState.selectedTab = .progress

        let reloaded = AppState(userDefaults: defaults)
        XCTAssertTrue(reloaded.isOnboarded)
        XCTAssertEqual(reloaded.selectedTab, .progress)
    }

    func testInvalidPersistedTabFallsBackToHome() {
        defaults.set("missing-tab", forKey: "AppState.selectedTab")

        let appState = AppState(userDefaults: defaults)

        XCTAssertEqual(appState.selectedTab, .home)
    }

    // MARK: - Continuous-circuit first-run explainer one-shot (US-CC13)

    func testExplainerShowsOnAFreshInstall() {
        let appState = AppState(userDefaults: defaults)

        XCTAssertFalse(appState.hasSeenContinuousCircuitExplainer)
        XCTAssertTrue(appState.shouldShowContinuousCircuitExplainer, "an install that has never seen it should be shown it")
    }

    func testMarkingTheExplainerSeenGatesItOff() {
        let appState = AppState(userDefaults: defaults)

        appState.markContinuousCircuitExplainerSeen()

        XCTAssertTrue(appState.hasSeenContinuousCircuitExplainer)
        XCTAssertFalse(appState.shouldShowContinuousCircuitExplainer, "once seen it must not be shown again")
        XCTAssertTrue(defaults.bool(forKey: "AppState.hasSeenContinuousCircuitExplainer"), "the flag persists")
    }

    func testExplainerSeenFlagSurvivesRelaunch() {
        let original = AppState(userDefaults: defaults)
        original.markContinuousCircuitExplainerSeen()

        let reloaded = AppState(userDefaults: defaults)

        XCTAssertTrue(reloaded.hasSeenContinuousCircuitExplainer)
        XCTAssertFalse(reloaded.shouldShowContinuousCircuitExplainer, "the explainer never reappears on a later session")
    }

    // MARK: - Foundations-changed note one-shot (ADR-0006)

    /// An install that predates the change is already onboarded and has never seen the note.
    func testFoundationsNoteShowsToAnInstallThatPredatesTheChange() {
        defaults.set(true, forKey: "AppState.isOnboarded")

        let appState = AppState(userDefaults: defaults)

        XCTAssertFalse(appState.hasSeenFoundationsUpdateNote)
        XCTAssertTrue(appState.shouldShowFoundationsUpdateNote)
    }

    /// A brand-new install onboards on a build that already has the new foundations, so finishing
    /// onboarding retires the note for good: there is nothing to explain to someone who never knew the
    /// old ones.
    func testFoundationsNoteNeverReachesABrandNewInstall() {
        let appState = AppState(userDefaults: defaults)
        XCTAssertFalse(appState.isOnboarded)

        appState.isOnboarded = true

        XCTAssertTrue(appState.hasSeenFoundationsUpdateNote, "onboarding on this build retires the note")
        XCTAssertFalse(appState.shouldShowFoundationsUpdateNote)
        XCTAssertFalse(AppState(userDefaults: defaults).shouldShowFoundationsUpdateNote, "and it stays retired on relaunch")
    }

    /// Someone who deletes their account and onboards again is a new user for this purpose too.
    func testFoundationsNoteDoesNotReturnAfterAccountDeletionAndReOnboarding() {
        defaults.set(true, forKey: "AppState.isOnboarded")
        let appState = AppState(userDefaults: defaults)
        XCTAssertTrue(appState.shouldShowFoundationsUpdateNote)

        appState.isOnboarded = false
        appState.isOnboarded = true

        XCTAssertFalse(appState.shouldShowFoundationsUpdateNote)
    }

    func testMarkingTheFoundationsNoteSeenGatesItOffAndSurvivesRelaunch() {
        defaults.set(true, forKey: "AppState.isOnboarded")
        let original = AppState(userDefaults: defaults)

        original.markFoundationsUpdateNoteSeen()
        original.markFoundationsUpdateNoteSeen()

        XCTAssertFalse(original.shouldShowFoundationsUpdateNote, "once seen it must not be shown again")
        XCTAssertTrue(defaults.bool(forKey: "AppState.hasSeenFoundationsUpdateNote.trainingDays"), "the flag persists")
        let reloaded = AppState(userDefaults: defaults)
        XCTAssertFalse(reloaded.shouldShowFoundationsUpdateNote, "the note never reappears on a later session")
    }

    // MARK: - Strength-Phase graduation one-shot (US-SP06)

    func testAFreshInstallHasCelebratedNoGraduation() {
        let appState = AppState(userDefaults: defaults)

        XCTAssertEqual(appState.lastCelebratedPhase, .discipline, "an install starts having celebrated nothing")
        XCTAssertFalse(appState.hasCelebratedStrengthGraduation, "a fresh install has not seen the graduation reveal")
    }

    func testMarkingTheGraduationCelebratedGatesItOff() {
        let appState = AppState(userDefaults: defaults)

        appState.markStrengthGraduationCelebrated()

        XCTAssertEqual(appState.lastCelebratedPhase, .strength)
        XCTAssertTrue(appState.hasCelebratedStrengthGraduation, "once celebrated it must never be shown again")
        XCTAssertEqual(
            defaults.string(forKey: "AppState.lastCelebratedPhase"), Phase.strength.rawValue,
            "the celebrated phase persists"
        )
    }

    func testGraduationCelebratedFlagSurvivesRelaunch() {
        let original = AppState(userDefaults: defaults)
        original.markStrengthGraduationCelebrated()

        let reloaded = AppState(userDefaults: defaults)

        XCTAssertEqual(reloaded.lastCelebratedPhase, .strength)
        XCTAssertTrue(reloaded.hasCelebratedStrengthGraduation, "the reveal never reappears on a later session")
    }

    /// The one-shot is a *ratchet*, not a live mirror of the earned phase: once the user has been
    /// congratulated, an earned phase that later dips back to `.discipline` (the rolling score can
    /// fall) must not re-arm the reveal. So marking it seen a second time is a persisted no-op and the
    /// flag never goes backwards on its own.
    func testCelebratedGraduationIsNeverReArmed() {
        let appState = AppState(userDefaults: defaults)
        appState.markStrengthGraduationCelebrated()
        appState.markStrengthGraduationCelebrated()

        XCTAssertTrue(appState.hasCelebratedStrengthGraduation)

        let reloaded = AppState(userDefaults: defaults)
        XCTAssertTrue(reloaded.hasCelebratedStrengthGraduation, "a relaunch never resurrects an already-seen reveal")
    }

    // MARK: - Coach data disclosure versioning (US-AC04)

    func testCoachDisclosureShowsOnAFreshInstall() {
        let appState = AppState(userDefaults: defaults)

        XCTAssertFalse(appState.hasAcknowledgedCoachDataSharing, "consent starts un-given")
        XCTAssertNil(appState.acknowledgedCoachDataSharingDisclosureVersion)
        XCTAssertTrue(appState.shouldShowCoachDataDisclosure, "an install that never acknowledged it must be shown the disclosure")
    }

    func testAcknowledgingTheCoachDisclosureGatesItOff() {
        let appState = AppState(userDefaults: defaults)

        appState.markCoachDataSharingAcknowledged()

        XCTAssertTrue(appState.hasAcknowledgedCoachDataSharing)
        XCTAssertFalse(appState.shouldShowCoachDataDisclosure, "once acknowledged it must not be shown again")
        XCTAssertEqual(
            defaults.integer(forKey: "AppState.hasAcknowledgedCoachDataSharing"),
            AppState.coachDataSharingDisclosureVersion,
            "the acknowledged contract version persists"
        )
    }

    func testCoachDisclosureAcknowledgementPersistsWhenVersionIsUnchanged() {
        let original = AppState(userDefaults: defaults)
        original.markCoachDataSharingAcknowledged()

        let reloaded = AppState(userDefaults: defaults)

        XCTAssertEqual(
            reloaded.acknowledgedCoachDataSharingDisclosureVersion,
            AppState.coachDataSharingDisclosureVersion
        )
        XCTAssertTrue(reloaded.hasAcknowledgedCoachDataSharing)
        XCTAssertFalse(reloaded.shouldShowCoachDataDisclosure)
    }

    func testCoachDisclosureVersionMismatchRequiresAcknowledgementAgain() {
        defaults.set(
            AppState.coachDataSharingDisclosureVersion - 1,
            forKey: "AppState.hasAcknowledgedCoachDataSharing"
        )

        let appState = AppState(userDefaults: defaults)

        XCTAssertFalse(appState.hasAcknowledgedCoachDataSharing)
        XCTAssertTrue(appState.shouldShowCoachDataDisclosure)
    }

    func testLegacyUnversionedCoachDisclosureRequiresAcknowledgementAgain() {
        defaults.set(true, forKey: "AppState.hasAcknowledgedCoachDataSharing")

        let appState = AppState(userDefaults: defaults)

        XCTAssertFalse(appState.hasAcknowledgedCoachDataSharing)
        XCTAssertTrue(appState.shouldShowCoachDataDisclosure)
    }

    /// The coach disclosure and the telemetry opt-out are independent: acknowledging one must not touch
    /// the other. This pins the "separate from, and does not weaken, the telemetry opt-out" requirement.
    func testCoachDisclosureIsIndependentOfTheTelemetryOptOut() {
        let appState = AppState(userDefaults: defaults)
        XCTAssertTrue(appState.analyticsEnabled, "telemetry starts on")

        appState.markCoachDataSharingAcknowledged()
        XCTAssertTrue(appState.analyticsEnabled, "acknowledging the coach disclosure must not change the telemetry flag")

        appState.analyticsEnabled = false
        XCTAssertTrue(appState.hasAcknowledgedCoachDataSharing, "turning telemetry off must not touch coach consent")
    }

    // MARK: - The retired Cloudflare Coach route (M4)

    /// The Coach no longer runs through the Cloudflare Worker (ADR-0017): what that route kept on the
    /// device - its provider pseudonym and the App Attest key references - is removed at launch, and the
    /// provider's abuse-monitoring id is derived on the server from the account instead.
    func testTheRetiredCoachRouteLeavesNothingOnTheDevice() {
        defaults.set("coach-00000000-0000-4000-8000-000000000000", forKey: "AppState.coachSafetyIdentifier")
        defaults.set("key-reference", forKey: "coachProductionAppAttestKeyV1")
        defaults.set("key-reference", forKey: "coachStagingAppAttestKeyV2")

        _ = AppState(userDefaults: defaults)

        XCTAssertNil(defaults.object(forKey: "AppState.coachSafetyIdentifier"))
        XCTAssertNil(defaults.object(forKey: "coachProductionAppAttestKeyV1"))
        XCTAssertNil(defaults.object(forKey: "coachStagingAppAttestKeyV2"))
    }

    // MARK: - The removed iCloud mirror (ADR-0023)

    /// Nothing reaches iCloud any more: what the old one-time import and the account deletion's iCloud
    /// step kept on the device is removed at launch.
    func testTheRemovedICloudMirrorLeavesNothingOnTheDevice() {
        defaults.set(3, forKey: "Sync.legacyImportAttempts")
        defaults.set(true, forKey: "Account.legacyICloudDeletionOwed")

        _ = AppState(userDefaults: defaults)

        XCTAssertNil(defaults.object(forKey: "Sync.legacyImportAttempts"))
        XCTAssertNil(defaults.object(forKey: "Account.legacyICloudDeletionOwed"))
    }

    /// An install that stopped mid-move while the move still waited for iCloud resumes at the same
    /// stage, now named `queuingUpload`: the persisted raw value is unchanged.
    func testAMoveStoppedWhileWaitingForICloudResumesAtQueuingUpload() {
        defaults.set("importingFromICloud", forKey: LegacyAccountMigrationStage.defaultsKey)

        let appState = AppState(userDefaults: defaults)

        XCTAssertEqual(appState.legacyMigrationStage, .queuingUpload)
    }

    /// The Coach agent's disclosure (US-CA07) is a new contract: an acknowledgement of the old one does
    /// not cover workout and injury history reaching the model provider.
    func testAnAcknowledgementOfTheOldCoachDisclosureDoesNotCoverTheAgent() {
        defaults.set(3, forKey: "AppState.hasAcknowledgedCoachDataSharing")
        let appState = AppState(userDefaults: defaults)
        XCTAssertEqual(AppState.coachDataSharingDisclosureVersion, 4)
        XCTAssertFalse(appState.hasAcknowledgedCoachDataSharing)
        appState.markCoachDataSharingAcknowledged()
        XCTAssertTrue(AppState(userDefaults: defaults).hasAcknowledgedCoachDataSharing)
    }

    // MARK: - Injury-flag revision (US-AC08)

    /// A safety filter has to reach the session already on the Ready screen, so a confirmed injury
    /// change bumps a revision the Ready tab re-loads on. Unlike the one-shots above it is deliberately
    /// transient: a relaunch regenerates the session anyway.
    func testConfirmingAnInjuryChangeBumpsTheRevision() {
        let appState = AppState(userDefaults: defaults)
        XCTAssertEqual(appState.injuryFlagsRevision, 0, "nothing has changed yet")

        appState.markInjuryFlagsChanged()
        XCTAssertEqual(appState.injuryFlagsRevision, 1)

        appState.markInjuryFlagsChanged()
        XCTAssertEqual(appState.injuryFlagsRevision, 2, "each confirmed change is its own refresh signal")

        let reloaded = AppState(userDefaults: defaults)
        XCTAssertEqual(reloaded.injuryFlagsRevision, 0, "it is a within-run signal, never persisted")
    }

    // MARK: - Anonymous install identity (US-T05)

    func testFirstLaunchMintsInstallIdentityAndStamps() {
        let launch = Self.date(2026, 8, 4, hour: 9)

        let appState = AppState(userDefaults: defaults, now: { launch }, calendar: Self.calendar)

        XCTAssertTrue(appState.isFirstLaunch)
        XCTAssertNotNil(UUID(uuidString: appState.installId), "the identifier is a UUIDv4")
        XCTAssertEqual(appState.firstLaunchAt, launch)
        XCTAssertEqual(appState.lastActiveAt, launch)
        XCTAssertNil(appState.previousActiveAt, "there is no launch before the first one")

        XCTAssertEqual(defaults.string(forKey: "AppState.installId"), appState.installId)
        XCTAssertEqual(defaults.object(forKey: "AppState.firstLaunchAt") as? Date, launch)
        XCTAssertEqual(defaults.object(forKey: "AppState.lastActiveAt") as? Date, launch)
        XCTAssertFalse(defaults.bool(forKey: "AppState.firstLaunchUnknown"))
    }

    func testRelaunchPreservesIdentityAndMovesOnlyLastActive() {
        let firstLaunch = Self.date(2026, 8, 4, hour: 9)
        let relaunch = Self.date(2026, 8, 11, hour: 18)

        let original = AppState(userDefaults: defaults, now: { firstLaunch }, calendar: Self.calendar)
        let reloaded = AppState(userDefaults: defaults, now: { relaunch }, calendar: Self.calendar)

        XCTAssertFalse(reloaded.isFirstLaunch)
        XCTAssertEqual(reloaded.installId, original.installId)
        XCTAssertEqual(reloaded.firstLaunchAt, firstLaunch)
        XCTAssertEqual(reloaded.lastActiveAt, relaunch)
        XCTAssertEqual(reloaded.previousActiveAt, firstLaunch, "the launch before this one is still readable")
        XCTAssertEqual(defaults.object(forKey: "AppState.lastActiveAt") as? Date, relaunch)
    }

    /// An install that already existed when this build shipped: it has no stored `installId`, but
    /// it is onboarded, so its first launch happened before anything recorded one. It gets an id
    /// without being counted as a new install, and no fabricated origin date.
    func testAPreExistingInstallMintsAnIdWithoutBecomingANewInstall() {
        defaults.set(true, forKey: "AppState.isOnboarded")
        let upgrade = Self.date(2026, 8, 4, hour: 9)

        let appState = AppState(userDefaults: defaults, now: { upgrade }, calendar: Self.calendar)

        XCTAssertFalse(appState.isFirstLaunch, "an upgrade is not an install")
        XCTAssertNotNil(UUID(uuidString: appState.installId))
        XCTAssertNil(appState.firstLaunchAt, "the true first launch is unrecoverable, not the upgrade date")
        XCTAssertNil(appState.installWeek)
        XCTAssertEqual(appState.lastActiveAt, upgrade)
        XCTAssertNil(defaults.object(forKey: "AppState.firstLaunchAt"))
        XCTAssertTrue(defaults.bool(forKey: "AppState.firstLaunchUnknown"))
    }

    /// The upgraded shape - an id with no origin - is exactly what the half-written-pair rule
    /// re-mints, so it only stays stable because the unknown is persisted as its own marker.
    func testAPreExistingInstallKeepsItsIdentityAcrossRelaunches() {
        defaults.set(true, forKey: "AppState.isOnboarded")
        let upgrade = Self.date(2026, 8, 4, hour: 9)
        let relaunch = Self.date(2026, 8, 11, hour: 18)

        let upgraded = AppState(userDefaults: defaults, now: { upgrade }, calendar: Self.calendar)
        let reloaded = AppState(userDefaults: defaults, now: { relaunch }, calendar: Self.calendar)

        XCTAssertEqual(reloaded.installId, upgraded.installId)
        XCTAssertFalse(reloaded.isFirstLaunch)
        XCTAssertNil(reloaded.firstLaunchAt, "an unknown origin is never backfilled by a later launch")
        XCTAssertEqual(reloaded.previousActiveAt, upgrade)
    }

    /// The reinstall leg of the PRD's validation test: an uninstall takes `UserDefaults` with it,
    /// which a wiped suite reproduces exactly. Nothing may survive it - a surviving identifier
    /// would mean it was persisted somewhere (the Keychain) that outlives the app.
    func testReinstallProducesANewIdentityAndANewFirstLaunch() {
        let firstInstall = Self.date(2026, 8, 4, hour: 9)
        let secondInstall = Self.date(2026, 9, 1, hour: 7)

        let original = AppState(userDefaults: defaults, now: { firstInstall }, calendar: Self.calendar)
        defaults.removePersistentDomain(forName: suiteName)
        let reinstalled = AppState(userDefaults: defaults, now: { secondInstall }, calendar: Self.calendar)

        XCTAssertTrue(reinstalled.isFirstLaunch)
        XCTAssertNotEqual(reinstalled.installId, original.installId)
        XCTAssertEqual(reinstalled.firstLaunchAt, secondInstall)
    }

    func testAHalfWrittenIdentityIsReMintedAsAWholePair() {
        defaults.set("orphaned-id", forKey: "AppState.installId")
        let launch = Self.date(2026, 8, 4, hour: 9)

        let appState = AppState(userDefaults: defaults, now: { launch }, calendar: Self.calendar)

        XCTAssertTrue(appState.isFirstLaunch)
        XCTAssertNotEqual(appState.installId, "orphaned-id")
        XCTAssertEqual(appState.firstLaunchAt, launch)
        XCTAssertFalse(defaults.bool(forKey: "AppState.firstLaunchUnknown"), "a stamped origin is not an unknown one")
    }

    /// The narrower rule: re-minting a missing identifier never throws away an origin that
    /// survived. A recorded origin is the week this install really began, so cohorting against it
    /// is right - only the id needs replacing.
    func testAMissingIdentifierIsReMintedWithoutDiscardingAStoredOrigin() {
        defaults.set(true, forKey: "AppState.isOnboarded")
        let origin = Self.date(2026, 7, 21, hour: 8)
        defaults.set(origin, forKey: "AppState.firstLaunchAt")
        defaults.set("", forKey: "AppState.installId")
        let launch = Self.date(2026, 8, 4, hour: 9)

        let appState = AppState(userDefaults: defaults, now: { launch }, calendar: Self.calendar)

        XCTAssertFalse(appState.installId.isEmpty)
        XCTAssertNotNil(UUID(uuidString: appState.installId))
        XCTAssertFalse(appState.isFirstLaunch, "an origin was already on disk, so this is not one")
        XCTAssertEqual(appState.firstLaunchAt, origin, "a known origin is kept, not downgraded to unknown")
        XCTAssertEqual(appState.installWeek, ConsistencyScore.startOfWeek(origin, Self.calendar))
        XCTAssertEqual(defaults.object(forKey: "AppState.firstLaunchAt") as? Date, origin)
        XCTAssertNil(
            defaults.object(forKey: "AppState.firstLaunchUnknown"),
            "the unknown marker records that no usable origin exists, and one does"
        )
    }

    func testInstallWeekIsTheCoarseWeekStartOfFirstLaunch() throws {
        // A Tuesday: the week start is behind it, so the precise install time is not recoverable.
        let launch = Self.date(2026, 8, 4, hour: 9)

        let appState = AppState(userDefaults: defaults, now: { launch }, calendar: Self.calendar)

        let installWeek = try XCTUnwrap(appState.installWeek)
        XCTAssertEqual(installWeek, ConsistencyScore.startOfWeek(launch, Self.calendar))
        XCTAssertLessThan(installWeek, launch)
    }

    /// `install_week` is grouped across users server-side, so it is bucketed in one pinned
    /// calendar rather than in whatever week the device happens to keep.
    func testInstallWeekUsesThePinnedCohortCalendarRatherThanDeviceSettings() throws {
        // Saturday evening in Pacific time, which is already Sunday in UTC.
        let launch = Self.pacificDate(2026, 8, 8, hour: 21)

        // No calendar argument: this is the production default.
        let appState = AppState(userDefaults: defaults, now: { launch })

        let installWeek = try XCTUnwrap(appState.installWeek)
        XCTAssertEqual(installWeek, ConsistencyScore.startOfWeek(launch, AppState.cohortCalendar))
        XCTAssertEqual(installWeek, Self.pacificDate(2026, 8, 2, hour: 0), "the Sunday that week began")
        XCTAssertNotEqual(
            installWeek,
            ConsistencyScore.startOfWeek(launch, Self.calendar),
            "a device-shaped calendar would bucket this install a week later"
        )
    }

    func testCohortCalendarIsPinnedRatherThanReadFromTheDevice() {
        XCTAssertEqual(AppState.cohortCalendar.identifier, .gregorian)
        XCTAssertEqual(AppState.cohortCalendar.firstWeekday, 1, "Sunday-start, the US convention")
        XCTAssertEqual(AppState.cohortCalendar.timeZone, TimeZone(identifier: "America/Los_Angeles"))
    }

    func testInstallWeekIsStableAcrossLaunchesLaterInTheSameWeek() {
        let firstLaunch = Self.date(2026, 8, 4, hour: 9)
        let laterSameWeek = Self.date(2026, 8, 7, hour: 22)

        let original = AppState(userDefaults: defaults, now: { firstLaunch }, calendar: Self.calendar)
        let reloaded = AppState(userDefaults: defaults, now: { laterSameWeek }, calendar: Self.calendar)

        XCTAssertEqual(reloaded.installWeek, original.installWeek)
    }

    func testInstallIdentifierIsNotDerivedFromTheDeviceOrVendor() {
        let appState = AppState(userDefaults: defaults, now: { Self.date(2026, 8, 4, hour: 9) }, calendar: Self.calendar)

        #if canImport(UIKit)
        XCTAssertNotEqual(appState.installId, UIDevice.current.identifierForVendor?.uuidString)
        #endif
        // Two installs on the same device differ, which no device-derived value could.
        defaults.removePersistentDomain(forName: suiteName)
        let other = AppState(userDefaults: defaults, now: { Self.date(2026, 8, 4, hour: 9) }, calendar: Self.calendar)
        XCTAssertNotEqual(other.installId, appState.installId)
    }

    func testAccountDeletionRotationPersistsAndTheLiveReaderSeesItImmediately() {
        let appState = AppState(userDefaults: defaults)
        let original = appState.installId
        let liveReader = appState.analyticsInstallId
        let replacement = "7F34EA03-1A2D-43CA-A3DD-C9087CB77D8A"

        appState.rotateAnalyticsInstallId(newInstallId: { replacement })

        XCTAssertNotEqual(appState.installId, original)
        XCTAssertEqual(appState.installId, replacement)
        XCTAssertEqual(liveReader(), replacement, "the already-built transport kept the pre-deletion identifier")
        XCTAssertEqual(defaults.string(forKey: "AppState.installId"), replacement)
        XCTAssertEqual(AppState(userDefaults: defaults).installId, replacement, "the rotation did not survive relaunch")
    }

    // MARK: - Opt-out consent flag (US-T06)

    /// The trap this flag is most likely to fall into: `bool(forKey:)` answers `false` for a key
    /// that was never written, so a naive read would ship every fresh install opted **out** while
    /// the code read as if it defaulted to on. Absence must resolve to the shipped default.
    func testAFreshInstallIsOptedIn() {
        XCTAssertNil(defaults.object(forKey: AppState.analyticsEnabledKey), "precondition: never written")

        XCTAssertTrue(AppState.isAnalyticsEnabled(in: defaults))
        XCTAssertTrue(AppState(userDefaults: defaults).analyticsEnabled)
    }

    func testTurningTelemetryOffPersistsAndSurvivesRelaunch() {
        let appState = AppState(userDefaults: defaults)
        appState.analyticsEnabled = false

        XCTAssertEqual(defaults.object(forKey: AppState.analyticsEnabledKey) as? Bool, false)
        XCTAssertFalse(AppState.isAnalyticsEnabled(in: defaults))
        XCTAssertFalse(AppState(userDefaults: defaults).analyticsEnabled, "the choice did not survive a relaunch")
    }

    func testTurningTelemetryBackOnPersistsToo() {
        let appState = AppState(userDefaults: defaults)
        appState.analyticsEnabled = false
        appState.analyticsEnabled = true

        XCTAssertTrue(AppState.isAnalyticsEnabled(in: defaults))
        XCTAssertTrue(AppState(userDefaults: defaults).analyticsEnabled)
    }

    func testConsentGenerationAdvancesOnEveryOptOutAndNeverOnReenable() {
        let appState = AppState(userDefaults: defaults)
        let provider = appState.analyticsConsentGenerationProvider
        XCTAssertEqual(provider(), 0)

        appState.analyticsEnabled = false
        XCTAssertEqual(provider(), 1)
        appState.analyticsEnabled = true
        XCTAssertEqual(provider(), 1, "re-enable must not make pre-opt-out work eligible again")
        appState.analyticsEnabled = false
        XCTAssertEqual(provider(), 2)

        XCTAssertEqual(
            AppState(userDefaults: defaults).analyticsConsentGenerationProvider(),
            2,
            "the invalidation generation must survive relaunch"
        )
    }

    func testConsentObserverRunsAfterTheGateAndGenerationArePersisted() {
        let appState = AppState(userDefaults: defaults)
        var observed: (enabled: Bool, generation: Int)?
        appState.observeAnalyticsConsentChanges {
            observed = (
                AppState.isAnalyticsEnabled(in: self.defaults),
                AppState.analyticsConsentGeneration(in: self.defaults)
            )
        }

        appState.analyticsEnabled = false

        XCTAssertEqual(observed?.enabled, false)
        XCTAssertEqual(observed?.generation, 1)
    }

    /// The XCUITest launch argument `-AppState.analyticsEnabled NO` lands in `UserDefaults`' argument
    /// domain as a **string**, not a `Bool`. That is the shape the out-of-process gate depends on, so
    /// it is asserted here rather than only exercised end to end: an `object(forKey:) as? Bool` read
    /// would miss it entirely and leave the app emitting under a test that believes it is silent.
    func testALaunchArgumentStringClosesTheGate() {
        for stringValue in ["NO", "0", "false"] {
            defaults.set(stringValue, forKey: AppState.analyticsEnabledKey)
            XCTAssertFalse(
                AppState.isAnalyticsEnabled(in: defaults),
                "\"\(stringValue)\" in the argument domain must read as opted out"
            )
            XCTAssertFalse(AppState(userDefaults: defaults).analyticsEnabled)
        }

        for stringValue in ["YES", "1", "true"] {
            defaults.set(stringValue, forKey: AppState.analyticsEnabledKey)
            XCTAssertTrue(
                AppState.isAnalyticsEnabled(in: defaults),
                "\"\(stringValue)\" in the argument domain must read as opted in"
            )
        }
    }

    /// The gate the transport actually holds reads `UserDefaults.standard` fresh on every call, so a
    /// change takes effect on the next event rather than the next launch. Asserted against `.standard`
    /// because that is the store production reads; the key is cleaned up either way.
    func testTheAnalyticsGateFollowsTheStandardStoreWithoutBeingRebuilt() {
        let standard = UserDefaults.standard
        restoreAfterTest(AppState.analyticsEnabledKey, in: standard)

        let gate = AppState.analyticsGate()

        standard.removeObject(forKey: AppState.analyticsEnabledKey)
        XCTAssertTrue(gate(), "an install that never answered is opted in")

        standard.set(false, forKey: AppState.analyticsEnabledKey)
        XCTAssertFalse(gate(), "the same closure did not see the change; the gate was captured, not re-read")

        standard.set(true, forKey: AppState.analyticsEnabledKey)
        XCTAssertTrue(gate())
    }

    /// The writer and the reader must be bound to the *same* store, not to two that agree today.
    ///
    /// This is the only configuration that can fail, and the reason nothing else here catches it:
    /// every other test drives one store on both sides. If the gate re-read `.standard` while an
    /// `AppState` persisted the flag somewhere else - an app-group suite for a widget, say - the
    /// Settings toggle would keep rendering and persisting correctly while the transport read a key
    /// nobody writes, resolved it as absent, answered the shipped default `true`, and emitted for a
    /// user who had opted out. So the gate is asked to disagree with `.standard` on purpose.
    func testTheGateFollowsTheStoreItsAppStateWrites() {
        let standard = UserDefaults.standard
        restoreAfterTest(AppState.analyticsEnabledKey, in: standard)

        let appState = AppState(userDefaults: defaults)
        let gate = appState.analyticsGate

        // The two stores are pinned to opposite answers, so following the wrong one is visible.
        standard.set(true, forKey: AppState.analyticsEnabledKey)
        appState.analyticsEnabled = false
        XCTAssertFalse(
            gate(),
            "the gate read a store this AppState does not write; an opted-out user would still emit"
        )

        standard.set(false, forKey: AppState.analyticsEnabledKey)
        appState.analyticsEnabled = true
        XCTAssertTrue(gate(), "the gate did not follow its own store back on")

        // And it is still re-read per call rather than captured, on whichever store it is bound to.
        defaults.set(false, forKey: AppState.analyticsEnabledKey)
        XCTAssertFalse(gate(), "the same closure did not see the change; the gate was captured")
    }

    /// The app-entry dedup store must follow the store `AppState` writes, not name `.standard`
    /// independently. If `RepTodayApp.init()` handed `AppEntryTelemetry.eventsForLaunch(...)` a
    /// hardcoded `.standard` while `AppState` persisted its identity in an app-group suite, the
    /// day-7 / day-30 emit-once flags would be stranded in a store the origin does not live in, and
    /// return events could re-fire or mis-window. So the accessor is asked to disagree with
    /// `.standard` on purpose.
    func testTheEntryDedupStoreFollowsTheStoreItsAppStateWrites() {
        let appState = AppState(userDefaults: defaults)
        XCTAssertTrue(
            appState.telemetryDefaults === defaults,
            "the dedup store did not follow the store AppState writes; a future .standard regression would strand the emit-once flags"
        )
    }

    /// The opt-out gates emission and nothing else. Turning it off must not clear the install
    /// identifier: that would put the install into the re-minted-identity state US-T07 has to decide
    /// about, which US-T06 is explicitly forbidden from reaching.
    func testTurningTelemetryOffLeavesTheInstallIdentityAlone() {
        let launch = Self.date(2026, 8, 4, hour: 9)
        let appState = AppState(userDefaults: defaults, now: { launch }, calendar: Self.calendar)
        let originalId = appState.installId

        appState.analyticsEnabled = false

        XCTAssertEqual(appState.installId, originalId)
        XCTAssertEqual(defaults.string(forKey: "AppState.installId"), originalId)
        XCTAssertEqual(appState.firstLaunchAt, launch)

        let relaunched = AppState(userDefaults: defaults, now: { launch }, calendar: Self.calendar)
        XCTAssertEqual(relaunched.installId, originalId, "opting out re-minted the identifier")
        XCTAssertFalse(relaunched.analyticsEnabled)
    }

    // MARK: - Helpers

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static func date(_ year: Int, _ month: Int, _ day: Int, hour: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private static func pacificDate(_ year: Int, _ month: Int, _ day: Int, hour: Int) -> Date {
        AppState.cohortCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
}
