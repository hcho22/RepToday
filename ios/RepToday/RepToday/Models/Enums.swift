import Foundation

/// The canonical domain vocabulary shared by every model, the engine, persistence,
/// and the views (US-A02).
///
/// Every enum here is backed by a stable `String` raw value. Those raw values are a
/// persistence contract: they are written into CoreData (as JSON-encoded `Data`) and
/// synced to the user's account, so **renaming a case's raw value silently breaks already-stored
/// data**. The case *names* may be refactored freely; the raw *values* must not change.
/// `EnumsTests` pins every raw value for exactly this reason.
///
/// Conformances are uniform across the file:
/// - `Codable` so models round-trip through JSON / CoreData.
/// - `CaseIterable` so the UI and the engine can enumerate the full set.
/// - `Identifiable` (id == raw value) so SwiftUI `ForEach` can iterate cases directly.
/// - `Equatable`/`Hashable` come for free from a raw-value enum and the engine leans on
///   both (staleness maps keyed by `Pillar`/`MovementPattern`, set membership, etc.).

// MARK: - Pillar

/// The training pillars a session can draw from.
///
/// `strength` is the **primary** pillar of every session (single-focus, blend, cold-start,
/// and Return); `mobility` is **supporting** - the structural warm-up and the cooldown bookends only,
/// never a training block and never the lead (US-001..US-006). Since US-M01 the mobility *training*
/// block (Movement Practice) is retired: mobility is bookend-only, and its freed minutes went to
/// strength.
/// `primal` (bear crawl, crab walk, ground-to-standing) is retired as a training family (ADR-0014):
/// no session draws from it, and the case stays only so logs and paused sessions from before M1 decode.
enum Pillar: String, Codable, CaseIterable, Identifiable, Hashable {
    case strength
    case mobility
    case primal

    var id: String { rawValue }

    /// The pillars a session can draw from today, in display order. A surface presenting the user's
    /// training mix lists these and never the retired `primal` (ADR-0014).
    static let trainable: [Pillar] = [.strength, .mobility]
}

// MARK: - Phase

/// The two-phase journey. Computed by the `PhaseEvaluator`, never user-selectable.
///
/// Every user starts in `discipline` (consistency is the only goal) and earns
/// `strength` over time; once earned, the persisted phase never downgrades.
enum Phase: String, Codable, CaseIterable, Identifiable, Hashable {
    case discipline
    case strength

    var id: String { rawValue }
}

// MARK: - MovementPattern

/// The fundamental movement patterns the engine balances by staleness so the user
/// gets variety and never repeats yesterday's primary pattern.
enum MovementPattern: String, Codable, CaseIterable, Identifiable, Hashable {
    case push
    case squat
    case hinge
    case core
    case pull
    case mobility
    case locomotion

    var id: String { rawValue }
}

// MARK: - ExerciseCategory

/// The role an exercise plays inside an assembled session.
///
/// Distinct from `Pillar`: `warmup`/`cooldown` are session-structure roles, while
/// `strength`/`mobility`/`primal` mirror the training pillars.
enum ExerciseCategory: String, Codable, CaseIterable, Identifiable, Hashable {
    case strength
    case mobility
    case warmup
    case cooldown
    case primal

    var id: String { rawValue }
}

// MARK: - Equipment

/// Equipment an exercise requires beyond the body itself.
///
/// In the MVP every exercise carries `equipment == []` - the Zero-Equipment Floor
/// guarantees each session is completable with only a floor and a wall. These cases
/// exist for the Phase 2 equipment variants (Strength Phase) so the model and stored
/// data are forward-compatible; the engine still filters everything to bodyweight today.
enum Equipment: String, Codable, CaseIterable, Identifiable, Hashable {
    case pullUpBar = "pull_up_bar"
    case resistanceBand = "resistance_band"
    case dumbbells
    case kettlebell
    case bench

    var id: String { rawValue }
}

// MARK: - FitnessLevel

/// Self-reported fitness level from onboarding. Decides which movements the engine offers while the
/// user is in the Discipline Phase: beginner and intermediate users get staples only, advanced users
/// the whole catalog (`MovementAccess`, ADR-0007).
enum FitnessLevel: String, Codable, CaseIterable, Identifiable, Hashable {
    case beginner
    case intermediate
    case advanced

    var id: String { rawValue }

    /// Position on the beginner < intermediate < advanced scale.
    var rank: Int {
        switch self {
        case .beginner: return 0
        case .intermediate: return 1
        case .advanced: return 2
        }
    }
}

// MARK: - MovementAudience

/// Who a catalog movement is offered to while the user is still in the Discipline Phase (ADR-0007).
///
/// The raw value is the `Exercises.json` wire form. The first three are the **lowest** self-reported
/// `FitnessLevel` for which the movement is a *staple* (one most people already know by name):
/// `.beginner` movements go to every level, `.intermediate` to intermediate and advanced users, and
/// `.advanced` ones to advanced users only. `.version2` marks a movement withdrawn from the app for
/// every user until version 2 - it stays in the catalog file so it is recoverable, and is never offered,
/// whatever the level or earned phase. `.retired` marks a movement that left the program for good - its whole
/// training family (ADR-0014 retired the primal crawls for home and hotel rooms) or its ladder (ADR-0020
/// removed Wall, Incline and Knee Push-Up and both Nordic curls); it too stays in the file so old logs and
/// paused sessions still resolve, and is never offered. Earning the Strength Phase lifts the
/// level restriction entirely (see `MovementAccess`), but never a withdrawal.
enum MovementAudience: String, Codable, CaseIterable, Hashable {
    case beginner
    case intermediate
    case advanced
    case version2
    case retired

    /// The lowest fitness level this audience is a staple for, or `nil` for a withdrawn audience
    /// (`.version2`, `.retired`: nobody).
    var minimumLevel: FitnessLevel? {
        switch self {
        case .beginner: return .beginner
        case .intermediate: return .intermediate
        case .advanced: return .advanced
        case .version2, .retired: return nil
        }
    }
}

// MARK: - SessionShape

/// The structural shape the engine selects from requested minutes:
/// `singleFocus` for 5-10 min (one pillar, done well) and `blend` for 11-30 min
/// (multiple pillars, warm-up always, cooldown over 10 min). A `Workout` saved at 45 or 60 minutes
/// before the 30-minute cap (ADR-0027) carries `blend` and decodes unchanged.
enum SessionShape: String, Codable, CaseIterable, Identifiable, Hashable {
    case singleFocus = "single_focus"
    case blend

    var id: String { rawValue }
}

// MARK: - PerceivedDifficulty

/// Post-session feedback that feeds Adaptive Overload within one cycle:
/// `tooHard` eases the next target, `tooEasy` intensifies it.
enum PerceivedDifficulty: String, Codable, CaseIterable, Identifiable, Hashable {
    case tooEasy = "too_easy"
    case justRight = "just_right"
    case tooHard = "too_hard"

    var id: String { rawValue }
}

// MARK: - Sex

/// Biological sex captured in onboarding, used only to refine energy-expenditure
/// estimates (e.g. the HealthKit active-energy calculation). Never gates content.
enum Sex: String, Codable, CaseIterable, Identifiable, Hashable {
    case male
    case female
    case other

    var id: String { rawValue }
}

// MARK: - SubscriptionTier

/// Entitlement level. `free` is unlimited core workouts forever; `premium` unlocks
/// the depth layer (full analytics, later Strength Phase / AI). The core loop is
/// never gated behind `premium`.
enum SubscriptionTier: String, Codable, CaseIterable, Identifiable, Hashable {
    case free
    case premium

    var id: String { rawValue }
}

// MARK: - SubscriptionProvider

/// Who manages the subscription. The MVP bills exclusively through StoreKit 2, so
/// `apple` is the only provider; the enum exists so stored data stays forward-
/// compatible if another billing path is ever added.
enum SubscriptionProvider: String, Codable, CaseIterable, Identifiable, Hashable {
    case apple

    var id: String { rawValue }
}
