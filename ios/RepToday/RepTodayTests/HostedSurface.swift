import SwiftUI
import UIKit
import XCTest

/// The one place that hosts a production SwiftUI surface in a real key window and lets it settle, so
/// that whatever a test reads next - the pixels or the accessibility tree - comes off a view that has
/// actually laid out and drawn.
///
/// Hosting is worth sharing because getting it wrong fails silently rather than loudly: a surface read
/// before SwiftUI has finished its asynchronous layout and draw passes captures a blank image or an
/// empty accessibility tree, and the assertions over it pass on a screen that shows and says nothing.
/// Every evidence suite therefore hosts through `host(_:size:)` instead of carrying its own preamble,
/// so there is one settling policy rather than one per suite.
///
/// `OnboardingBasicsEvidenceTests` is the one suite that has not adopted it: it still builds its own
/// hosting controller, window, pump and accessibility lookup, captures at `format.scale = 2` rather
/// than `captureScale`, and resolves `REPTODAY_EVIDENCE_DIR` verbatim instead of through
/// `EvidenceOutput.directory(for:)`. That divergence is owed work, not a sanctioned second policy -
/// its scope is recorded under "Owed work" in `docs/implementation-log.md`.
@MainActor
enum HostedSurface {

    /// How long a freshly hosted surface is given to finish its asynchronous layout, draw and `.task`
    /// work. Deliberately generous: it is a ceiling for a loaded machine, not a target.
    ///
    /// `nonisolated` because `host(_:size:settleFor:)` uses it as a default argument, and a default
    /// argument expression is evaluated in the caller's context rather than the callee's isolation -
    /// an error in the Swift 6 language mode. An immutable `Sendable` constant is safe to read from
    /// anywhere, so opting it out of the enum's `@MainActor` isolation costs nothing.
    nonisolated static let settleInterval: TimeInterval = 2.5

    // MARK: - Window lifecycle

    /// Every window `host` has created that has not been dismantled yet, held weakly so tracking never
    /// keeps one alive.
    private static var hostedWindows: [WeakWindow] = []
    private static let reaper = HostedWindowReaper()
    private static var reaperRegistered = false

    private struct WeakWindow {
        weak var window: UIWindow?
    }

    /// Records a window `host` created, and makes sure every hosted window is taken off the scene when
    /// the test that hosted it finishes.
    private static func track(_ window: UIWindow) {
        hostedWindows.removeAll { $0.window == nil }
        hostedWindows.append(WeakWindow(window: window))
        if !reaperRegistered {
            reaperRegistered = true
            XCTestObservationCenter.shared.addTestObserver(reaper)
        }
    }

    /// Takes a hosted window off the app's window scene, releasing the surface inside it.
    ///
    /// A window that is only hidden stays in `UIWindowScene.windows` for as long as anything holds it,
    /// and hosted windows do get held: over a full run 25 were still attached by the Today status-bar
    /// test and 69 by the end, although every suite hides its window in `tearDown`. What holds them was
    /// not pinned down, which is why this detaches them from the scene instead of relying on them being
    /// released. Each is a live SwiftUI hosting view on the same scene as the surface under test, so each
    /// adds main-thread work to every later look. That is load on a timing-sensitive surface, not the
    /// cause of the empty accessibility tree `StatusBarBackingEvidenceTests` once failed on: that was
    /// `ReadyViewModel` writing its observed state off the main thread (see "The Today screen no longer
    /// misses its loaded session" in `docs/implementation-log.md`).
    static func dismantle(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
        window.windowScene = nil
    }

    /// Dismantles every window `host` created that is still attached.
    static func dismantleAllHostedWindows() {
        for entry in hostedWindows {
            if let window = entry.window { dismantle(window) }
        }
        hostedWindows.removeAll()
    }

    /// Hosts `view` at `size` in a real key window and returns it laid out, drawn and settled.
    ///
    /// The window is handed back rather than kept here because a released window takes the hosted view
    /// down with it: the caller has to hold it for as long as the surface is read. It is dismantled when
    /// the test that hosted it ends, so it never outlives that test.
    ///
    /// `emulatingSafeArea` hosts the surface with exactly those safe-area insets instead of the running
    /// Simulator's own, so a smaller phone can be rendered faithfully on whatever device the suite runs
    /// on - a 375x667 pt iPhone SE has a 20 pt status bar, not the iPhone 16's taller top inset. The
    /// hosting controller's `additionalSafeAreaInsets` absorbs the difference between the two.
    ///
    /// `level: .elevated` renders the surface as a presented sheet does: dark appearance lifts its
    /// system backgrounds (#1C1C1E behind the content, #2C2C2E under grouped rows), which is what a
    /// sheet's contrast has to be measured against.
    static func host<V: View>(
        _ view: V, size: CGSize, settleFor interval: TimeInterval = settleInterval,
        style: UIUserInterfaceStyle = .dark, level: UIUserInterfaceLevel = .base,
        emulatingSafeArea safeArea: UIEdgeInsets? = nil
    ) -> (host: UIHostingController<V>, window: UIWindow) {
        let host = UIHostingController(rootView: view)
        // Dark by default (every committed baseline is dark). A suite that needs the other appearance
        // asks for it here, *before* first layout: switching a hosted surface afterwards leaves layers
        // drawn in the old appearance, which composites as a mixed image. The interface level follows
        // the same rule.
        host.overrideUserInterfaceStyle = style
        host.traitOverrides.userInterfaceLevel = level
        host.view.frame = CGRect(origin: .zero, size: size)

        // A real key window is what makes the view lay out and draw its layers at all; sizing the
        // window to the full content height lays out the whole of a scrolling surface rather than
        // just the screenful that would be visible.
        //
        // The window joins the app's own window scene. A window built with only a frame belongs to no
        // scene: on its own it still draws, but once the test host's SwiftUI window is up that window
        // keeps key status, the detached one never becomes the active scene, and a surface hosted late
        // in a full run reads as backgrounded (paused countdowns, a frozen accessibility tree).
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        track(window)
        window.frame = host.view.frame
        // The appearance goes on the scene too: SwiftUI resolves the app's accent color against the
        // window scene, which otherwise keeps the Simulator's own appearance, so a dark capture would
        // draw light-mode accents. Every host call sets it, so no suite inherits another's appearance.
        window.overrideUserInterfaceStyle = style
        scene?.traitOverrides.userInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()

        if let safeArea {
            // The device's insets are only known once the hosted view has laid out on screen. Adding
            // the difference (negative where the device's inset is larger) leaves exactly the emulated
            // insets, before the surface settles.
            pump(for: 0.2)
            let device = host.view.safeAreaInsets
            host.additionalSafeAreaInsets = UIEdgeInsets(
                top: safeArea.top - device.top, left: safeArea.left - device.left,
                bottom: safeArea.bottom - device.bottom, right: safeArea.right - device.right
            )
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
        }

        pump(for: interval)

        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        return (host, window)
    }

    /// The scale every committed evidence PNG is captured at. It lives here, in the one place that
    /// composites a hosted surface, so two suites' baselines cannot silently diverge on it.
    static let captureScale: CGFloat = 3

    /// Composites a hosted surface's whole layer tree to an image at `captureScale`.
    ///
    /// `layer.render(in:)` draws from the layer tree offscreen, so it captures content past the
    /// physical screen bounds - unlike `drawHierarchy(afterScreenUpdates:)`, which is limited to what
    /// is actually on screen. `size` is the region composited: a hosted surface cropped to its measured
    /// content simply drops the empty tail below it, because nothing above the crop moves.
    /// For an on-screen surface with a recent SwiftUI transition, `afterScreenUpdates` asks UIKit
    /// to commit that transition before drawing. Keep the default layer path for offscreen content.
    /// The layer path draws outlined capsules through `standingInForCrowdedBorders`, which says why.
    static func capture(_ view: UIView, size: CGSize, afterScreenUpdates: Bool = false) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = captureScale
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            if afterScreenUpdates {
                view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            } else {
                standingInForCrowdedBorders(under: view.layer) {
                    view.layer.render(in: ctx.cgContext)
                }
            }
        }
    }

    /// How far a continuous corner's curve runs along each edge, as a multiple of its radius. Core
    /// Animation does not publish it. `UIBezierPath(roundedRect:cornerRadius:)` changes shape once two
    /// corners of this reach overlap along an edge, and `render(in:)` draws its stray bars only past
    /// that point too (both measured on the iOS Simulator).
    private static let continuousCornerReach: CGFloat = 1.528665

    /// Runs `render` with each layer border `render(in:)` misdraws replaced by a stroke of the same shape,
    /// then puts the borders back.
    ///
    /// SwiftUI hands an outlined capsule or rounded rectangle (`strokeBorder`) to Core Animation as a
    /// plain layer border with continuous corners. When two of those corners cannot fit along an edge -
    /// every capsule, whose radius is half its height - the screen draws them meeting smoothly, but
    /// `render(in:)` adds a stray bar on each crowded side, just outside the outline (the Today screen's
    /// Different workout button showed one past each end). A stroke of SwiftUI's own continuous rounded
    /// rectangle, inset by half the border, matches the screen to within anti-aliasing; circular
    /// corners and corners that fit already render as the screen does, so those borders are left alone.
    private static func standingInForCrowdedBorders(under root: CALayer, while render: () -> Void) {
        let allCorners: CACornerMask = [
            .layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner,
        ]
        var replaced: [(layer: CALayer, borderWidth: CGFloat, stroke: CAShapeLayer)] = []

        func visit(_ layer: CALayer) {
            for sublayer in layer.sublayers ?? [] { visit(sublayer) }
            let size = layer.bounds.size
            guard layer.borderWidth > 0, layer.borderColor != nil,
                  layer.cornerCurve == .continuous, layer.maskedCorners == allCorners,
                  2 * continuousCornerReach * layer.cornerRadius > min(size.width, size.height)
            else { return }
            let inset = layer.borderWidth / 2
            let stroke = CAShapeLayer()
            stroke.frame = layer.bounds
            stroke.path = RoundedRectangle(cornerRadius: max(layer.cornerRadius - inset, 0), style: .continuous)
                .path(in: CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset))
                .cgPath
            stroke.fillColor = nil
            stroke.strokeColor = layer.borderColor
            stroke.lineWidth = layer.borderWidth
            replaced.append((layer, layer.borderWidth, stroke))
            layer.borderWidth = 0
            // A border draws over the layer's sublayers, so its stand-in goes on top of them.
            layer.addSublayer(stroke)
        }

        // One transaction with actions off: the swap and its undo never animate and never reach the screen.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        visit(root)
        render()
        for entry in replaced {
            entry.stroke.removeFromSuperlayer()
            entry.layer.borderWidth = entry.borderWidth
        }
        CATransaction.commit()
    }

    /// Spins the main run loop for `interval`.
    ///
    /// `RunLoop.run(mode:before:)` returns as soon as it has processed a single input source, so one
    /// call is a *turn* of the run loop and not a wait. Settling therefore has to be a loop against a
    /// deadline; a lone call hands back control the moment any event fires, which is how a surface
    /// gets read half-drawn and a test passes locally and fails under load.
    static func pump(for interval: TimeInterval) {
        let deadline = Date().addingTimeInterval(interval)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }

    /// Suspends until `condition` holds, failing the test if `timeout` passes first.
    ///
    /// This is the settling an `async` test needs instead of `pump(for:)`. Its body is itself a
    /// main-actor job, so a nested run-loop turn cannot run other main-actor work - a hosted view's
    /// `.task`, a button's `Task`, the SwiftUI update that follows - and pumping would only wait out
    /// the clock. Suspending hands the main actor back so that work actually runs.
    static func settle(
        until condition: () -> Bool, timeout: TimeInterval = settleInterval,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(
            condition(), "Timed out after \(timeout)s waiting for the hosted surface to settle",
            file: file, line: line
        )
    }
}

/// Reads the accessibility tree of a hosted surface: what VoiceOver would speak, and the elements it
/// would activate.
///
/// SwiftUI only builds its accessibility tree once an assistive client is attached, so a test process
/// has to ask for one first; without the activation below the hierarchy comes back empty and an
/// assertion over it silently passes on a screen that speaks nothing at all.
///
/// Reading stays cheap on purpose. Settling is `HostedSurface.host(_:size:)`'s job, and these are also
/// called from tight polling loops driving a live surface - a fixed wait per read would step straight
/// past the state the loop is waiting for.
@MainActor
enum AccessibilityTree {

    /// Every accessibility label in `root`, in traversal order - the strings VoiceOver reads as the
    /// user swipes down the screen.
    static func labels(in root: UIView) -> [String] {
        activate()

        var labels: [String] = []
        walk(root) { node in
            if node.isAccessibilityElement, let label = node.accessibilityLabel {
                labels.append(label)
            }
            return true
        }
        return labels
    }

    /// Every string VoiceOver would speak in `root` - each element's label *and* its hint, in
    /// traversal order.
    ///
    /// `labels(in:)` cannot answer "is this sentence announced once?", because a sentence attached
    /// to one element as a label and to another as a hint is spoken twice while appearing once in
    /// the labels. Counting over both is what makes that duplication assertable.
    static func spokenStrings(in root: UIView) -> [String] {
        activate()

        var spoken: [String] = []
        walk(root) { node in
            guard node.isAccessibilityElement else { return true }
            if let label = node.accessibilityLabel { spoken.append(label) }
            if let hint = node.accessibilityHint { spoken.append(hint) }
            return true
        }
        return spoken
    }

    /// Every accessibility element in `root`, in traversal order, so a test can read where each one sits
    /// (its `accessibilityFrame`) and not only what it says.
    static func elements(in root: UIView) -> [NSObject] {
        activate()

        var elements: [NSObject] = []
        walk(root) { node in
            if node.isAccessibilityElement { elements.append(node) }
            return true
        }
        return elements
    }

    /// The element carrying `label`, so a test can activate it exactly the way VoiceOver's double-tap
    /// does - driving the production control rather than reaching past it into the view model.
    static func element(labeled label: String, in root: UIView) -> NSObject? {
        activate()

        var found: NSObject?
        walk(root) { node in
            guard node.isAccessibilityElement, node.accessibilityLabel == label else { return true }
            found = node
            return false
        }
        return found
    }

    /// The first accessibility element whose label satisfies `predicate`, so a test can reach an element
    /// whose label carries live-changing text (a countdown's "N seconds remaining") by matching its
    /// stable prefix - and then read its traits or value. Used by US-CC14 to assert the countdown ring
    /// carries `.updatesFrequently`.
    static func element(whereLabel predicate: (String) -> Bool, in root: UIView) -> NSObject? {
        activate()

        var found: NSObject?
        walk(root) { node in
            guard node.isAccessibilityElement, let label = node.accessibilityLabel, predicate(label) else { return true }
            found = node
            return false
        }
        return found
    }

    /// Attaches an assistive client and gives the run loop a turn to build the tree behind it.
    private static func activate() {
        _ = UIApplication.shared.accessibilityActivate()
        UIAccessibility.post(notification: .screenChanged, argument: nil)
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.5))
    }

    /// Depth-first over both halves of the hierarchy - the accessibility children a node vends and the
    /// UIKit subviews under it - visiting each node once. `visit` returns `false` to stop the walk.
    private static func walk(_ root: NSObject, _ visit: (NSObject) -> Bool) {
        var visited = Set<ObjectIdentifier>()
        var stopped = false

        func descend(_ node: NSObject) {
            guard !stopped, visited.insert(ObjectIdentifier(node)).inserted else { return }
            guard visit(node) else {
                stopped = true
                return
            }
            let count = node.accessibilityElementCount()
            if count != NSNotFound {
                for index in 0..<count where !stopped {
                    if let child = node.accessibilityElement(at: index) as? NSObject { descend(child) }
                }
            }
            if let view = node as? UIView {
                for subview in view.subviews where !stopped { descend(subview) }
            }
        }
        descend(root)
    }
}

/// Dismantles the windows `HostedSurface.host` created when the test that hosted them finishes, so no
/// suite has to remember to (and the ones that did not stop accumulating them on the app's scene).
private final class HostedWindowReaper: NSObject, XCTestObservation {
    func testCaseDidFinish(_ testCase: XCTestCase) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { HostedSurface.dismantleAllHostedWindows() }
        } else {
            DispatchQueue.main.sync {
                MainActor.assumeIsolated { HostedSurface.dismantleAllHostedWindows() }
            }
        }
    }
}
