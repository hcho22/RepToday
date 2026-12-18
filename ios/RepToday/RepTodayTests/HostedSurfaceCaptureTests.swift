import XCTest
import SwiftUI
import UIKit
@testable import RepToday

/// `HostedSurface.capture` draws what the screen draws, so an evidence picture shows no defect the
/// running app does not have.
///
/// The Today screen's Different workout button is an outlined capsule. Its captures showed a short bar
/// past each end of the outline, level with its middle, which the running app never drew: the layer
/// renderer behind `capture` misdrew the capsule's border. These tests compare the capture with the
/// screen's own drawing of the same hosted button.
@MainActor
final class HostedSurfaceCaptureTests: XCTestCase {

    private static let size = CGSize(width: 393, height: 120)

    /// Every outline pixel the capture draws within the button's two ends sits where the screen draws
    /// the outline too, and the other way round.
    func testTheDifferentWorkoutOutlineIsCapturedWithNothingPastItsEnds() throws {
        let (host, window) = HostedSurface.host(
            DifferentWorkoutButton(minutes: 10) {}.padding(.horizontal, 20), size: Self.size
        )
        defer { withExtendedLifetime(window) {} }
        let root = host.view!
        let button = try XCTUnwrap(
            AccessibilityTree.element(labeled: "Different workout", in: root),
            "tree reads \(AccessibilityTree.labels(in: root))"
        )
        let frame = button.accessibilityFrame
        XCTAssertGreaterThan(frame.height, 40, "the button laid out")

        let screen = try Bitmap(HostedSurface.capture(root, size: Self.size, afterScreenUpdates: true))
        let captured = try Bitmap(HostedSurface.capture(root, size: Self.size))

        // Each end is the button's height wide: everything of a capsule's rounded end, and nothing of its
        // centred label. The capsule is drawn inside the button's frame, so the regions reach a few points
        // past it to see anything drawn outside.
        let reach: CGFloat = 4
        let ends = [
            CGRect(x: frame.minX - reach, y: frame.minY - reach, width: frame.height + reach, height: frame.height + 2 * reach),
            CGRect(x: frame.maxX - frame.height, y: frame.minY - reach, width: frame.height + reach, height: frame.height + 2 * reach),
        ]

        for (name, end) in zip(["left", "right"], ends) {
            let region = screen.pixels(in: end)
            // The screen's brightest pixel in an end is the outline's own colour; anything at least
            // half as bright is outline.
            let threshold = region.map { screen.brightness(at: $0) }.max().map { $0 / 2 } ?? 0
            XCTAssertGreaterThan(threshold, 10, "the screen drew an outline at the \(name) end")
            let screenOutline = Set(region.filter { screen.brightness(at: $0) >= threshold })
            let capturedOutline = Set(region.filter { captured.brightness(at: $0) >= threshold })
            XCTAssertFalse(capturedOutline.isEmpty, "the capture drew an outline at the \(name) end")

            // One pixel of slack (a third of a point) absorbs the two renderers' anti-aliasing.
            let strays = capturedOutline.filter { !screenOutline.containsNeighbour(of: $0) }
            XCTAssertTrue(
                strays.isEmpty,
                "the capture draws \(strays.count) outline pixels past the \(name) end where the screen draws none, "
                    + "the topmost at \(strays.min { $0.y < $1.y }.map { "(\($0.x), \($0.y)) px" } ?? "-")"
            )
            let gaps = screenOutline.filter { !capturedOutline.containsNeighbour(of: $0) }
            XCTAssertTrue(gaps.isEmpty, "the capture leaves out \(gaps.count) outline pixels the screen draws at the \(name) end")
        }
    }
}

/// A pixel position in a capture, in pixels from its top-left corner.
private struct Pixel: Hashable {
    let x: Int
    let y: Int
}

private extension Set where Element == Pixel {
    /// Whether this set holds `pixel` or one of the eight around it.
    func containsNeighbour(of pixel: Pixel) -> Bool {
        for dy in -1...1 {
            for dx in -1...1 where contains(Pixel(x: pixel.x + dx, y: pixel.y + dy)) {
                return true
            }
        }
        return false
    }
}

/// A capture decoded to 8-bit sRGB, so the screen's drawing and the layer renderer's compare pixel for pixel.
private struct Bitmap {
    let width: Int
    let height: Int
    let scale: CGFloat
    private let bytes: [UInt8]

    init(_ image: UIImage) throws {
        let cgImage = try XCTUnwrap(image.cgImage)
        let width = cgImage.width, height = cgImage.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        XCTAssertTrue(drawn, "the capture decoded")
        self.width = width
        self.height = height
        scale = image.scale
        self.bytes = bytes
    }

    /// Every pixel inside `rect` (in points), clipped to the image.
    func pixels(in rect: CGRect) -> [Pixel] {
        let minX = max(0, Int((rect.minX * scale).rounded(.down)))
        let maxX = min(width, Int((rect.maxX * scale).rounded(.up)))
        let minY = max(0, Int((rect.minY * scale).rounded(.down)))
        let maxY = min(height, Int((rect.maxY * scale).rounded(.up)))
        guard minX < maxX, minY < maxY else { return [] }
        return (minY..<maxY).flatMap { y in (minX..<maxX).map { Pixel(x: $0, y: y) } }
    }

    /// The pixel's brightest channel, 0...255: the outline is a grey on a black background.
    func brightness(at pixel: Pixel) -> Int {
        let offset = (pixel.y * width + pixel.x) * 4
        return Int(max(bytes[offset], bytes[offset + 1], bytes[offset + 2]))
    }
}
