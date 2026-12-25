import UIKit

/// Tells when a hosted window has stopped changing, so a test can look at it as soon as it is ready rather
/// than after a fixed wait.
///
/// Each look compares every layer in the window with the look before: which layers there are, where they
/// sit, what they draw, and whether any is still animating. A spinner animates for as long as its screen
/// loads, so a loading screen is never still.
///
/// A countdown changes every second and its bar moves without stopping, so a player screen would never be
/// still either. The layers inside one are left out.
@MainActor
struct ScreenStillness {

    /// How long a screen must go unchanged before a test that has seen nothing of it yet looks at it. It
    /// has to outlast the gap between a screen's first draw and content it loads without a spinner.
    ///
    /// `nonisolated` for the same reason as `HostedSurface.settleInterval`: default arguments read it.
    nonisolated static let arrival: TimeInterval = 0.3

    /// How long it must go unchanged once the test has already seen the state it waits for: only a
    /// transition can still be running, and one that is running shows on every look.
    nonisolated static let motion: TimeInterval = 0.1

    /// The longest one look may count toward the quiet time. A loaded machine can take a second over one
    /// turn of the run loop, and a turn like that says nothing about whether the screen is done.
    nonisolated static let look: TimeInterval = 0.025

    private struct Layer: Equatable {
        let id: ObjectIdentifier
        let frame: CGRect
        let drawing: Int
        let isAnimating: Bool
    }

    private let window: UIWindow
    private let quietTime: TimeInterval
    private var layers: [Layer]
    private var countdowns: [CGRect] = []
    private var countdownsRead: Date?
    private var quiet: TimeInterval = 0
    private var lastLook = Date()
    private let started = Date()

    init(_ window: UIWindow, quietFor quietTime: TimeInterval) {
        self.window = window
        self.quietTime = quietTime
        layers = Self.layers(in: window)
    }

    /// Looks at the window once more. Returns whether it has now gone unchanged for the quiet time.
    mutating func isStill() -> Bool {
        let now = Date()
        let found = Self.layers(in: window)
        if isUnchanged(found, at: now) {
            quiet += min(now.timeIntervalSince(lastLook), Self.look)
        } else {
            quiet = 0
        }
        layers = found
        lastLook = now
        return quiet >= quietTime
    }

    /// Whether nothing outside a countdown differs from the last look or is still animating.
    ///
    /// The countdowns are looked up only for a screen that keeps changing, because finding them asks for its
    /// accessibility tree. Once a test has asked for one, that costs nothing more, and they are looked up at
    /// once.
    private mutating func isUnchanged(_ found: [Layer], at now: Date) -> Bool {
        if isUnchanged(found) { return true }
        guard AccessibilityTree.isRequested || now.timeIntervalSince(started) > Self.arrival,
              countdownsRead.map({ now.timeIntervalSince($0) > Self.motion }) ?? true
        else { return false }
        countdownsRead = now
        countdowns = AccessibilityTree.countdownFrames(in: window)
        return isUnchanged(found)
    }

    private func isUnchanged(_ found: [Layer]) -> Bool {
        let before = layers.filter { !isInACountdown($0) }, after = found.filter { !isInACountdown($0) }
        return before == after && !after.contains(where: \.isAnimating)
    }

    /// Most of a layer inside is enough: a countdown's numerals are drawn a little past the box their text
    /// reports.
    private func isInACountdown(_ layer: Layer) -> Bool {
        countdowns.contains { countdown in
            let shared = countdown.intersection(layer.frame)
            return !shared.isNull && shared.width * shared.height > 0.5 * layer.frame.width * layer.frame.height
        }
    }

    private static func layers(in window: UIWindow) -> [Layer] {
        var layers: [Layer] = []

        /// `origin` is where the parent's coordinate space starts, in the window's.
        ///
        /// Everything is read off what the layer shows, not what was set on it. From iOS 27 SwiftUI animates
        /// only what is shown: a sliding view's layer keeps its old position until the slide is over, and has
        /// no animation attached.
        func visit(_ layer: CALayer, origin: CGPoint) {
            let shown = layer.presentation() ?? layer
            let bounds = shown.bounds, anchor = shown.anchorPoint
            let frame = CGRect(
                x: origin.x + shown.position.x - anchor.x * bounds.width,
                y: origin.y + shown.position.y - anchor.y * bounds.height,
                width: bounds.width, height: bounds.height
            )
            layers.append(Layer(
                id: ObjectIdentifier(layer), frame: frame, drawing: drawing(of: shown),
                isAnimating: isAnimating(layer)
            ))
            for sublayer in layer.sublayers ?? [] {
                visit(sublayer, origin: CGPoint(x: frame.minX - bounds.minX, y: frame.minY - bounds.minY))
            }
        }
        visit(window.layer, origin: .zero)
        return layers
    }

    /// Whether an animation that will end or repeat is attached. iOS 26 keeps the parts of a glass button
    /// together with animations of endless duration, so a screen with one in its navigation bar would never
    /// be still. Where those put a layer is compared like everything else.
    private static func isAnimating(_ layer: CALayer) -> Bool {
        layer.animationKeys()?.contains { layer.animation(forKey: $0)?.duration.isFinite == true } ?? false
    }

    private static func drawing(of layer: CALayer) -> Int {
        var hasher = Hasher()
        hasher.combine(layer.contents.map { ObjectIdentifier($0 as AnyObject) })
        hasher.combine(layer.opacity)
        hasher.combine(layer.isHidden)
        hasher.combine(layer.backgroundColor)
        let transform = layer.transform
        hasher.combine([transform.m11, transform.m12, transform.m21, transform.m22, transform.m41, transform.m42])
        if let shape = layer as? CAShapeLayer {
            hasher.combine(shape.path)
            hasher.combine(shape.strokeEnd)
        }
        return hasher.finalize()
    }
}
