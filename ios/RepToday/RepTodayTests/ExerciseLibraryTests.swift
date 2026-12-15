import XCTest
@testable import RepToday

/// Validates the bundled exercise library `Resources/Exercises.json` (US-B01).
///
/// The library is hand-authored JSON, so these tests are its integrity gate: they decode
/// the real bundled file (not a fixture) and assert it matches the v5 section 5.1 structure
/// the engine depends on - the right movements per pattern/pillar, contiguous progression
/// chains whose `regressionId`/`progressionId` links all resolve, the Zero-Equipment Floor,
/// strength-phase gating, and the hold-vs-rep field contract.
///
/// The exercise *service* that loads and integrity-checks the library at startup arrives in
/// US-B02; until then these tests own the guarantee that the data on disk is well-formed.
final class ExerciseLibraryTests: XCTestCase {

    private var exercises: [Exercise] = []
    /// `id -> Exercise`, for resolving chain links and asserting uniqueness.
    private var byId: [String: Exercise] = [:]

    override func setUpWithError() throws {
        // Loaded from the app bundle (where the resource is bundled), located via a class
        // that lives in the app module.
        let bundle = Bundle(for: AppState.self)
        let url = try XCTUnwrap(
            bundle.url(forResource: "Exercises", withExtension: "json"),
            "Exercises.json is missing from the app bundle"
        )
        let data = try Data(contentsOf: url)
        exercises = try JSONDecoder().decode([Exercise].self, from: data)
        byId = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, $0) })
    }

    // MARK: - Library size and id uniqueness

    /// The exact count is pinned so an accidental add/drop is caught and has to be made
    /// deliberately. It grew from the original 42 when the Start Seed band (US-O02) needed harder
    /// Discipline-Phase tiers to rotate over - see `testAdvancedStartBandHasRoomToRotate` - to 83 when
    /// ADR-0020 added seven push and squat movements while retiring five it keeps for history, and to 85
    /// when ADR-0028 added the Pull Day stability ladder (Bird Dog, Scapula Push-Up).
    func testLibrarySizeIsAuthored() {
        XCTAssertEqual(exercises.count, 85, "expected the authored 85-movement library")
    }

    /// The shipping catalog loads through the service's integrity check with the Variation rules gone
    /// (ADR-0027): no movement needs them, and none is offered as a Variation.
    func testTheShippingCatalogLoadsWithTheVariationRulesGone() async throws {
        let loaded = try await MockExerciseService().exercises()
        XCTAssertFalse(loaded.isEmpty)
        let url = try XCTUnwrap(Bundle(for: AppState.self).url(forResource: "Exercises", withExtension: "json"))
        let entries = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        XCTAssertFalse(entries.isEmpty)
        let carriers = entries.filter { $0["variationOf"] != nil }.compactMap { $0["id"] as? String }
        XCTAssertEqual(carriers, [], "the catalog carries no Variation")
    }

    func testIdsAreUnique() {
        XCTAssertEqual(byId.count, exercises.count, "duplicate exercise id in the library")
    }

    // MARK: - Category / pillar coverage (v5 5.1)

    /// Every movement-pattern group from v5 5.1 is represented with the authored counts.
    func testMovementPatternCounts() {
        let counts = Dictionary(grouping: exercises, by: \.movementPattern).mapValues(\.count)
        XCTAssertEqual(counts[.push], 16, "push group, three retired by ADR-0020")
        XCTAssertEqual(counts[.squat], 10, "squat group")
        XCTAssertEqual(counts[.hinge], 8, "hinge group, two retired by ADR-0020")
        XCTAssertEqual(counts[.core], 10, "core group")
        XCTAssertEqual(counts[.pull], 8, "pull group: the row, posture and stability ladders (ADR-0028)")
        XCTAssertEqual(counts[.mobility], 26, "mobility group (warm-up + cooldown bookends)")
        XCTAssertEqual(counts[.locomotion], 7, "primal group, retired but kept in the file")
    }

    /// Strength and mobility carry the offered movements, and the retired primal pillar's movements stay
    /// in the file so logged history still resolves (ADR-0014), as do the strength movements ADR-0020 retired.
    func testPillarCoverage() {
        let counts = Dictionary(grouping: exercises, by: \.pillar).mapValues(\.count)
        XCTAssertEqual(counts[.strength], 52)
        XCTAssertEqual(counts[.mobility], 26)
        XCTAssertEqual(counts[.primal], 7)
    }

    /// `Pillar` and `ExerciseCategory` agree for the library: a strength-pillar movement is
    /// a `.strength` exercise, mobility is `.mobility`, primal is `.primal`.
    func testCategoryMatchesPillar() {
        for ex in exercises {
            switch ex.pillar {
            case .strength: XCTAssertEqual(ex.category, .strength, "\(ex.id) category")
            case .mobility: XCTAssertEqual(ex.category, .mobility, "\(ex.id) category")
            case .primal:   XCTAssertEqual(ex.category, .primal, "\(ex.id) category")
            }
        }
    }

    // MARK: - Withdrawn movements

    /// Every primal movement is retired with its pillar (ADR-0014), Wall, Incline and Knee Push-Up and
    /// both Nordic curls left their ladders (ADR-0020) and Side-to-Side Push-Up left its ladder (ADR-0021),
    /// each in its own retired chain so no live ladder links to one. Nothing else is retired, and nothing is
    /// held for version 2 since Prone Y-T-W Raises came back as the postural chain's top rung (ADR-0028).
    func testWithdrawnMovementsAreThePrimalPillarAndTheRemovedRungs() throws {
        let retired = Set(exercises.filter { $0.audience == .retired }.map(\.id))
        let removedRungs: Set<String> = ["push_wall", "push_incline", "push_knee", "hinge_nordic_assisted", "hinge_nordic", "push_side_to_side"]
        XCTAssertEqual(retired, Set(exercises.filter { $0.pillar == .primal }.map(\.id)).union(removedRungs))
        XCTAssertEqual(retired.count, 13)
        for id in removedRungs {
            let chain = try XCTUnwrap(byId[id]).progressionChainId
            XCTAssertTrue(exercises.filter { $0.progressionChainId == chain }.allSatisfy(MovementAccess.isWithdrawn),
                          "\(id) sits in a chain withdrawn whole")
        }
        XCTAssertEqual(exercises.filter { $0.audience == .version2 }.map(\.id), [])

        let postural = exercises.filter { $0.progressionChainId == "pull_postural" }
            .sorted { $0.progressionOrder < $1.progressionOrder }
        XCTAssertEqual(postural.map(\.id), ["pull_superman", "pull_reverse_snow_angel", "pull_ytw"])
        XCTAssertFalse(postural.contains(where: MovementAccess.isWithdrawn), "every postural rung is served again")
    }

    // MARK: - Zero-Equipment Floor

    func testEveryExerciseIsBodyweight() {
        for ex in exercises {
            XCTAssertEqual(ex.equipment, [], "\(ex.id) must be bodyweight (Zero-Equipment Floor)")
        }
    }

    // MARK: - Progression chains

    /// Each chain's `progressionOrder` is a contiguous 0..<n sequence, and every step's
    /// `regressionId`/`progressionId` points to its exact neighbour (nil at the ends).
    func testChainsAreContiguousAndLinked() {
        let chains = Dictionary(grouping: exercises, by: \.progressionChainId)

        for (chainId, members) in chains {
            let chain = members.sorted { $0.progressionOrder < $1.progressionOrder }

            // Contiguous 0,1,2,... with no gaps or duplicates.
            let orders = chain.map(\.progressionOrder)
            XCTAssertEqual(orders, Array(0..<chain.count), "chain \(chainId) orders not contiguous")

            for (index, ex) in chain.enumerated() {
                let expectedRegression = index == 0 ? nil : chain[index - 1].id
                let expectedProgression = index == chain.count - 1 ? nil : chain[index + 1].id
                XCTAssertEqual(ex.regressionId, expectedRegression, "\(ex.id) regressionId link")
                XCTAssertEqual(ex.progressionId, expectedProgression, "\(ex.id) progressionId link")
            }
        }
    }

    /// Difficulty never goes *down* as a chain progresses. Step 5 relies on this silently: its
    /// no-history entry rule scans a chain in `progressionOrder` and takes the first tier the Start
    /// Seed band did not withhold, which is only the gentlest surviving tier when the two orderings
    /// agree. A chain edit that inserted a tier out of difficulty order would quietly make that rule
    /// pick a harder-than-necessary entry with nothing else failing.
    func testChainDifficultyNeverDecreasesAlongTheChain() {
        let chains = Dictionary(grouping: exercises, by: \.progressionChainId)

        for (chainId, members) in chains {
            let chain = members.sorted { $0.progressionOrder < $1.progressionOrder }
            for (lower, higher) in zip(chain, chain.dropFirst()) {
                XCTAssertLessThanOrEqual(
                    lower.difficulty, higher.difficulty,
                    "chain \(chainId) drops from \(lower.id) (difficulty \(lower.difficulty)) to "
                        + "\(higher.id) (difficulty \(higher.difficulty)) as it progresses"
                )
            }
        }
    }

    /// No dangling references: every non-nil chain link resolves to a real exercise.
    func testChainLinksResolve() {
        for ex in exercises {
            if let regression = ex.regressionId {
                XCTAssertNotNil(byId[regression], "\(ex.id) regressionId '\(regression)' is orphaned")
            }
            if let progression = ex.progressionId {
                XCTAssertNotNil(byId[progression], "\(ex.id) progressionId '\(progression)' is orphaned")
            }
        }
    }

    /// Every offered strength movement sits in a real chain of offered rungs (one with room to regress or
    /// progress) - never a lone movement with no path up or down once the withdrawn rungs are set aside.
    func testOfferedStrengthMovementsHaveChainRoom() {
        let offered = exercises.filter { !MovementAccess.isWithdrawn($0) }
        let chainSizes = Dictionary(grouping: offered, by: \.progressionChainId).mapValues(\.count)
        for ex in offered where ex.pillar == .strength {
            XCTAssertGreaterThanOrEqual(chainSizes[ex.progressionChainId] ?? 0, 2,
                                        "\(ex.id) should belong to a multi-step progression chain")
        }
    }

    // MARK: - Phase gating

    /// The Strength-Phase-only skills are tagged `phase: strength`; everything else is
    /// `discipline`. Since US-SP02 each phase-gated chain carries **two** rungs - a mid-tier bridge
    /// (difficulty 4) and the summit (difficulty 5) - so a newly-Strength-Phase user climbs a ladder
    /// rather than jumping straight to the difficulty-5 skill. US-SP03 gave hinge its first earned
    /// ladder (Assisted Nordic Curl -> Nordic Curl), so all four foundations now carry one.
    func testStrengthPhaseSkillsAreTagged() {
        let gated = Set(exercises.filter { $0.phase == .strength }.map(\.id))
        XCTAssertEqual(gated, [
            "push_one_arm_assisted", "push_one_arm",
            "squat_pistol_assisted", "squat_pistol",
            "core_one_leg_l_sit", "core_l_sit",
            "hinge_nordic_assisted", "hinge_nordic",
        ])
    }

    /// Phase gates *skills*, not tiers, and since US-SP02 a gated chain is a real mid-to-summit ladder:
    /// every strength-phase skill sits at difficulty 4 (the mid-tier bridge) or 5 (the summit), and
    /// each of push/squat/core offers **both** so the phase-gated segment never jumps straight from
    /// difficulty 4 to 5. Every Discipline-Phase movement stays at difficulty <= 4 (reachable without
    /// earning the phase), and the reachable Discipline catalog is still a real 1-4 range so the Start
    /// Seed band (US-O02) has tiers to band against.
    func testPhaseMatchesDifficultyIntent() {
        for ex in exercises {
            XCTAssertTrue((1...5).contains(ex.difficulty), "\(ex.id) difficulty out of range")
            if ex.phase == .strength {
                XCTAssertTrue((4...5).contains(ex.difficulty),
                              "\(ex.id) gated skill should be a mid-tier bridge (4) or the summit (5)")
            } else {
                XCTAssertLessThanOrEqual(ex.difficulty, 4, "\(ex.id) discipline movement must stay reachable")
            }
        }
        let disciplineTiers = Set(exercises.filter { $0.phase == .discipline }.map(\.difficulty))
        XCTAssertEqual(disciplineTiers, [1, 2, 3, 4], "every non-summit tier must be reachable")

        // Each phase-gated chain is a two-rung ladder: exactly one difficulty-4 bridge below its
        // difficulty-5 summit, so US-SP02's "no direct 4->5 jump in the gated segment" holds per chain.
        let gatedByChain = Dictionary(grouping: exercises.filter { $0.phase == .strength }, by: \.progressionChainId)
        for (chainId, rungs) in gatedByChain {
            XCTAssertEqual(Set(rungs.map(\.difficulty)), [4, 5],
                           "gated chain \(chainId) must carry both a difficulty-4 bridge and a difficulty-5 summit")
        }
    }

    // MARK: - Start Seed band coverage (US-O02)

    /// The library's shape half of the Start Seed contract: within the band each fitness level's
    /// cold-start contract opens (`[startingDifficultyFloor, cappedMaxDifficulty]`), every banded
    /// movement pattern must offer at least **two progression chains**.
    ///
    /// Two chains, not two movements, is the number that matters: Step 5 resolves a pattern by
    /// picking one exercise *per chain* and then preferring a candidate the variety window has not
    /// seen, so a pattern with a single in-band chain hands the user the identical movement every
    /// session of the cold-start week however many tiers that one chain carries.
    ///
    /// The loop runs over `bandablePatterns` - every pattern the *catalog* offers - deliberately, not
    /// over the patterns the band happens to leave standing. Deriving the expectation from the banded
    /// subset would let a pattern with zero in-band movements drop out of the loop and pass, which is
    /// exactly the case that breaks the guarantee.
    func testAdvancedStartBandHasRoomToRotate() {
        typealias Contract = SessionPolicy.ColdStartContract

        for level in FitnessLevel.allCases {
            let floor = Contract.startingDifficultyFloor(for: level)
            let cap = Contract.cappedMaxDifficulty(for: level)

            for pattern in bandablePatterns {
                let banded = bandableCatalog.filter {
                    $0.movementPattern == pattern && (floor...cap).contains($0.difficulty)
                }
                let chains = Set(banded.map(\.progressionChainId))
                if knownSingleChainBands.contains("\(level)/\(pattern)") {
                    XCTAssertEqual(chains.count, 1, "\(level)/\(pattern) now has room to rotate; drop it from knownSingleChainBands")
                    continue
                }
                XCTAssertGreaterThanOrEqual(
                    chains.count, 2,
                    "\(level)'s [\(floor), \(cap)] band leaves the \(pattern) pattern only "
                        + "\(chains.count) chain(s), so the variety window has nothing to rotate over"
                )
            }
        }
    }

    /// The training catalog the Start Seed band applies to: offered Discipline-Phase strength movements
    /// (`ColdStartOverride` bands the training pillars; mobility is never floored, and a withdrawn
    /// movement is never served, so it can give the variety window nothing to rotate over).
    private var bandableCatalog: [Exercise] {
        exercises.filter {
            $0.phase == .discipline && $0.pillar == .strength && !MovementAccess.isWithdrawn($0)
        }
    }

    /// Bands the catalog cannot fill with two chains today, listed rather than skipped so a gap stays
    /// visible, and asserted so an entry has to go once the catalog closes it. None since Prone Y-T-W Raises
    /// (difficulty 3) came back on the postural pull chain (ADR-0028), which gave an advanced user's [3, 4]
    /// band a second pull chain beside the horizontal one.
    private let knownSingleChainBands: Set<String> = []

    /// Every movement pattern that catalog reaches. The band's guarantees are asserted over all of
    /// these, so a pattern the band empties fails rather than silently disappearing from the check.
    private var bandablePatterns: [MovementPattern] {
        MovementPattern.allCases.filter { pattern in
            bandableCatalog.contains { $0.movementPattern == pattern }
        }
    }

    /// The catalog must actually reach the patterns the engine bands, so the two gates below are
    /// never vacuously true.
    func testTheBandableCatalogCoversTheTrainingPatterns() {
        XCTAssertEqual(
            Set(bandablePatterns),
            [.push, .pull, .squat, .hinge, .core],
            "the Start Seed band's guarantees are only meaningful over the patterns it reaches"
        )
    }

    /// Every banded pattern spans at least two *tiers* inside a seeded band, so the band is a real
    /// range rather than a single difficulty wearing a `[floor, cap]` label. This is the gate the
    /// `SessionPolicy.ColdStartContract.startingDifficultyFloor` tuning rests on: set a level's floor
    /// to its own cap, or leave a pattern topping out at the floor, and this fails.
    ///
    /// Only the levels that actually band are checked - a beginner's floor is the neutral `1`, so
    /// `ColdStartOverride.startBandedPool` is a no-op for them and the whole catalog beneath the cap
    /// stays eligible.
    ///
    /// Like the gate above, this walks every pattern the catalog offers rather than the patterns the
    /// band leaves standing: a pattern the band empties has *one* tier's worth of coverage (none), and
    /// must fail here rather than exempt itself from the loop.
    func testEveryBandedPatternSpansTwoTiersInsideItsStartBand() {
        typealias Contract = SessionPolicy.ColdStartContract

        for level in FitnessLevel.allCases {
            let floor = Contract.startingDifficultyFloor(for: level)
            let cap = Contract.cappedMaxDifficulty(for: level)
            guard floor > Contract.neutralStartingDifficultyFloor else { continue }

            for pattern in bandablePatterns {
                let tiers = Set(
                    bandableCatalog
                        .filter { $0.movementPattern == pattern && (floor...cap).contains($0.difficulty) }
                        .map(\.difficulty)
                )
                XCTAssertGreaterThanOrEqual(
                    tiers.count, 2,
                    "\(level)'s [\(floor), \(cap)] band collapses the \(pattern) pattern to tier(s) "
                        + "\(tiers.sorted()), so the band is not a real range there"
                )
            }
        }
    }

    // MARK: - Hold vs rep contract

    /// Holds carry a duration and no rep count; rep-based movements carry reps and no
    /// duration. The engine's timing/overload steps rely on exactly one being present.
    func testHoldAndRepFieldsAreConsistent() {
        for ex in exercises {
            if ex.isHold {
                XCTAssertNotNil(ex.defaultDurationSeconds, "\(ex.id) hold needs defaultDurationSeconds")
                XCTAssertNil(ex.defaultReps, "\(ex.id) hold must not carry defaultReps")
            } else {
                XCTAssertNotNil(ex.defaultReps, "\(ex.id) rep-based needs defaultReps")
                XCTAssertNil(ex.defaultDurationSeconds, "\(ex.id) rep-based must not carry defaultDurationSeconds")
            }
        }
    }

    // MARK: - Per-movement realism

    /// Every movement is apartment-friendly with a positive MET and per-set time estimate,
    /// so HealthKit energy and the timing-fit step always have real numbers to work with.
    func testEveryExerciseHasRealisticMetadata() {
        for ex in exercises {
            XCTAssertTrue(ex.apartmentFriendly, "\(ex.id) must be apartment-friendly")
            XCTAssertGreaterThan(ex.metValue, 0, "\(ex.id) metValue must be positive")
            XCTAssertGreaterThan(ex.estimatedTimePerSetSeconds, 0, "\(ex.id) estimatedTimePerSetSeconds must be positive")
            XCTAssertFalse(ex.displayName.isEmpty, "\(ex.id) needs a display name")
            XCTAssertFalse(ex.advancementCriteria.isEmpty, "\(ex.id) needs advancement criteria")
        }
    }

    /// `isPerSide` and the human-readable `advancementCriteria` must agree about the same movement.
    ///
    /// The flag is what the timing model reads (a per-side hold's set costs twice its prescribed
    /// duration), while the criteria string is what the user reads, and the two are authored separately
    /// in the same JSON entry. Nothing at runtime cross-checks them, so a new movement whose criteria say
    /// "per side" while the flag is missing would be silently under-timed by half its work - this is the
    /// gate that makes that loud, in both directions.
    func testPerSideFlagMatchesTheAuthoredAdvancementCriteria() {
        // Every criteria string has to match one of the recognised authoring templates. Matching a
        // *closed* set of phrasings positively, rather than scanning an open string for a whitelist of
        // per-side phrases, is what makes an unfamiliar wording fail here instead of falling through to
        // "not per side" - which would silently under-time the movement by half, the exact failure this
        // gate exists to prevent. A criteria authored "3x8 clean reps per arm" (natural for the upper
        // body, and `push_one_arm` already exists) matches no template and fails loudly; the fix is then
        // a deliberate decision to extend the grammar and the flag together, not a silent default.
        // The training movements read the rep grammar's own copy (US-TD03, ADR-0033), "per side" after
        // the range - or after the count, "at your target", for a Fixed Target (ADR-0022); the stretches
        // and the retired primal movements keep their older authored shapes, with "per side" at the end.
        let grammar = #"^(?:a finished session at the top of your (?:rep|hold) range(?: per side)?|4 clean (?:sets|holds)(?: per side)? at your target)$"#
        let body = #"(?:\d+x\d+ (?:clean |slow )?reps|\d+x\d+ steps|\d+x\d+s hold"#
            + #"|\d+ reps|hold \d+s(?: comfortably)?|flow \d+ slow reps)"#
        let perSideMarker = #"(?: (?:per|each) (?:side|leg))"#
        let template = "^" + body + perSideMarker + "?$"

        for ex in exercises {
            let criteria = ex.advancementCriteria.lowercased()
            XCTAssertTrue(
                criteria.range(of: grammar, options: .regularExpression) != nil
                    || criteria.range(of: template, options: .regularExpression) != nil,
                "\(ex.id): advancementCriteria \"\(ex.advancementCriteria)\" matches no recognised "
                    + "authoring template. Extend the template *and* set isPerSide deliberately - "
                    + "leaving it unrecognised would price the movement as one-sided."
            )
            let saysPerSide = criteria.range(
                of: perSideMarker + "(?: |$)", options: .regularExpression
            ) != nil
            XCTAssertEqual(
                ex.sidesPerSet == 2, saysPerSide,
                "\(ex.id): isPerSide is \(ex.isPerSide == true) but its criteria read \"\(ex.advancementCriteria)\""
            )
        }
    }

    /// Every offered training movement states the one advancement rule the rep grammar applies (US-TD03,
    /// ADR-0033): a finished session at the top of the user's range, per side when the movement is per
    /// side. No movement carries a number of its own - the range depends on the user's level.
    func testTrainingMovementsStateTheRepGrammarAdvancementRule() {
        for ex in exercises where ex.pillar == .strength {
            let side = ex.isPerSide == true ? " per side" : ""
            // A Fixed Target clears on four clean sets at its target in one session (ADR-0022).
            let expected = ex.fixedTarget == nil
                ? "a finished session at the top of your \(ex.isHold ? "hold" : "rep") range\(side)"
                : "4 clean \(ex.isHold ? "holds" : "sets")\(side) at your target"
            XCTAssertEqual(ex.advancementCriteria, expected, ex.id)
        }
    }

    /// The template gate above is only as good as its laterality vocabulary, so this is the backstop: no
    /// criteria string may mention a limb or a side at all except inside a recognised per-side marker.
    /// "each hand", "per foot" and "per arm" are all caught here even though they are shapes the
    /// template deliberately does not know.
    func testNoCriteriaMentionsALimbOutsideARecognisedPerSideMarker() {
        let limbWord = #"\b(?:side|sides|leg|legs|arm|arms|hand|hands|foot|feet|limb|limbs)\b"#
        for ex in exercises {
            let criteria = ex.advancementCriteria.lowercased()
            guard criteria.range(of: limbWord, options: .regularExpression) != nil else { continue }
            XCTAssertTrue(
                ex.sidesPerSet == 2,
                "\(ex.id): \"\(ex.advancementCriteria)\" names a limb but isPerSide is not set - if the "
                    + "movement really is performed per side the flag has to say so, because the timing "
                    + "model reads the flag and not the prose"
            )
        }
    }

    /// A per-side hold's authored per-set estimate has to cover the hold on both sides, or the timing
    /// model's known per-second cost would imply a negative setup and get clamped - quietly pricing the
    /// set below the work it contains.
    func testPerSideHoldEstimatesCoverBothSides() throws {
        var checked = 0
        for ex in exercises where ex.isHold && ex.sidesPerSet == 2 {
            // Unwrapped, not defaulted: a per-side hold with no authored duration has nothing for the
            // estimate to cover, so the comparison below would hold trivially against zero and the
            // movement would sail through the very gate meant to catch it.
            let hold = try XCTUnwrap(
                ex.defaultDurationSeconds,
                "\(ex.id) is a hold but authors no defaultDurationSeconds"
            )
            XCTAssertGreaterThanOrEqual(
                ex.estimatedTimePerSetSeconds, hold * ex.sidesPerSet,
                "\(ex.id): a \(hold)s hold per side needs an estimate of at least \(hold * 2)s"
            )
            checked += 1
        }
        XCTAssertGreaterThan(checked, 0, "no per-side holds were checked - the gate is not running")
    }
}
