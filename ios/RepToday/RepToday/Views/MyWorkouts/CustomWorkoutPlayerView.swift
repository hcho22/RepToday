import SwiftUI

/// An accepted Custom Workout, ready for the hands-free player.
struct CustomWorkoutPlayback: Identifiable {
    let workout: CustomWorkout
    let playable: Workout
    let library: [Exercise]
    let user: User
    var id: UUID { playable.id }

    /// `nil` unless the workout was accepted (FR-11) and the profile could be read.
    init?(workout: CustomWorkout, library: [Exercise], user: User?, now: Date) {
        guard workout.isAccepted, let user else { return nil }
        self.workout = workout
        self.playable = workout.playableWorkout(library: library, now: now)
        self.library = library
        self.user = user
    }

    /// Records a finished replay as an Outside Activity, never a session.
    func completionRecorder(services: ServiceContainer) -> any SessionCompletionServiceProtocol {
        CustomWorkoutCompletionRecorder(
            workout: workout,
            library: library,
            outsideActivityService: services.outsideActivityService,
            customWorkouts: services.customWorkoutService
        )
    }
}

/// Plays a Custom Workout in the hands-free player, from the Coach or from My workouts.
struct CustomWorkoutPlayerView: View {
    let playback: CustomWorkoutPlayback
    let services: ServiceContainer
    /// Whether it was played to the end.
    let onFinish: (Bool) -> Void

    var body: some View {
        ActiveSessionView(
            workout: playback.playable,
            user: playback.user,
            completionService: playback.completionRecorder(services: services),
            userService: services.userService,
            onFinish: onFinish
        )
    }
}
