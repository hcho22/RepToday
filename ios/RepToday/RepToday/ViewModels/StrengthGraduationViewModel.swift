import Foundation
import Observation

/// Decides whether the one-time Strength-Phase graduation reveal (US-SP06) should fire on this app
/// open - the "just crossed into `.strength`" detector behind the reveal `RootView` hosts.
///
/// The acceptance criterion is "on the first app open after `PhaseEvaluator` transitions the user to
/// `.strength`." Session completion normally persists that transition. This app-open path also
/// reconciles a still-Discipline persisted user against their full history when that history currently
/// qualifies, covering users who reached the threshold before production persistence was wired.
/// `RootView` combines the resulting persisted phase with `AppState.lastCelebratedPhase` so the reveal
/// fires once and never again.
///
/// Reconciliation is an idempotent ratchet: it writes the phase only on `.discipline -> .strength`, never
/// downgrades, and skips the evaluator once Strength is current.
///
/// Before it, a user record saved under the earlier weekly goal of 3 is saved again under the current one
/// (ADR-0037), with its score recounted, so the copy on the account moves too; that is the one write a
/// Strength user can still get here. The phase decision does not wait on that save: the record already
/// reads the new goal when it is decoded.
@Observable
@MainActor
final class StrengthGraduationViewModel {

    /// Whether the user has *earned* the Strength Phase as of the last `evaluate()` - the signal
    /// `RootView` gates the reveal on (together with the persisted one-shot flag). `false` before the
    /// first evaluation, when there is no user, or when the library read the evaluator needs fails.
    private(set) var earnedStrength = false

    /// The evaluated user's self-reported fitness level, which decides what the reveal says the earned
    /// phase opens up (ADR-0007). `nil` before the first evaluation or when there is no user.
    private(set) var fitnessLevel: FitnessLevel?

    private let userService: any UserServiceProtocol
    private let workoutLogService: any WorkoutLogServiceProtocol
    private let phaseService: any PhaseServiceProtocol
    /// Recounts a moved weekly goal's score; without it the record is left for the next session to save.
    private let consistencyService: (any ConsistencyServiceProtocol)?

    init(
        userService: any UserServiceProtocol,
        workoutLogService: any WorkoutLogServiceProtocol,
        phaseService: any PhaseServiceProtocol,
        consistencyService: (any ConsistencyServiceProtocol)? = nil
    ) {
        self.userService = userService
        self.workoutLogService = workoutLogService
        self.phaseService = phaseService
        self.consistencyService = consistencyService
    }

    /// Convenience initializer wiring the services this needs straight off the container, so the
    /// one call site (`RootView`) does not have to name them individually.
    convenience init(services: ServiceContainer) {
        self.init(
            userService: services.userService,
            workoutLogService: services.workoutLogService,
            phaseService: services.phaseService,
            consistencyService: services.consistencyService
        )
    }

    /// Reconcile the earned phase over the user's full history and record whether the persisted result
    /// is `.strength`.
    ///
    /// Best-effort throughout: a missing user or a failed read/write leaves `earnedStrength` false, so
    /// the reveal never fires before the durable transition exists. It reads the *full* history (like
    /// the Progress tab) because the earn signals span ~8 weeks. A user already persisted at Strength
    /// skips the evaluation and the phase write, preserving the earned milestone; only a record still owed
    /// the weekly-goal move reads the logs and saves first.
    func evaluate() async {
        guard var user = try? await userService.currentUser() else {
            earnedStrength = false
            return
        }
        fitnessLevel = user.profile.fitnessLevel
        var logs: [WorkoutLog]?

        // Best-effort, like the rest of this path: a failed read or save leaves the record to move on the next
        // open or the next completed session, and it already reads the new goal in the meantime. A failed log
        // read moves nothing, so a score is never recounted over a history that did not load.
        if user.consistency.needsWeeklyGoalMove, let consistencyService,
           let history = try? await workoutLogService.workoutLogs(from: nil, to: nil) {
            logs = history
            // The save lands on a fresh read and changes only `consistency`: this runs beside the launch sync,
            // and saving the record read above would overwrite (and re-upload as newer) a profile pulled since.
            if let recounted = try? await consistencyService.consistency(for: history, weeklyGoal: user.consistency.weeklyGoal),
               let fresh = try? await userService.currentUser(), fresh.id == user.id {
                var moved = fresh
                moved.consistency = recounted
                if (try? await userService.save(moved)) != nil {
                    user = moved
                }
            }
        }

        guard user.phase == .discipline else {
            earnedStrength = true
            return
        }

        let history: [WorkoutLog]
        if let logs {
            history = logs
        } else {
            history = (try? await workoutLogService.workoutLogs(from: nil, to: nil)) ?? []
        }
        let earned = (try? await phaseService.phase(for: user, recentLogs: history)) ?? .discipline
        guard earned == .strength else {
            earnedStrength = false
            return
        }

        do {
            let persisted = try await userService.advancePhase(to: earned, for: user.id)
            earnedStrength = persisted?.phase == .strength
        } catch {
            earnedStrength = false
        }
    }
}
