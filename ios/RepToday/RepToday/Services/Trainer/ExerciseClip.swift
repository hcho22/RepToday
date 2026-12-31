import AVFoundation

/// One clip's compressed frames, read once. They are never decoded here: the display layer decodes each as
/// it shows it.
final class ExerciseClip: @unchecked Sendable {
    let samples: [CMSampleBuffer]
    /// When the last frame ends.
    let duration: CMTime

    private init(samples: [CMSampleBuffer], duration: CMTime) {
        self.samples = samples
        self.duration = duration
    }

    /// The last clip read, so the rest before a set and the set itself read the file once.
    @MainActor private static var last: (file: URL, clip: ExerciseClip)?

    @MainActor static func load(_ file: URL) async -> ExerciseClip? {
        if let last, last.file == file { return last.clip }
        let clip = await Task.detached(priority: .userInitiated) { await read(file) }.value
        last = clip.map { (file, $0) }
        return clip
    }

    private static func read(_ file: URL) async -> ExerciseClip? {
        let asset = AVURLAsset(url: file)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        var samples: [CMSampleBuffer] = []
        while let sample = output.copyNextSampleBuffer() {
            if sample.numSamples > 0 { samples.append(sample) }
        }
        guard reader.status == .completed, !samples.isEmpty else { return nil }
        let end = samples.map { $0.presentationTimeStamp + $0.duration }.max() ?? .zero
        return ExerciseClip(samples: samples, duration: end)
    }
}

/// The frames of a clip in the order a player sends them. Each loop sends the same frames again with later
/// times, so time only moves forward and a loop needs no seek.
struct ClipFeed {
    private let samples: [CMSampleBuffer]
    private let loop: Range<Int>?
    private let loopLength: CMTime
    private let end: Int
    private var next = 0
    private var offset = CMTime.zero

    /// `nil` when the clip cannot hold where it is asked to: a frame outside it, a loop that does not open on
    /// a keyframe, or frames stored out of showing order. The importer writes none of these.
    init?(_ clip: ExerciseClip, playback: ClipPlayback) {
        samples = clip.samples
        switch playback {
        case .whole:
            end = samples.count
            loop = 0..<end
            loopLength = clip.duration
        case .hold(let hold):
            guard zip(samples, samples.dropFirst()).allSatisfy({ $0.presentationTimeStamp < $1.presentationTimeStamp }) else { return nil }
            switch hold {
            case .loop(let from, let to):
                guard from >= 0, from < to, to <= samples.count, samples[from].isKeyframe else { return nil }
                end = to
                loop = from..<to
                loopLength = (to < samples.count ? samples[to].presentationTimeStamp : clip.duration) - samples[from].presentationTimeStamp
            case .still(let frame):
                guard samples.indices.contains(frame) else { return nil }
                end = frame + 1
                loop = nil
                loopLength = .zero
            }
        }
    }

    /// The next frame to send, or `nil` once a clip that stops has sent its last one.
    mutating func nextSample() -> CMSampleBuffer? {
        if next == end {
            guard let loop else { return nil }
            next = loop.lowerBound
            offset = offset + loopLength
        }
        defer { next += 1 }
        return samples[next].moved(by: offset)
    }
}

private extension CMSampleBuffer {
    var isKeyframe: Bool {
        let about = CMSampleBufferGetSampleAttachmentsArray(self, createIfNecessary: false) as? [[CFString: Any]]
        return about?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true
    }

    func moved(by offset: CMTime) -> CMSampleBuffer? {
        guard var timing = try? sampleTimingInfos() else { return nil }
        for index in timing.indices {
            timing[index].presentationTimeStamp = timing[index].presentationTimeStamp + offset
            if timing[index].decodeTimeStamp.isValid {
                timing[index].decodeTimeStamp = timing[index].decodeTimeStamp + offset
            }
        }
        return try? CMSampleBuffer(copying: self, withNewTiming: timing)
    }
}
