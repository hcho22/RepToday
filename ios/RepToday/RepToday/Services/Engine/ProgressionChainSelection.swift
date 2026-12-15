import Foundation

/// Pipeline Step 5 of the deterministic engine (US-C05): within each pattern Step 3 chose, pick
/// the *exact exercise* in the progression chain that matches the user's demonstrated ability, so
/// the session is always appropriately challenging - never repeating an exercise the user has
/// outgrown, never advancing them past a tier they have not yet cleared.
///
/// Steps 1-4 chose the session's shape, pillar(s), lead pattern, and the safe eligible pool; Step
/// 5 walks the user up the chains inside a pattern:
/// - **Current position** - the user's frontier in a chain is the highest-order tier they have
///   actually worked (read back from `recentLogs`); a user with no history in the chain enters at
///   its gentlest eligible tier the cold-start Start Seed band did not withhold (the chain entry,
///   `progressionOrder` 0, when nothing was withheld).
/// - **Advancement** - when the frontier tier is cleared over the user's whole history
///   (`RepGrammar.climb(on:in:level:)`: enough finished sessions, at any length, ADR-0033), the
///   *next* tier is offered instead (and only the next - advancement inside a chain the user is
///   already on is always exactly one step). Advancement is honored only when the next tier is
///   itself in the eligible pool, so a phase-gated or over-cap skill (e.g. the one-arm push-up) is
///   never offered to a user who cannot yet receive it.
/// - **Step down at the floor (ADR-0011)** - "too hard" (or a skip) on a tier already at the bottom
///   of its earned range cannot take the number lower, so the tier one rung down the chain is
///   offered instead - served at the bottom of the range by Step 6 (`stepDownDate(onto:library:recentLogs:level:)`) - and
///   the user climbs back only when a *later* session clears that lower tier's criteria again. A
///   session that steps a move back - a skip, or "too hard" on a move marked
///   "couldn't finish" (or on every move when none was marked) - never counts toward its advancement
///   (`WorkoutLog.countsTowardAdvancement(_:)`).
/// - **Variety** - across the chains available for a pattern, an exercise used in the last
///   `varietyWindow` sessions (the Session Policy lever, US-E03; `recentSessionWindow` = 3 when no
///   policy is passed) is avoided when a fresher alternative exists, so the user is not handed the same
///   movement every time. Variety never wins over having an exercise at all: if every candidate
///   was used recently, the best ability-matched pick is still returned.
///
/// ## Chains the Start Seed band withheld
///
/// Freshness has one blind spot, and it is the post-handoff difficulty cliff: a chain is "fresh"
/// both when the user has moved past it *and* when the engine never let them see it. Step 0's Start
/// Seed band (US-O02) does exactly the second thing - for the whole cold-start week it holds the
/// gentle chains of every banded pattern out of the pool, so they accrue no history at all. The
/// moment the band lifts, those untouched entry tiers are the only movements the variety window has
/// never seen, and novelty alone hands an advanced user a wall sit.
///
/// So Step 5 is told which movements were *withheld* rather than outgrown
/// (`ColdStartOverride.withheldByStartSeed`) and simply does not count them as new: they are skipped
/// when entering a chain with no history, and they do not win the freshness preference. Nothing is
/// filtered out and nothing is forced - when a withheld movement is all a chain (or a whole pattern)
/// has left, it is still selected.
///
/// That is what keeps this free of the precedence fights a difficulty *floor* would create with the
/// engine's ceilings, since **discipline overrides optimization** (US-E06) and the ceilings are all
/// discipline:
///
/// - **A Return** (`ReturnOverride.returnPool`, difficulty <= 2) leaves nothing in-band to prefer,
///   so the whole candidate set comes back into scope and the gentlest tier is served, exactly as
///   before the band existed. Same for an injury filter or any other narrowing of the pool.
/// - **A `tooHard` session** eases the band itself (`ColdStartOverride.startSeed`), so the tier the
///   Start Seed just stepped down to stops being withheld in the same move. Nothing re-raises it -
///   the floor `ColdStartHandoff` records at the handoff *is* that eased floor, and the retiring
///   session's own rating (which can only land after that handoff) is folded back into it - so the
///   de-escalation survives the retirement rather than being recomputed away by it.
/// - **A skipped movement** changes nothing here at all - skipping is the product's escape hatch,
///   not evidence about ability. It eases the seeded *volume*, never the tier.
///
/// The band is a fact about the user's own cold-start week, not a claim derived from the onboarding
/// self-report: it is the live seed while cold start runs, and afterwards exactly the floor recorded
/// on `User.ColdStart.bandFloorAtHandoff`. A user who never ran a banded cold start has no recorded
/// floor and withholds nothing.
///
/// Like the earlier steps this is a pure function of its inputs - the full `library` (so chains
/// can be reasoned about end-to-end), the eligible `pool` from Step 4, and `recentLogs` - with no
/// hidden clock or library lookup, so it stays deterministic and unit-testable, mirroring
/// `MovementPatternFocus` and `ExercisePoolFilter`.

// MARK: - ChainSelection

/// The outcome of resolving one chain (or one pattern) to a single exercise: the chosen movement,
/// which chain it belongs to, its tier, and whether the user advanced a tier this session.
struct ChainSelection: Equatable {
    /// The exercise to prescribe for this chain/pattern.
    let exercise: Exercise
    /// The chain the exercise belongs to (`progressionChainId`).
    let chainId: String
    /// The chosen exercise's `progressionOrder` within its chain.
    let order: Int
    /// `true` when the user cleared their frontier tier's criteria and was moved one step up the
    /// chain this session; `false` when they stayed on (or started at) their current tier.
    let didAdvance: Bool
}

// MARK: - ProgressionChainSelection

/// Selects the right progression-chain exercise for a pattern (pipeline Step 5).
enum ProgressionChainSelection {

    /// The default no-repeat variety window: an exercise worked in any of the last this-many
    /// sessions is avoided when a fresher candidate exists. This is the neutral value the Session
    /// Policy carries (`SessionPolicy.default.varietyWindow == 3`); callers pass a per-user window
    /// through `select(pattern:...)` (US-E03), and it stays the fallback when none is supplied.
    static let recentSessionWindow = 3

    // MARK: Per-chain selection

    /// Resolves a single chain to the exercise that matches the user's ability.
    ///
    /// `chain` is the full set of tiers for one progression chain (any order); `eligibleIds` are
    /// the ids Step 4 left prescribable, so reasoning happens over the whole chain but only an
    /// eligible tier is ever returned. Returns `nil` only when the chain has no eligible tier at
    /// all (the caller then drops the chain).
    ///
    /// - The user's **frontier** is the highest-order tier they have worked (non-skipped) in
    ///   `recentLogs`. With no worked tier, selection starts at the lowest eligible tier the Start
    ///   Seed band did not withhold (the entry, `progressionOrder` 0, when nothing was withheld).
    /// - When the most recent outcome on the rung the user is served - the frontier, clamped to what is
    ///   eligible - is a step back at the floor (`AdaptiveOverload.floorStepBackDate`), the tier below it
    ///   becomes the current tier, and the same check repeats on that tier for outcomes after the step
    ///   down (ADR-0011).
    /// - When the current tier is cleared over `history` (`RepGrammar.climb`; after the last step down,
    ///   if there was one) and its next tier exists, the desired tier is that next tier; otherwise it
    ///   is the current tier itself. With no step down the current tier is the frontier.
    /// - The desired tier is then clamped to what is eligible: the highest eligible tier no higher
    ///   than desired (so a gated/over-cap next tier collapses back to the frontier rather than
    ///   leaking through), or the lowest eligible tier if none sits at or below.
    ///
    /// `history` is the user's whole log history, `recentLogs` when the caller has no more than that. Only
    /// clearing reads it: where the user stands and whether they stepped down stay a question about recent
    /// sessions. The step down's date is also looked for in `history`, because an old clear of this rung
    /// lives there and, once the step down itself had left `recentLogs`, would send the user straight back
    /// up to the move they found too hard.
    ///
    /// `withheldByStartSeed` are the movements Step 0's Start Seed band held out of reach, so this
    /// user has never had the chance to work them - see the discussion on this file. It defaults to
    /// empty, which reproduces the plain chain-local behavior exactly.
    ///
    /// Withholding only ever *skips past* an entry tier, and only within what the pool already
    /// permits: when every eligible tier was withheld, the entry is the chain's gentlest eligible
    /// tier, never its hardest. That case means the pool - a Return cap, an injury filter, a
    /// difficulty cap - has deliberately held this chain low, and reaching for the top of what
    /// survived would invert the very restriction that produced it.
    ///
    /// - Note: The one-step-at-a-time invariant governs *advancement*, which is a claim about a
    ///   chain the user is already working. Entering a new chain is not advancement, so the entry
    ///   may legitimately sit above `progressionOrder` 0; it is bounded by the band and by the
    ///   eligible pool, and `didAdvance` stays `false` because nothing was cleared.
    static func selectInChain(
        _ chain: [Exercise],
        eligibleIds: Set<String>,
        recentLogs: [WorkoutLog],
        history: [WorkoutLog]? = nil,
        level: FitnessLevel,
        progressionRate: Double = AdaptiveOverload.neutralProgressionRate,
        withheldByStartSeed: Set<String> = []
    ) -> ChainSelection? {
        let history = history ?? recentLogs
        let sorted = chain.sorted { $0.progressionOrder < $1.progressionOrder }
        let eligible = sorted.filter { eligibleIds.contains($0.id) }
        guard let lowestEligible = eligible.first else { return nil }

        guard let frontier = frontierTier(in: sorted, recentLogs: recentLogs) else {
            // No history in this chain: enter at the gentlest eligible tier the band did not
            // withhold. The band withholds only tiers below its floor, so when it withheld every tier
            // the chain offers, the hardest of them is the one closest to the level the user trained
            // at - a whole ladder below the band (a Training Day serves every ladder of its group)
            // must not drop an advanced user to its entry rung after the handoff.
            let entry = eligible.first { !withheldByStartSeed.contains($0.id) } ?? eligible.last ?? lowestEligible
            return ChainSelection(
                exercise: entry,
                chainId: entry.progressionChainId,
                order: entry.progressionOrder,
                didAdvance: false
            )
        }

        // A step down starts from the rung the user is actually served - the frontier clamped to the
        // eligible set - so "too hard" at the floor still steps down when the frontier itself is a rung
        // they no longer get. With no step down, advancement is read from the frontier as before.
        let served = eligible.last { $0.progressionOrder <= frontier.progressionOrder } ?? lowestEligible
        let current = steppedDownTier(from: served, in: sorted, recentLogs: recentLogs, level: level)
        let onto = current.since == nil ? frontier : current.tier
        let desiredOrder = advancedOrder(
            from: onto,
            in: sorted,
            history: history,
            level: level,
            progressionRate: progressionRate,
            since: current.since ?? stepDownDate(onto: onto, library: sorted, recentLogs: history, level: level)
        )
        // Clamp the desired tier to the eligible set: greatest eligible order <= desired, else the
        // lowest eligible tier. Both are guaranteed to exist (eligible is non-empty).
        let chosen = eligible.last { $0.progressionOrder <= desiredOrder } ?? lowestEligible
        return ChainSelection(
            exercise: chosen,
            chainId: chosen.progressionChainId,
            order: chosen.progressionOrder,
            didAdvance: chosen.progressionOrder > frontier.progressionOrder
        )
    }

    // MARK: Per-pattern selection

    /// Selects the single exercise to prescribe for `pattern`, integrating every chain available
    /// for it and the `varietyWindow` no-repeat rule. The primary (best-ranked) result of
    /// `selectAll`; see that function for the ranking this delegates to.
    static func select(
        pattern: MovementPattern,
        library: [Exercise],
        pool: [Exercise],
        recentLogs: [WorkoutLog],
        level: FitnessLevel,
        varietyWindow: Int = recentSessionWindow,
        withheldByStartSeed: Set<String> = []
    ) -> ChainSelection? {
        selectAll(
            pattern: pattern,
            library: library,
            pool: pool,
            recentLogs: recentLogs,
            level: level,
            varietyWindow: varietyWindow,
            withheldByStartSeed: withheldByStartSeed
        ).first
    }

    /// Ranks **every** chain available for `pattern`, best first, in the same preference order
    /// `select` singles a winner out of - freshness, then the chain the user is actively
    /// progressing, then the gentler option, deterministically. `select` is exactly `.first` of
    /// this; every result after the first is an honest frontier of its own chain (`selectInChain`'s
    /// earned-progression and Start-Seed-band rules apply per chain).
    ///
    /// `library` is the full catalog (so each chain is reasoned about end-to-end); `pool` is the
    /// eligible pool from Step 4 (so only safe, level-appropriate tiers are prescribable). Each
    /// chain present for the pattern is resolved by `selectInChain`, one candidate per chain.
    /// Returns `[]` when the pattern has no eligible tier in any chain.
    ///
    /// `varietyWindow` is the Session Policy lever (US-E03) replacing the previously hardcoded
    /// no-repeat window; it defaults to `recentSessionWindow` so a caller that does not pass a
    /// policy keeps the pre-policy behavior exactly.
    ///
    /// Variety is a preference *among equals*, never a reason to go backwards. A movement the Start
    /// Seed band withheld was never on offer, so it is not novel - it is unseen. Those candidates
    /// are set aside *before* freshness is consulted, so novelty alone can never hand back a tier
    /// the band spent the whole cold-start week holding out of reach.
    ///
    /// Setting aside narrows the preference, it never cancels it. When *every* candidate was
    /// withheld - the pool has been capped beneath the band by a Return or an injury filter - the
    /// band is unreachable rather than violated, every candidate comes back into scope, and the
    /// variety window applies over them normally instead of silently switching itself off.
    ///
    /// `offered` are the moves a Ready Screen **Different workout** press already showed
    /// (`SessionVariation`). They sort behind the candidates that press has not shown - after the
    /// withheld key, so a press never reaches for a tier the Start Seed band held back, and ahead of the
    /// variety window, since the user has just asked for something else. Each candidate is still its own
    /// chain's honest frontier, so a press never serves a harder tier than the user has earned. Empty,
    /// the default, changes nothing.
    static func selectAll(
        pattern: MovementPattern,
        library: [Exercise],
        pool: [Exercise],
        recentLogs: [WorkoutLog],
        level: FitnessLevel,
        varietyWindow: Int = recentSessionWindow,
        withheldByStartSeed: Set<String> = [],
        offered: Set<String> = []
    ) -> [ChainSelection] {
        let eligibleIds = Set(pool.map(\.id))
        let chains = Dictionary(
            grouping: library.filter { $0.movementPattern == pattern },
            by: \.progressionChainId
        )

        let candidates = chains
            .sorted { $0.key < $1.key } // stable starting order before the real ordering below
            .compactMap { _, members in
                selectInChain(
                    members,
                    eligibleIds: eligibleIds,
                    recentLogs: recentLogs,
                    level: level,
                    withheldByStartSeed: withheldByStartSeed
                )
            }
        guard !candidates.isEmpty else { return [] }

        let recentlyUsed = recentlyUsedExerciseIds(recentLogs: recentLogs, window: varietyWindow)
        let lastWorked = lastWorkedByChain(recentLogs: recentLogs, library: library)

        // Every chain's candidate is ranked, not filtered out, so a caller reading past `.first` sees every
        // chain's frontier, not just the single winner `select` reads off the front. Both
        // "never on offer" and "not fresh" are preferences, expressed as leading sort keys rather than
        // pre-filters-with-fallback: a withheld or recently-used candidate sorts *behind* an in-band,
        // fresh one, but is never dropped, so a chain the user happens to be actively working (and is
        // therefore "not fresh") still has an honest shot at being ranked - just lower.
        // This reproduces `select`'s old filter-with-fallback exactly at `.first` (when a dimension
        // cannot differentiate - e.g. every candidate is equally withheld - sorting on it is a no-op,
        // the same as the old fallback-to-the-whole-scope behavior), while no longer silently discarding
        // every candidate that dimension would have filtered out.
        return candidates.sorted { lhs, rhs in
            let lhsWithheld = withheldByStartSeed.contains(lhs.exercise.id)
            let rhsWithheld = withheldByStartSeed.contains(rhs.exercise.id)
            if lhsWithheld != rhsWithheld { return !lhsWithheld }
            let lhsOffered = offered.contains(lhs.exercise.id)
            let rhsOffered = offered.contains(rhs.exercise.id)
            if lhsOffered != rhsOffered { return !lhsOffered }
            let lhsFresh = !recentlyUsed.contains(lhs.exercise.id)
            let rhsFresh = !recentlyUsed.contains(rhs.exercise.id)
            if lhsFresh != rhsFresh { return lhsFresh }
            // The chain the user worked most recently wins (keep them on their active chain).
            let lhsWorked = lastWorked[lhs.chainId]
            let rhsWorked = lastWorked[rhs.chainId]
            if lhsWorked != rhsWorked { return isMoreRecent(lhsWorked, than: rhsWorked) }
            // Then the gentler option: lower difficulty, then lower tier, then id for determinism.
            if lhs.exercise.difficulty != rhs.exercise.difficulty {
                return lhs.exercise.difficulty < rhs.exercise.difficulty
            }
            if lhs.order != rhs.order { return lhs.order < rhs.order }
            return lhs.exercise.id < rhs.exercise.id
        }
    }

    // MARK: Helpers

    /// The user's frontier in a chain: the highest-order tier worked (non-skipped) in `recentLogs`,
    /// or `nil` when the chain has no worked tier. A log of a removed movement counts as work on the rung
    /// that takes its place (`Exercise.placementIds`, ADR-0020), so a user who was on a removed rung stands
    /// on its replacement rather than re-entering the ladder.
    private static func frontierTier(
        in sorted: [Exercise],
        recentLogs: [WorkoutLog]
    ) -> Exercise? {
        let workedIds = workedExerciseIds(recentLogs: recentLogs)
        return sorted.last { $0.placementIds.contains(where: workedIds.contains) }
    }

    /// When `exercise` is the rung a step back at the floor moved the user down onto (the rung directly
    /// above it on its chain last ended in a step back at the floor, `AdaptiveOverload.floorStepBackDate`),
    /// the date of that step back, else `nil`. It is the date `selectInChain` steps down from, and Step 6
    /// serves the rung at the floor from it, climbing only on the sessions after it
    /// (`AdaptiveOverload.target(steppedDownSince:)`, ADR-0011), so an old clear of the easier rung
    /// cannot send the user straight back up to the move they just found too hard.
    static func stepDownDate(onto exercise: Exercise, library: [Exercise], recentLogs: [WorkoutLog], level: FitnessLevel) -> Date? {
        guard let above = library
            .filter({ $0.progressionChainId == exercise.progressionChainId })
            .filter({ $0.progressionOrder > exercise.progressionOrder })
            .min(by: { $0.progressionOrder < $1.progressionOrder })
        else { return nil }
        return AdaptiveOverload.floorStepBackDate(for: above, level: level, recentLogs: recentLogs)
    }

    /// The tier the user is currently on, starting from the rung they are `served`: while that tier's
    /// most recent outcome is a step back at the floor (`AdaptiveOverload.floorStepBackDate`) that came
    /// after any earlier step down, move one rung down the chain (ADR-0011). Returns the tier and the
    /// date of the last step down, so advancement back up is earned only by sessions after it. With no
    /// step down this is `served` and `nil`.
    private static func steppedDownTier(
        from served: Exercise,
        in sorted: [Exercise],
        recentLogs: [WorkoutLog],
        level: FitnessLevel
    ) -> (tier: Exercise, since: Date?) {
        var tier = served
        var since: Date?
        while let stepBack = AdaptiveOverload.floorStepBackDate(for: tier, level: level, recentLogs: recentLogs),
              since.map({ stepBack > $0 }) ?? true,
              let lower = sorted.last(where: { $0.progressionOrder < tier.progressionOrder }) {
            tier = lower
            since = stepBack
        }
        return (tier, since)
    }

    /// The tier the user should be offered from `frontier`: the next tier when the sessions after `since`
    /// clear the frontier and a next tier exists, otherwise the frontier's own order.
    private static func advancedOrder(
        from frontier: Exercise,
        in sorted: [Exercise],
        history: [WorkoutLog],
        level: FitnessLevel,
        progressionRate: Double,
        since: Date?
    ) -> Int {
        guard
            RepGrammar.climb(on: frontier, in: history, level: level, progressionRate: progressionRate, since: since).isCleared,
            let nextId = frontier.progressionId,
            let next = sorted.first(where: { $0.id == nextId })
        else {
            return frontier.progressionOrder
        }
        return next.progressionOrder
    }

    /// Ids the user has worked toward progression (US-TD02): a skipped station or a Practice Movement
    /// never sets a frontier, so practicing the next rung never puts the user on it.
    private static func workedExerciseIds(recentLogs: [WorkoutLog]) -> Set<String> {
        recentLogs.reduce(into: Set<String>()) { ids, log in
            for logged in log.exercises where logged.countsForProgression {
                ids.insert(logged.exerciseId)
            }
        }
    }

    /// Ids worked (non-skipped) in the most recent `window` sessions, used to avoid repeating an
    /// exercise for variety. The window is by distinct session recency, not by how many logs the
    /// caller happened to pass.
    private static func recentlyUsedExerciseIds(recentLogs: [WorkoutLog], window: Int) -> Set<String> {
        let recentSessions = recentLogs
            .sorted { $0.completedAt > $1.completedAt }
            .prefix(max(0, window))
        return recentSessions.reduce(into: Set<String>()) { ids, log in
            for logged in log.exercises where !logged.skipped {
                ids.insert(logged.exerciseId)
            }
        }
    }

    /// The most recent date each chain was worked (non-skipped), so per-pattern selection can keep
    /// the user on the chain they are actively progressing. A chain absent from the result was
    /// never worked.
    private static func lastWorkedByChain(
        recentLogs: [WorkoutLog],
        library: [Exercise]
    ) -> [String: Date] {
        // A removed movement's log counts toward the chain of the rung that took its place (ADR-0020).
        let chainByExerciseId = Dictionary(
            library.flatMap { exercise in exercise.placementIds.map { ($0, exercise.progressionChainId) } },
            uniquingKeysWith: { first, _ in first }
        )
        var lastWorked: [String: Date] = [:]
        for log in recentLogs {
            for logged in log.exercises where !logged.skipped {
                guard let chainId = chainByExerciseId[logged.exerciseId] else { continue }
                if let existing = lastWorked[chainId], existing >= log.completedAt { continue }
                lastWorked[chainId] = log.completedAt
            }
        }
        return lastWorked
    }

    /// Whether chain activity `a` is more recent than `b`, treating "never worked" (`nil`) as the
    /// least recent of all, so an actively-worked chain outranks an untouched one.
    private static func isMoreRecent(_ a: Date?, than b: Date?) -> Bool {
        switch (a, b) {
        case (nil, nil): return false
        case (nil, _): return false
        case (_, nil): return true
        case let (lhs?, rhs?): return lhs > rhs
        }
    }
}
