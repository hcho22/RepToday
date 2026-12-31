// Imports the finished exercise clips into the app: checks each one against the accepted clip format,
// makes its flat background see-through and saves it as HEVC with alpha beside its poster (ADR-0039).
//
//     swift -O tools/import-exercise-clips.swift <folder of clips> [<exercise id>-<male|female> ...]
//         [--to <folder>] [--catalog <Exercises.json>]
//
// It only reads the folder of clips, which holds `<exercise id>-<male|female>.mp4` and a `.png` poster of the
// same name for each. With names it imports only those. A clip outside the format is refused: every reason is
// printed, what the app already holds for it stays, and the run fails after it has tried the others.
//
// For a held exercise it also finds where the clip can hold the pose, and stores that in `clips.json`:
// `from` and `to` (a loop of the frames from..<to, which opens on a keyframe so the player can jump back to
// it), or `stopAt` where the still part is shorter than a second and would read as a twitch.

import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox

// MARK: - The accepted format

enum Format {
    static let width = 1280, height = 720, framesPerSecond: Int32 = 30
    static let frames = 120...150
    static let sourceBytes = 600_000
    /// The build check's limit too (`tools/check-exercise-clips.py`).
    static let importedBytes = 800_000
    static let keyframeGap = 60
    /// #0B0B0D, and how far a decoded background pixel may be from it.
    static let background: (r: Float, g: Float, b: Float) = (11, 11, 13)
    static let tolerance: Float = 15
    /// Outside this margin a clip is background only, so no part of the Trainer can be cut off.
    static let margin = 24
}

struct Refusal: Error { let reasons: [String] }

let pixels = Format.width * Format.height

// MARK: - Pictures

/// One frame as RGBA bytes.
typealias Picture = [UInt8]

func distanceFromBackground(_ p: Picture, _ i: Int) -> Float {
    max(abs(Float(p[i * 4]) - Format.background.r), abs(Float(p[i * 4 + 1]) - Format.background.g),
        abs(Float(p[i * 4 + 2]) - Format.background.b))
}

/// A quarter-size gray copy, for comparing frames.
func small(_ p: Picture) -> [Float] {
    let w = Format.width / 4, h = Format.height / 4
    var out = [Float](repeating: 0, count: w * h)
    for y in 0..<Format.height {
        for x in 0..<Format.width {
            let i = (y * Format.width + x) * 4
            out[y / 4 * w + x / 4] += (0.2126 * Float(p[i]) + 0.7152 * Float(p[i + 1]) + 0.0722 * Float(p[i + 2])) / 16
        }
    }
    return out
}

func difference(_ a: [Float], _ b: [Float]) -> Float {
    var sum: Float = 0
    for i in a.indices { sum += (a[i] - b[i]) * (a[i] - b[i]) }
    return (sum / Float(a.count)).squareRoot()
}

/// Whether anything but background shows in the outer margin.
func marginIsClear(_ p: Picture) -> Bool {
    for y in 0..<Format.height {
        let isEdgeRow = y < Format.margin || y >= Format.height - Format.margin
        for x in 0..<Format.width where isEdgeRow || x < Format.margin || x >= Format.width - Format.margin {
            if distanceFromBackground(p, y * Format.width + x) > Format.tolerance { return false }
        }
    }
    return true
}

/// The picture with its flat background see-through, as premultiplied BGRA.
///
/// Background is what connects to the frame's edge without crossing the Trainer's warm-white outline, plus
/// closed gaps such as the one between an arm and the floor. The ink is as dark as the background, so a gap
/// counts only when that outline runs all around it and its color is the background's (`isGap`).
func cutOut(_ p: Picture) -> [UInt8] {
    let w = Format.width, h = Format.height
    var region = [Int32](repeating: 0, count: pixels) // 0 = not visited, -1 = part of the Trainer
    for i in 0..<pixels where distanceFromBackground(p, i) > Format.tolerance { region[i] = -1 }
    func brightness(_ i: Int) -> Float { Float(min(p[i * 4], p[i * 4 + 1], p[i * 4 + 2])) }

    var isOut = [Bool](repeating: false, count: pixels)
    var next: Int32 = 1
    var queue: [Int] = []
    for start in 0..<pixels where region[start] == 0 {
        queue.removeAll(keepingCapacity: true)
        queue.append(start)
        region[start] = next
        var read = 0, touchesEdge = false
        while read < queue.count {
            let i = queue[read]; read += 1
            let x = i % w, y = i / w
            if x == 0 || y == 0 || x == w - 1 || y == h - 1 { touchesEdge = true }
            if x > 0, region[i - 1] == 0 { region[i - 1] = next; queue.append(i - 1) }
            if x < w - 1, region[i + 1] == 0 { region[i + 1] = next; queue.append(i + 1) }
            if y > 0, region[i - w] == 0 { region[i - w] = next; queue.append(i - w) }
            if y < h - 1, region[i + w] == 0 { region[i + w] = next; queue.append(i + w) }
        }
        if touchesEdge || (queue.count >= 40 && isGap(queue)) {
            for i in queue { isOut[i] = true }
        }
        next += 1
    }

    /// Whether a closed dark region shows the background and not the Trainer's own ink. Three and four pixels
    /// outside it lies the outline, which is warm white: a pupil has pure white around it, and the line of a
    /// shoe has the outline on one side and a gray sole on the other. Compression washes some of the warmth out
    /// of an outline that moves, never as much as half. In its middle the color is the background's: ink is
    /// pure black for one Trainer and brown-black for the other. That color drifts too, so it may be further
    /// off where the outline is complete or the region is larger than any line of ink inside an outline.
    func isGap(_ inside: [Int]) -> Bool {
        var seen = Set(inside), edge = inside, rim = 0, bright = 0, warm = 0
        for step in 1...4 {
            var grown: [Int] = []
            for i in edge {
                for n in neighbors(i) where seen.insert(n).inserted {
                    grown.append(n)
                    guard step >= 3 else { continue }
                    rim += 1
                    if brightness(n) > 150 { bright += 1 }
                    if brightness(n) > 170, Int(p[n * 4]) - Int(p[n * 4 + 2]) >= 6 { warm += 1 }
                }
            }
            edge = grown
        }
        let brightShare = Float(bright) / Float(max(rim, 1)), warmShare = Float(warm) / Float(max(rim, 1))
        guard warmShare >= 0.92 || (brightShare >= 0.93 && warmShare >= 0.65) else { return false }

        // The pixels furthest from the region's edge, as long as a few are left to average.
        var middle = Set(inside)
        for _ in 1...3 {
            let further = middle.filter { neighbors($0).allSatisfy(middle.contains) }
            if further.count < 8 { break }
            middle = further
        }
        let ground = [Format.background.r, Format.background.g, Format.background.b]
        var off: Float = 0
        for c in 0..<3 {
            var sum: Float = 0
            for i in middle { sum += Float(p[i * 4 + c]) }
            off = max(off, abs(sum / Float(middle.count) - ground[c]))
        }
        return off <= (warmShare >= 0.96 || inside.count >= 130 ? 8 : 5)
    }

    func neighbors(_ i: Int) -> [Int] {
        let x = i % w, y = i / w
        return [x > 0 ? i - 1 : -1, x < w - 1 ? i + 1 : -1, y > 0 ? i - w : -1, y < h - 1 ? i + w : -1].filter { $0 >= 0 }
    }

    // The outline's outer pixels blend into the background: their brightness is how solid they are. Going
    // inward that only rises, so the dark ink line behind the outline never turns see-through.
    var alpha = isOut.map { $0 ? Float(0) : 1 }
    var ring = isOut
    for _ in 1...3 {
        var found: [(Int, Float)] = []
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                guard !ring[i], ring[i - 1] || ring[i + 1] || ring[i - w] || ring[i + w] else { continue }
                let outer = [i - 1, i + 1, i - w, i + w].filter { ring[$0] }.map { alpha[$0] }.max() ?? 0
                found.append((i, max(outer, min(1, max(0, (brightness(i) - 14) / 201)))))
            }
        }
        for (i, value) in found { alpha[i] = value; ring[i] = true }
    }

    var out = [UInt8](repeating: 0, count: pixels * 4)
    let back = [Format.background.b, Format.background.g, Format.background.r]
    for i in 0..<pixels where alpha[i] > 0.02 {
        for c in 0..<3 {
            let color = Float(p[i * 4 + 2 - c]) - (1 - alpha[i]) * back[c]
            out[i * 4 + c] = UInt8(min(255 * alpha[i], max(0, color)).rounded())
        }
        out[i * 4 + 3] = UInt8((alpha[i] * 255).rounded())
    }
    return out
}

// MARK: - Reading a clip

struct Source {
    var frames: [Picture] = []
    var poster: Picture = []
}

/// The names of the file's top-level parts, in order.
func parts(of file: Data) -> [String] {
    var names: [String] = [], at = 0
    while at + 8 <= file.count {
        var size = file[at..<(at + 4)].reduce(0) { $0 << 8 | Int($1) }
        names.append(String(decoding: file[(at + 4)..<(at + 8)], as: UTF8.self))
        if size == 1, at + 16 <= file.count { size = file[(at + 8)..<(at + 16)].reduce(0) { $0 << 8 | Int($1) } }
        guard size >= 8 else { break }
        at += size
    }
    return names
}

func read(_ url: URL, poster posterURL: URL) async throws -> Source {
    var reasons: [String] = []
    let file = try Data(contentsOf: url)
    if file.count > Format.sourceBytes { reasons.append("it is \(file.count / 1000) KB, over 600 KB") }
    let order = parts(of: file)
    if let index = order.firstIndex(of: "moov"), let media = order.firstIndex(of: "mdat"), index > media {
        reasons.append("its index is at the end of the file, not the front")
    }

    let asset = AVURLAsset(url: url)
    guard let tracks = try? await asset.load(.tracks), let track = tracks.first(where: { $0.mediaType == .video }),
          let format = try await track.load(.formatDescriptions).first else {
        throw Refusal(reasons: reasons + ["it holds no readable video"])
    }
    if tracks.contains(where: { $0.mediaType == .audio }) { reasons.append("it has a sound track") }
    else if tracks.count > 1 { reasons.append("it holds more than one track") }
    let size = CMVideoFormatDescriptionGetDimensions(format)
    let sizeIsRight = size.width == Format.width && size.height == Format.height
    if !sizeIsRight { reasons.append("it is \(size.width) x \(size.height), not 1280 x 720") }
    if format.mediaSubType.rawValue != kCMVideoCodecType_HEVC { reasons.append("it is not HEVC tagged hvc1") }
    let atoms = format.extensions[.sampleDescriptionExtensionAtoms]?.propertyListRepresentation as? [String: Any]
    if let hvcC = atoms?["hvcC"] as? Data, hvcC.count > 18 {
        if hvcC[1] & 0x1F != 1 || hvcC[16] & 3 != 1 || hvcC[17] & 7 != 0 || hvcC[18] & 7 != 0 {
            reasons.append("it is not HEVC Main, 8-bit, 4:2:0")
        }
    }
    let tags = [kCMFormatDescriptionExtension_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
                kCMFormatDescriptionExtension_TransferFunction: kCMFormatDescriptionTransferFunction_ITU_R_709_2,
                kCMFormatDescriptionExtension_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2]
    let isTagged = tags.allSatisfy { key, value in
        CMFormatDescriptionGetExtension(format, extensionKey: key) as? String == value as String
    }
    let isFullRange = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_FullRangeVideo) as? Bool ?? false
    if !isTagged || isFullRange { reasons.append("its color is not tagged BT.709, video range") }

    // The compressed frames: how many, how long each shows, and where decoding can start.
    let compressed = try AVAssetReader(asset: asset)
    let packets = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    compressed.add(packets)
    compressed.startReading()
    var times: [CMTime] = [], keyframes: [Int] = []
    while let sample = packets.copyNextSampleBuffer() {
        guard sample.numSamples > 0 else { continue }
        let about = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]])?.first
        if about?[kCMSampleAttachmentKey_NotSync] as? Bool != true { keyframes.append(times.count) }
        times.append(sample.presentationTimeStamp)
    }
    times.sort { $0 < $1 }
    if !Format.frames.contains(times.count) { reasons.append("it has \(times.count) frames, not 120 to 150") }
    let step = CMTime(value: 1, timescale: Format.framesPerSecond)
    if zip(times, times.dropFirst()).contains(where: { abs(($1 - $0 - step).seconds) > 0.001 }) {
        reasons.append("it does not run at a steady 30 frames a second")
    }
    if keyframes.first != 0 || zip(keyframes, keyframes.dropFirst() + [times.count]).contains(where: { $1 - $0 > Format.keyframeGap }) {
        reasons.append("it has no keyframe at its start and at least every 2 seconds")
    }
    guard sizeIsRight else { throw Refusal(reasons: reasons) }

    var source = Source()
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    reader.add(output)
    reader.startReading()
    while let sample = output.copyNextSampleBuffer() {
        guard let buffer = sample.imageBuffer else { continue }
        source.frames.append(rgba(buffer))
    }
    guard reader.status == .completed, source.frames.count == times.count else {
        throw Refusal(reasons: reasons + ["some of its frames cannot be read"])
    }
    if !source.frames.allSatisfy(marginIsClear) {
        reasons.append("its background is not flat #0B0B0D, or the Trainer comes within \(Format.margin) pixels of the edge")
    }

    let shapes = source.frames.map(small)
    let steps = zip(shapes, shapes.dropFirst()).map(difference)
    if let first = shapes.first, let last = shapes.last, difference(last, first) > 1.5 * (steps.max() ?? 0) {
        reasons.append("its last frame jumps to its first")
    }

    if let poster = picture(at: posterURL) {
        source.poster = poster
        if let first = shapes.first, difference(small(poster), first) > 3 { reasons.append("its poster is not its first frame") }
    } else {
        reasons.append("it has no 1280 x 720 poster named \(posterURL.lastPathComponent)")
    }
    guard reasons.isEmpty else { throw Refusal(reasons: reasons) }
    return source
}

func rgba(_ buffer: CVPixelBuffer) -> Picture {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    let row = CVPixelBufferGetBytesPerRow(buffer)
    var out = Picture(repeating: 255, count: pixels * 4)
    for y in 0..<Format.height {
        for x in 0..<Format.width {
            let from = y * row + x * 4, to = (y * Format.width + x) * 4
            out[to] = base[from + 2]; out[to + 1] = base[from + 1]; out[to + 2] = base[from]
        }
    }
    return out
}

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func picture(at url: URL) -> Picture? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width == Format.width, image.height == Format.height else { return nil }
    var out = Picture(repeating: 0, count: pixels * 4)
    out.withUnsafeMutableBytes { bytes in
        CGContext(data: bytes.baseAddress, width: Format.width, height: Format.height, bitsPerComponent: 8, bytesPerRow: Format.width * 4,
                  space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?
            .draw(image, in: CGRect(x: 0, y: 0, width: Format.width, height: Format.height))
    }
    return out
}

// MARK: - Holding the pose

enum Hold: Equatable {
    case loop(from: Int, to: Int)
    case still(Int)
}

/// Where a held exercise's clip holds the pose: inside the longest stretch in which the Trainer only breathes.
func holdPoints(_ frames: [Picture]) throws -> Hold {
    let shapes = frames.map(small)
    let steps = zip(shapes, shapes.dropFirst()).map(difference)
    var longest = 0..<0, start = 0
    for (i, step) in (steps + [.infinity]).enumerated() where step > 1.5 {
        if i - start > longest.count { longest = start..<i }
        start = i + 1
    }
    guard !longest.isEmpty else { throw Refusal(reasons: ["the Trainer never holds still in it"]) }
    let second = Int(Format.framesPerSecond)
    // The first and last frames of the stretch still ease in and out of the pose.
    let ease = 3
    let first = longest.lowerBound + ease, last = longest.upperBound - ease
    guard last - first >= second else { return .still((longest.lowerBound + longest.upperBound) / 2) }
    // The longest loop whose jump back is no bigger than a step the breathing itself takes.
    let breath = steps[first..<last].max() ?? 0
    for length in stride(from: last - first, through: second, by: -1) {
        let jumps = (first...(last - length)).map { from in
            (from: from, size: (difference(shapes[from + length], shapes[from]) + difference(shapes[from + length - 1], shapes[from - 1])) / 2)
        }
        if let best = jumps.min(by: { $0.size < $1.size }), best.size <= breath { return .loop(from: best.from, to: best.from + length) }
    }
    return .still((longest.lowerBound + longest.upperBound) / 2)
}

// MARK: - Writing

func check(_ status: OSStatus, _ what: String) throws {
    if status != noErr { throw Refusal(reasons: ["\(what) failed (\(status))"]) }
}

/// Saves the cut-out frames as HEVC with alpha. The frames are kept in showing order (no frame refers to a
/// later one) and `keyframe` starts a new group, which is what lets the player send a middle part again.
func writeClip(_ frames: [[UInt8]], keyframe: Int?, to url: URL) async throws {
    var made: VTCompressionSession?
    try check(VTCompressionSessionCreate(
        allocator: nil, width: Int32(Format.width), height: Int32(Format.height), codecType: kCMVideoCodecType_HEVCWithAlpha,
        encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
        outputCallback: nil, refcon: nil, compressionSessionOut: &made
    ), "starting the HEVC with alpha encoder")
    let session = made!
    defer { VTCompressionSessionInvalidate(session) }
    let settings: [CFString: Any] = [
        kVTCompressionPropertyKey_AllowFrameReordering: false,
        kVTCompressionPropertyKey_MaxKeyFrameInterval: Format.keyframeGap,
        kVTCompressionPropertyKey_ExpectedFrameRate: Format.framesPerSecond,
        kVTCompressionPropertyKey_Quality: 0.5,
        kVTCompressionPropertyKey_TargetQualityForAlpha: 0.5,
        kVTCompressionPropertyKey_AlphaChannelMode: kVTAlphaChannelMode_PremultipliedAlpha,
        kVTCompressionPropertyKey_ColorPrimaries: kCVImageBufferColorPrimaries_ITU_R_709_2,
        kVTCompressionPropertyKey_TransferFunction: kCVImageBufferTransferFunction_ITU_R_709_2,
        kVTCompressionPropertyKey_YCbCrMatrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
    ]
    for (key, value) in settings { try check(VTSessionSetProperty(session, key: key, value: value as CFTypeRef), "setting \(key)") }

    nonisolated(unsafe) var samples = [CMSampleBuffer?](repeating: nil, count: frames.count)
    nonisolated(unsafe) var failure: OSStatus = noErr
    let step = CMTime(value: 1, timescale: Format.framesPerSecond)
    for (index, frame) in frames.enumerated() {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, Format.width, Format.height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        let target = buffer!
        CVPixelBufferLockBaseAddress(target, [])
        let base = CVPixelBufferGetBaseAddress(target)!, row = CVPixelBufferGetBytesPerRow(target)
        frame.withUnsafeBytes { bytes in
            for y in 0..<Format.height {
                memcpy(base + y * row, bytes.baseAddress! + y * Format.width * 4, Format.width * 4)
            }
        }
        CVPixelBufferUnlockBaseAddress(target, [])
        let options = index == keyframe ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        try check(VTCompressionSessionEncodeFrame(
            session, imageBuffer: target, presentationTimeStamp: CMTimeMultiply(step, multiplier: Int32(index)), duration: step,
            frameProperties: options, infoFlagsOut: nil
        ) { status, _, sample in
            if status != noErr { failure = status }
            samples[index] = sample
        }, "encoding frame \(index)")
        // One frame at a time, so the handler above never runs beside another.
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
    }
    try check(failure, "encoding")
    guard let format = samples.first??.formatDescription, !samples.contains(where: { $0 == nil }) else {
        throw Refusal(reasons: ["the encoder dropped a frame"])
    }

    let writer = try AVAssetWriter(url: url, fileType: .mp4)
    writer.shouldOptimizeForNetworkUse = true
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
    input.mediaTimeScale = 15_360
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for sample in samples.compactMap({ $0 }) {
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
        input.append(sample)
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTimeMultiply(step, multiplier: Int32(frames.count)))
    await writer.finishWriting()
    if let error = writer.error { throw error }
}

func writePoster(_ cut: [UInt8], to url: URL) throws {
    let image = CGImage(
        width: Format.width, height: Format.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: Format.width * 4, space: sRGB,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
        provider: CGDataProvider(data: Data(cut) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent
    )!
    let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil)
    if let target { CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary) }
    guard let target, CGImageDestinationFinalize(target) else { throw Refusal(reasons: ["its poster could not be saved"]) }
}

// MARK: - One clip

func importClip(_ name: String, from folder: URL, to target: URL, isHold: Bool) async throws -> (hold: Hold?, bytes: Int) {
    let source = try await read(folder.appending(path: "\(name).mp4"), poster: folder.appending(path: "\(name).png"))
    let hold = isHold ? try holdPoints(source.frames) : nil
    var cut = [[UInt8]](repeating: [], count: source.frames.count)
    cut.withUnsafeMutableBufferPointer { into in
        nonisolated(unsafe) let results = into
        DispatchQueue.concurrentPerform(iterations: source.frames.count) { results[$0] = cutOut(source.frames[$0]) }
    }
    let work = FileManager.default.temporaryDirectory.appending(path: "exercise-clip-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: work) }
    let clip = work.appending(path: "\(name).mp4"), poster = work.appending(path: "\(name).heic")
    var keyframe: Int?
    if case .loop(let from, _) = hold { keyframe = from }
    try await writeClip(cut, keyframe: keyframe, to: clip)
    try writePoster(cutOut(source.poster), to: poster)
    let bytes = try Data(contentsOf: clip).count
    if bytes > Format.importedBytes { throw Refusal(reasons: ["it takes \(bytes / 1000) KB see-through, over 800 KB"]) }
    for file in [clip, poster] {
        let place = target.appending(path: file.lastPathComponent)
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.copyItem(at: file, to: place)
    }
    return (hold, bytes)
}

// MARK: - The run

let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "ios/RepToday/RepToday/Resources")
var target = resources.appending(path: "ExerciseClips")
var catalogURL = resources.appending(path: "Exercises.json")
var words: [String] = []
var arguments = Array(CommandLine.arguments.dropFirst())
while !arguments.isEmpty {
    let word = arguments.removeFirst()
    if word == "--to", !arguments.isEmpty { target = URL(fileURLWithPath: arguments.removeFirst()) }
    else if word == "--catalog", !arguments.isEmpty { catalogURL = URL(fileURLWithPath: arguments.removeFirst()) }
    else { words.append(word) }
}
func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}
guard let folderPath = words.first, !folderPath.hasPrefix("-") else {
    stop("usage: swift -O tools/import-exercise-clips.swift <folder of clips> [<exercise id>-<male|female> ...] [--to <folder>] [--catalog <Exercises.json>]")
}
struct Movement: Decodable { let id: String; let isHold: Bool; let audience: String }
let folder = URL(fileURLWithPath: folderPath)
let manifestURL = target.appending(path: "clips.json")
guard let catalog = try? JSONDecoder().decode([Movement].self, from: Data(contentsOf: catalogURL)) else { stop("cannot read \(catalogURL.path)") }
guard var manifest = (try? JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL))) as? [String: Any],
      let shownAs = manifest["shownAs"] as? [String: String], var holds = manifest["holds"] as? [String: Any] else {
    stop("cannot read \(manifestURL.path)")
}
let served = Dictionary(uniqueKeysWithValues: catalog.filter { !["version2", "retired"].contains($0.audience) }.map { ($0.id, $0) })
var names = words.dropFirst().map { $0 }
if names.isEmpty {
    let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    names = files.filter { $0.hasSuffix(".mp4") }.map { String($0.dropLast(4)) }.sorted()
}
if names.isEmpty { stop("no .mp4 clips in \(folder.path)") }

var refused = 0, total = 0
for name in names {
    do {
        let pieces = name.split(separator: "-")
        guard pieces.count == 2, ["male", "female"].contains(pieces[1]), let movement = served[String(pieces[0])] else {
            throw Refusal(reasons: ["its name is not <id of an exercise the app offers>-<male|female>"])
        }
        if let other = shownAs[movement.id] { throw Refusal(reasons: ["\(movement.id) shows the \(other) clip"]) }
        let result = try await importClip(name, from: folder, to: target, isHold: movement.isHold)
        var note = ""
        switch result.hold {
        case .loop(let from, let to): holds[name] = ["from": from, "to": to]; note = ", holds on frames \(from) to \(to)"
        case .still(let frame): holds[name] = ["stopAt": frame]; note = ", stops on frame \(frame)"
        case nil: break
        }
        total += result.bytes
        print("imported \(name): \(result.bytes / 1000) KB\(note)")
    } catch let refusal as Refusal {
        refused += 1
        print("refused \(name): \(refusal.reasons.joined(separator: "; "))")
    } catch {
        refused += 1
        print("refused \(name): it cannot be read (\(error.localizedDescription))")
    }
}
manifest["holds"] = holds
try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]).write(to: manifestURL)
print("\(names.count - refused) imported (\(total) bytes of clips), \(refused) refused")
exit(refused == 0 ? 0 : 1)
