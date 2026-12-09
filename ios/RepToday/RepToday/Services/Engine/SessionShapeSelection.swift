import Foundation

/// Pipeline Step 1 of the deterministic engine (US-C01): choose the structural shape of a
/// session purely from the minutes the user has.
///
/// This is the first and simplest step in the v5 section 2.4 pipeline - a total, pure
/// function of `requestedMinutes` alone (no profile, no history), so the same number of
/// minutes always yields the same shape. Later steps fill that shape with pillars,
/// patterns, and exercises.
///
/// The canonical `SessionShape` stored on a `Workout` has only two cases (`singleFocus` /
/// `blend`). The engine needs a finer distinction internally: a light blend and a full blend
/// (warm-up + strength block + cooldown, the full one with the longer bookends). The extended blend
/// for longer sessions was deleted with the 30-minute cap (ADR-0027). `SessionShapeTemplate` carries those internal buckets
/// while still mapping every one of them back to the stored `SessionShape`. It is an
/// engine-internal value type - never persisted - so it deliberately does not adopt the
/// `Codable`/raw-value persistence contract the domain enums in `Models/Enums.swift` do.

// MARK: - SessionShapeTemplate

enum SessionShapeTemplate: CaseIterable, Equatable {
    /// 5-10 min: a single strength training block (primal folded in), opened by the mobility warm-up.
    case singleFocus
    /// 11-20 min: warm-up + strength block + cooldown (US-M01 retired the mobility middle block).
    case blendLight
    /// 21-30 min: warm-up + strength block + cooldown (US-M01 retired the mobility middle block).
    case blendFull

    /// The canonical, persisted session shape this template resolves to on the `Workout`.
    var shape: SessionShape {
        switch self {
        case .singleFocus:
            return .singleFocus
        case .blendLight, .blendFull:
            return .blend
        }
    }

    /// The supported request range, in minutes - `SessionLength.range`, the one owner of session
    /// lengths (ADR-0027); `select` clamps to it so the mapping is total.
    static let supportedRange = SessionLength.range

    /// Selects the session template from the user's requested minutes (pipeline Step 1).
    ///
    /// The request is first clamped into `supportedRange`, then mapped so the boundaries (10, 20)
    /// land exactly:
    /// - `5-10` -> `.singleFocus` (the short single-focus band)
    /// - `11-20` -> `.blendLight` (the light blend)
    /// - `21-30` -> `.blendFull` (the full blend)
    ///
    /// The mapping is total and deterministic: the same number of minutes always yields the same
    /// shape, and values outside the supported range clamp to its nearest edge rather than trap.
    static func select(requestedMinutes: Int) -> SessionShapeTemplate {
        let minutes = min(max(requestedMinutes, supportedRange.lowerBound), supportedRange.upperBound)
        switch minutes {
        case ...10:
            return .singleFocus
        case 11...20:
            return .blendLight
        default:
            return .blendFull
        }
    }
}
