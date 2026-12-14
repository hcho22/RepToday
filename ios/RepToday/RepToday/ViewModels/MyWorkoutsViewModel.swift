import Foundation
import Observation

/// Backs the My workouts row on Today and the list it opens (US-OW01 to US-OW03): the saved workouts,
/// built or Coach-written, and whether this user may build, play or only play them.
@MainActor
@Observable
final class MyWorkoutsViewModel {

    /// Where Build or Edit leads.
    enum BuildStep: Identifiable {
        case editor(CustomWorkout, isNew: Bool)
        case premium

        var id: String {
            switch self {
            case .editor(let workout, _): return workout.id.uuidString
            case .premium: return "premium"
            }
        }
    }

    /// Saved workouts, newest first, with retired movements already replaced.
    private(set) var workouts: [CustomWorkout] = []
    private(set) var library: [Exercise] = []
    private(set) var user: User?
    private(set) var errorMessage: String?

    private let customWorkouts: any CustomWorkoutServiceProtocol
    private let exerciseService: any ExerciseServiceProtocol
    private let userService: any UserServiceProtocol
    private let subscriptionService: any SubscriptionServiceProtocol
    private let premiumSessionAuthority: PremiumSessionAuthority
    private let now: () -> Date

    init(
        customWorkouts: any CustomWorkoutServiceProtocol,
        exerciseService: any ExerciseServiceProtocol,
        userService: any UserServiceProtocol,
        subscriptionService: any SubscriptionServiceProtocol,
        premiumSessionAuthority: PremiumSessionAuthority,
        now: @escaping () -> Date = { Date() }
    ) {
        self.customWorkouts = customWorkouts
        self.exerciseService = exerciseService
        self.userService = userService
        self.subscriptionService = subscriptionService
        self.premiumSessionAuthority = premiumSessionAuthority
        self.now = now
    }

    convenience init(services: ServiceContainer, now: @escaping () -> Date = { Date() }) {
        self.init(
            customWorkouts: services.customWorkoutService,
            exerciseService: services.exerciseService,
            userService: services.userService,
            subscriptionService: services.subscriptionService,
            premiumSessionAuthority: services.premiumSessionAuthority,
            now: now
        )
    }

    /// Read from the shared Premium authority each time, so buying or losing Premium shows at once.
    var access: MyWorkoutsAccess {
        MyWorkoutsAccess(
            isPremium: premiumSessionAuthority.subscription.tier == .premium,
            offersPremium: AgePolicy.mayBeOfferedPremium(user?.age(asOf: now())),
            savedCount: workouts.count
        )
    }

    var trainer: Trainer? { user.flatMap { Trainer.effective(for: $0.profile) } }

    /// Injury areas the builder's movement list works around.
    var injuries: [String] { user?.profile.injuries ?? [] }

    func load() async {
        let token = premiumSessionAuthority.beginRead()
        do {
            premiumSessionAuthority.acceptSnapshot(try await subscriptionService.currentSubscriptionGrant(), token: token)
        } catch {
            premiumSessionAuthority.acceptReadFailure(token: token)
        }
        user = (try? await userService.currentUser()) ?? user
        library = (try? await exerciseService.exercises()) ?? library
        await reload()
    }

    /// Re-reads the saved workouts. A failed read keeps what is on screen and says so.
    private func reload() async {
        do {
            workouts = try await customWorkouts.workouts().map { $0.servingReplacements(library: library) }
            errorMessage = nil
        } catch {
            errorMessage = MyWorkoutsCopy.couldNotLoad
        }
    }

    // MARK: - Build and edit

    func build() -> BuildStep { buildStep(.editor(.blank(now: now()), isNew: true)) }

    func edit(_ workout: CustomWorkout) -> BuildStep { buildStep(.editor(workout, isNew: false)) }

    private func buildStep(_ editor: BuildStep) -> BuildStep {
        access.building == .allowed ? editor : .premium
    }

    /// Saves a built or edited workout on this phone, queued for the account, with no connection needed. A
    /// new one is accepted as it is saved; an edited one keeps its place in the list and what it has played.
    /// Membership is not asked again here, so Premium ending mid-edit never loses the work.
    func save(_ workout: CustomWorkout) async -> Bool {
        guard !workout.steps.isEmpty else { return false }
        var saved = workout
        let title = CustomWorkout.singleLineName(workout.title, limit: CustomWorkout.maxTitleLength)
        saved.title = title.isEmpty ? CustomWorkout.defaultTitle : title
        do {
            // A replay recorded while it was open in the editor, or synced from another device, is kept.
            if let stored = try await customWorkouts.workout(id: workout.id) { saved.playedAt = stored.playedAt }
            saved.acceptedAt = workout.acceptedAt ?? now()
            try await customWorkouts.save(saved)
        } catch {
            return false
        }
        await reload()
        return true
    }

    // MARK: - Play and delete

    /// What the player needs to play `workout`, or `nil` when the profile could not be read.
    func playback(of workout: CustomWorkout) -> CustomWorkoutPlayback? {
        CustomWorkoutPlayback(workout: workout, library: library, user: user, now: now())
    }

    func delete(_ workout: CustomWorkout) async {
        do {
            try await customWorkouts.delete(id: workout.id)
        } catch {
            errorMessage = MyWorkoutsCopy.couldNotDelete
            return
        }
        await reload()
    }
}

/// My workouts' copy, one source for the row, the list, the builder and the tests that pin it.
enum MyWorkoutsCopy {
    static let title = "My workouts"
    static let rowHint = "Opens the workouts you saved"
    static let build = "Build a workout"
    static let effect = "They count as showing up. Your daily sessions and ladders stay as they are."
    static let emptyTitle = "Build your own"
    static let emptyBody = "Pick movements from the app's list or type your own, then play it hands-free whenever you like."
    static let coachWritten = "Written by the Coach"
    static let lapsed = "Your saved workouts stay yours to play. Building and editing come with Premium."
    static let play = "Play"
    static let edit = "Edit"
    static let delete = "Delete workout"
    static func deleteConfirm(_ title: String) -> String { "Delete \(title)?" }
    static let cancel = "Cancel"
    static let couldNotLoad = "We couldn't read your saved workouts just now. Please try again."
    static let couldNotDelete = "That workout couldn't be deleted just now. Please try again."

    static let newTitle = "New workout"
    static let editTitle = "Edit workout"
    static let nameLabel = "Name"
    static let addMovement = "Add a movement"
    static let typeMove = "Type a move"
    static let save = "Save workout"
    static let couldNotSave = "That didn't save. Please try again."
    static let full = "That's 12 steps, the most a workout holds."
    static let discardTitle = "Discard your changes?"
    static let discard = "Discard"
    static let keepEditing = "Keep editing"
    static let listLeavesOut = "Movements that don't suit your injury areas, or that can't share a workout with a step you already have, are left out."
    static let typedFooter = "It shows as text, with no picture."

    /// "3 steps · about 12 min"
    static func summary(of workout: CustomWorkout) -> String {
        "\(CountWording.phrase(workout.steps.count, singular: "step", plural: "steps")) · about \(workout.estimatedMinutes) min"
    }
}
