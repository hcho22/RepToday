import Foundation

/// How a held exercise's clip stays in the pose. The importer finds the frames for each clip
/// (`tools/import-exercise-clips.swift`), because every clip gets into its pose at its own pace.
enum ClipHold: Equatable {
    /// Plays into the pose, then plays frames `from..<to` again and again.
    case loop(from: Int, to: Int)
    /// Plays into the pose and stops on one frame, where the still part is too short to loop.
    case still(at: Int)
}

/// What of a clip plays: the whole movement again and again, or the way into a hold and then the hold.
enum ClipPlayback: Equatable {
    case whole
    case hold(ClipHold)
}

/// One clip as a card plays it.
struct TrainerClip: Equatable {
    let file: URL
    /// The clip's first frame, shown until the clip has a picture of its own.
    let poster: URL
    let playback: ClipPlayback
}

/// Answers "which clip shows this movement and Trainer", and `nil` where today's two pictures stay
/// (ADR-0039).
///
/// The files sit in the bundle's `ExerciseClips` folder, `<exercise id>-<male|female>.mp4` with a `.heic`
/// poster of the same name. `clips.json` beside them says which movements show another one's clip and where
/// each held clip holds its pose. Because the answer is read off the folder, a clip added later plays with no
/// Swift change.
struct ExerciseClipLibrary {
    private let folder: URL?
    private let files: Set<String>
    private let manifest: Manifest

    private struct Manifest: Decodable {
        var shownAs: [String: String] = [:]
        var holds: [String: Frames] = [:]

        struct Frames: Decodable {
            let from: Int?
            let to: Int?
            let stopAt: Int?

            var hold: ClipHold? {
                if let stopAt { return .still(at: stopAt) }
                guard let from, let to else { return nil }
                return .loop(from: from, to: to)
            }
        }
    }

    init(folder: URL?) {
        self.folder = folder
        files = Set(folder.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? [])
        manifest = folder
            .flatMap { try? Data(contentsOf: $0.appending(path: "clips.json")) }
            .flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) } ?? Manifest()
    }

    static let bundled = ExerciseClipLibrary(folder: Bundle.main.url(forResource: "ExerciseClips", withExtension: nil))

    /// - Parameter holdsPose: Whether the Trainer stays in the pose, as during a hold. A held clip with no
    ///   stored frames is no clip: repeating it would take the Trainer out of the pose mid-hold.
    func clip(exerciseId: String, trainer: Trainer, holdsPose: Bool) -> TrainerClip? {
        let name = "\(manifest.shownAs[exerciseId] ?? exerciseId)-\(trainer.rawValue)"
        guard let folder, files.contains("\(name).mp4"), files.contains("\(name).heic") else { return nil }
        var playback = ClipPlayback.whole
        if holdsPose {
            guard let hold = manifest.holds[name]?.hold else { return nil }
            playback = .hold(hold)
        }
        return TrainerClip(
            file: folder.appending(path: "\(name).mp4"), poster: folder.appending(path: "\(name).heic"), playback: playback
        )
    }
}
