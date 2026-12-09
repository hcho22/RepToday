import Foundation

/// A single movement in the bundled library (US-A03), mirroring v5 section 2.3.
///
/// Every exercise is bodyweight (`equipment == []`, the Zero-Equipment Floor). Each
/// strength/primal movement sits in a progression chain (`progressionChainId` +
/// `progressionOrder`) linked by `regressionId`/`progressionId`, so the engine can walk
/// a user up or down the chain. Movements are either holds (`isHold == true`, timed via
/// `defaultDurationSeconds`) or rep-based (`isHold == false`, via `defaultReps`).
struct Exercise: Codable, Equatable, Identifiable {
    /// Stable string id, e.g. `"push_standard"`. Matches the keys in `Exercises.json`.
    var id: String
    var displayName: String
    var pillar: Pillar
    var movementPattern: MovementPattern
    /// The strength `MovementPattern`(s) this movement's stretch complements, used by the day-matched
    /// bookend selection (ADR-0018): every warm-up and cooldown stretch complements the Training Day's
    /// group, and a stretch that does not is used only once the matching ones run out. Only the 26
    /// mobility movements carry it in `Exercises.json` (a mobility stretch that matches no pattern
    /// would carry `[]`); strength/primal movements omit the key, so it is optional with a `nil`
    /// default and an already-persisted `Exercise` (an active session written before it existed)
    /// decodes unchanged. Read it as "which strength pattern does this stretch relieve"; the mapping
    /// is captain-approved in the US-M02 follow-on PRD. An absent/empty value means this stretch only
    /// ever fills a bookend once the day's matching stretches run out.
    var complements: [MovementPattern]? = nil
    var category: ExerciseCategory
    /// Difficulty band 1...5, the tier's relative hardness. Who may *get* the movement is not derived
    /// from it (`audience` and `MovementAccess` own that); the cold-start and Return rails still read it.
    var difficulty: Int
    /// `.discipline` for launch movements; `.strength` for gated skills (L-sit, pistol
    /// squat, one-arm push-up) that only appear once the user has earned the Strength Phase.
    var phase: Phase
    /// Who is offered this movement while still in the Discipline Phase (ADR-0007): the lowest
    /// self-reported `FitnessLevel` for which it is a **staple** (`.beginner` = every level,
    /// `.intermediate` = intermediate and advanced, `.advanced` = advanced only), or `.version2` for a
    /// movement withdrawn from the app for everyone until version 2. Every movement in `Exercises.json`
    /// carries it (load-validated); it is optional with a `nil` default so an `Exercise` persisted
    /// before it existed (an active session snapshot) decodes unchanged, and a `nil` reads as a staple
    /// for everyone. Never read directly: `MovementAccess` is the one owner of "may this user get this
    /// movement", keyed on this plus the earned phase.
    var audience: MovementAudience? = nil
    /// Always `[]` in the MVP (Zero-Equipment Floor).
    var equipment: [Equipment]
    /// Holds are timed; everything else is rep-based.
    var isHold: Bool
    /// Starting reps when there is no logged capacity (rep-based movements).
    var defaultReps: Int?
    /// Starting hold duration when there is no logged capacity (holds).
    var defaultDurationSeconds: Int?
    /// Set when the prescribed per-set value is *per side* - a 20-second side plank is 20 seconds left
    /// plus 20 seconds right, and `advancementCriteria` says so in words ("3x30s hold per side").
    /// The timing model needs it explicitly for holds, whose per-second work cost is fixed at one second
    /// per prescribed second *per side*, so a per-side hold's set costs twice its prescribed duration
    /// plus the "Switch sides" beat between the legs.
    /// Read through `sidesPerSet` rather than directly; optional (absent means not per side) so an
    /// `Exercises.json` copy or an already-persisted active session written before it existed decodes
    /// unchanged.
    var isPerSide: Bool?
    /// The authored cost of one set *at this movement's own default* per-set value, and the anchor the
    /// timing-fit step calibrates against. It is not read directly: `SessionAssembly.workSecondsPerSet`
    /// splits it into a fixed per-set setup cost plus a per-unit rate and re-prices the set against the
    /// target Step 6 actually prescribed, so a grown or cold-start-seeded target is sized as the longer
    /// set it really is while a default-sized one reproduces this number exactly. That reproduction is
    /// then paced: since US-CC08 the same function scales the *rep* half by
    /// `SessionAssembly.workPaceGenerosityFactor`, so what a rep-based set actually costs the plan - and
    /// what the player's work window counts down - is the slower-end `round(estimate x 1.25)`, and this
    /// authored value is the typical-case time underneath it. A **hold** with prescribed seconds does not
    /// read it: it costs exactly the seconds the player runs (its legs and the "Switch sides" beat, no
    /// setup, ADR-0010), so this value prices a hold only when it carries no prescribed seconds.
    var estimatedTimePerSetSeconds: Int
    /// Metabolic equivalent, used to estimate active energy for HealthKit.
    var metValue: Double
    /// Groups a regression -> standard -> progression sequence.
    var progressionChainId: String
    /// Position within the chain; entry tier is 0.
    var progressionOrder: Int
    /// The easier movement one step down the chain, if any.
    var regressionId: String?
    /// The harder movement one step up the chain, if any.
    var progressionId: String?
    /// Human-readable rule for advancing, e.g. `"3x15 clean reps"`.
    var advancementCriteria: String
    /// True when the movement is doable in a small space with only a floor and wall.
    var apartmentFriendly: Bool
    /// The withdrawn movements this rung takes the place of on a user's progression (ADR-0020): a log of
    /// any of them places the user on this rung, as if they had worked it, so someone partway up a ladder
    /// when its bottom or top rungs were removed keeps their place instead of starting the ladder over.
    /// It moves only *where* the user stands - clearing this rung, its Earned Reps and a Foundation still
    /// read logs of this rung alone. Every id must be a withdrawn movement of the same pattern, and no
    /// movement is taken over twice (load-validated). `nil` for every other movement; optional so the
    /// catalog and an already-persisted `Exercise` decode unchanged.
    var replaces: [String]? = nil
    /// The movements this one never shares a session with: Supine Floor Row and Single-Arm Supine Floor
    /// Row, adjacent rungs of one ladder that are the same pull done two ways. The catalog says it, not
    /// the engine: no engine code names either movement, and every place that puts a movement into a
    /// session (the Builder's claim, the swap filter, the Coach's Custom Workout) reads this field. Every
    /// id must resolve and name this movement back (load-validated). `nil` for every other movement;
    /// optional so the catalog and an already-persisted `Exercise` decode unchanged. Read through
    /// `excludes(_:)`.
    var excludes: [String]? = nil
    /// One short coaching line the exercise card shows under the movement's name and target, such as the
    /// easier options for someone who cannot yet do the full movement. `nil` for most movements; optional
    /// so an already-persisted `Exercise` decodes unchanged.
    var cue: String? = nil
    /// The movement's **Fixed Target** (ADR-0022, `CONTEXT.md` "Fixed Target"): the one per-set number each
    /// fitness level is served, in place of Earned Reps. Never read directly: `RepGrammar.fixedTarget(for:
    /// level:)` owns it. `nil` for every other movement; optional so the catalog and an already-persisted
    /// `Exercise` decode unchanged. Load-validated: every level present, on the grid of fives, at or above the
    /// short-session floor, in the unit the movement counts in, on a strength rung.
    var fixedTarget: FixedTarget? = nil

    /// How many times a set's prescribed per-set value is actually performed: twice for an `isPerSide`
    /// movement, once otherwise (including when the flag is absent). Read by the timing model, which has
    /// to charge a "20 second" side plank for both sides.
    ///
    /// - Important: The timing model reads this for **holds only**, and deliberately so. A hold's
    ///   per-unit cost is known a priori (one second of work per prescribed second, per side), so the
    ///   sides have to be applied explicitly. A rep-based movement's cadence is instead *derived* from
    ///   its own authored `estimatedTimePerSetSeconds` against `defaultReps`, and that authored estimate
    ///   already covers every side the set is performed on - `push_archer` ("3x8 clean reps per side")
    ///   is authored at 5 reps in 50s with both sides included. Applying `sidesPerSet` in the rep branch
    ///   as well would therefore double-count the 17 per-side rep movements outright. The flag is not
    ///   inert there by oversight; it is already accounted for.
    ///   The other consumers are `AdaptiveOverload.clampPerSet`, where it divides the hold ceiling so
    ///   `maxHoldSeconds` means what it says on a per-side hold, and the player's own copy
    ///   (`ActiveSessionView.perSideSuffix`, reused by `ReadyView`), which appends " per side" to the
    ///   visual and VoiceOver targets so what the user is asked for cannot drift from what the engine
    ///   charges.
    var sidesPerSet: Int { isPerSide == true ? 2 : 1 }

    /// The logged movement ids that place a user on this rung: its own, then every removed movement it
    /// takes the place of (`replaces`, ADR-0020). Only "where does the user stand" reads it; what clears
    /// the rung reads this rung's own logs.
    var placementIds: [String] { [id] + (replaces ?? []) }

    /// Whether this movement and `other` may never share a session (`excludes`). Symmetric by load
    /// validation; read both ways so a hand-built library that names the pair once still holds it apart.
    func excludes(_ other: Exercise) -> Bool {
        excludes?.contains(other.id) == true || other.excludes?.contains(id) == true
    }

    /// Whether this movement may join a session that already holds `claimed`: it is not one of them and
    /// none of them excludes it.
    func canJoin<Claimed: Sequence>(_ claimed: Claimed) -> Bool where Claimed.Element == Exercise {
        !claimed.contains { $0.id == id || excludes($0) }
    }
}

// MARK: - FixedTarget

/// A per-level **Fixed Target** (ADR-0022): the per-set number a movement is served at for each fitness
/// level, set by the level alone. It never climbs, steps back or pads; a short session may still cut it and
/// a Return still eases it (`RepGrammar`, `AdaptiveOverload`). The catalog states the unit it counts in so
/// load validation can reject a target written in the wrong one.
struct FixedTarget: Codable, Equatable {
    /// What the numbers count, which must match how the movement is counted (`RepGrammar.Kind`).
    enum Unit: String, Codable {
        /// Seconds per hold (per side when the movement is per side).
        case seconds
        /// Reps counted across both sides at once.
        case reps
        /// Reps counted per side.
        case repsPerSide
    }

    var unit: Unit
    /// Optional in the type only so a target missing a level reaches load validation's named error rather
    /// than a decoding failure; a loaded catalog carries all three.
    var beginner: Int?
    var intermediate: Int?
    var advanced: Int?

    /// The number for `level`.
    func value(for level: FitnessLevel) -> Int? {
        switch level {
        case .beginner: return beginner
        case .intermediate: return intermediate
        case .advanced: return advanced
        }
    }
}
