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

    /// The longest a freshly hosted surface is given to finish its asynchronous layout, draw and `.task`
    /// work. Deliberately generous: it is a ceiling for a loaded machine, not a target, and a surface
    /// that is still sooner (`ScreenStillness`) is handed back then.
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

    /// Hosts `view` at `size` in a real key window and returns it laid out, drawn and settled: as soon as
    /// it is still, or after `settleFor` when it never is.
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
    ///
    /// An `async` test gets the overload below, which lets the surface's own `.task` run.
    static func host<V: View>(
        _ view: V, size: CGSize, settleFor interval: TimeInterval = settleInterval,
        style: UIUserInterfaceStyle = .dark, level: UIUserInterfaceLevel = .base,
        emulatingSafeArea safeArea: UIEdgeInsets? = nil, file: StaticString = #fileID, line: UInt = #line
    ) -> (host: UIHostingController<V>, window: UIWindow) {
        let (host, window) = present(view, size: size, style: style, level: level)
        if let safeArea {
            let deadline = Date().addingTimeInterval(insetInterval)
            while !insetsAreKnown(host), Date() < deadline { turn() }
            emulate(safeArea, on: host)
        }
        if !pumpUntilStill(upTo: interval, quietFor: ScreenStillness.arrival, in: window) {
            reportStillChanging(after: interval, file: file, line: line)
        }
        layOut(host)
        return (host, window)
    }

    /// The same for an `async` test, whose body is itself a main-actor job: no other main-actor work runs
    /// until it suspends, so a surface that loads in a `.task` would show its spinner for the whole wait.
    /// This one suspends while it waits.
    static func host<V: View>(
        _ view: V, size: CGSize, settleFor interval: TimeInterval = settleInterval,
        style: UIUserInterfaceStyle = .dark, level: UIUserInterfaceLevel = .base,
        emulatingSafeArea safeArea: UIEdgeInsets? = nil, file: StaticString = #fileID, line: UInt = #line
    ) async -> (host: UIHostingController<V>, window: UIWindow) {
        let (host, window) = present(view, size: size, style: style, level: level)
        if let safeArea {
            let deadline = Date().addingTimeInterval(insetInterval)
            while !insetsAreKnown(host), Date() < deadline { await suspend() }
            emulate(safeArea, on: host)
        }
        if await !settleUntilStill(upTo: interval, quietFor: ScreenStillness.arrival, in: window) {
            reportStillChanging(after: interval, file: file, line: line)
        }
        layOut(host)
        return (host, window)
    }

    /// Puts `view` on screen in a key window of its own, laid out once.
    private static func present<V: View>(
        _ view: V, size: CGSize, style: UIUserInterfaceStyle, level: UIUserInterfaceLevel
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
        layOut(host)
        return (host, window)
    }

    private static func layOut(_ host: UIViewController) {
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
    }

    /// The longest the device's own insets are waited for. A device that has none never reports any.
    private static let insetInterval: TimeInterval = 0.2

    /// The device's insets are only known once the hosted view has laid out on screen.
    private static func insetsAreKnown(_ host: UIViewController) -> Bool {
        host.view.safeAreaInsets != .zero && host.view.safeAreaInsets == host.view.window?.safeAreaInsets
    }

    /// Adds the difference between the emulated insets and the device's (negative where the device's is
    /// larger), which leaves exactly the emulated ones.
    private static func emulate(_ safeArea: UIEdgeInsets, on host: UIViewController) {
        let device = host.view.safeAreaInsets
        host.additionalSafeAreaInsets = UIEdgeInsets(
            top: safeArea.top - device.top, left: safeArea.left - device.left,
            bottom: safeArea.bottom - device.bottom, right: safeArea.right - device.right
        )
        layOut(host)
    }

    /// A surface that spins or loads for the whole wait is still read, as it always was; the line says
    /// which one cost it.
    private static func reportStillChanging(after interval: TimeInterval, file: StaticString, line: UInt) {
        print("HostedSurface: \(file):\(line) was not still after \(interval) s")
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

    /// Spins the main run loop until the hosted surface is still, or for `interval` if it never is, and
    /// returns whether it is.
    ///
    /// For the moment after a test has seen the state it waited for, when a transition may still be
    /// running. To show that nothing happens over a stretch of time, use `pump(for:)`.
    @discardableResult
    static func pumpUntilStill(
        upTo interval: TimeInterval = settleInterval, quietFor quiet: TimeInterval = ScreenStillness.motion,
        in window: UIWindow? = nil
    ) -> Bool {
        guard let window = window ?? hostedWindows.compactMap(\.window).last(where: { !$0.isHidden }) else { return true }
        var stillness = ScreenStillness(window, quietFor: quiet)
        let deadline = Date().addingTimeInterval(interval)
        while Date() < deadline {
            turn()
            if stillness.isStill() { return true }
        }
        return false
    }

    /// `pumpUntilStill` for an `async` test: it suspends, so the surface's own main-actor work runs.
    @discardableResult
    static func settleUntilStill(
        upTo interval: TimeInterval = settleInterval, quietFor quiet: TimeInterval = ScreenStillness.motion,
        in window: UIWindow? = nil
    ) async -> Bool {
        guard let window = window ?? hostedWindows.compactMap(\.window).last(where: { !$0.isHidden }) else { return true }
        var stillness = ScreenStillness(window, quietFor: quiet)
        let deadline = Date().addingTimeInterval(interval)
        while Date() < deadline {
            await suspend()
            if stillness.isStill() { return true }
        }
        return false
    }

    /// One turn of the main run loop, short enough to be a look at the surface.
    private static func turn() {
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(ScreenStillness.look))
    }

    /// `turn` for an `async` test. A cancelled test stops waiting at its next deadline.
    private static func suspend() async {
        try? await Task.sleep(for: .seconds(ScreenStillness.look))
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
    ///
    /// It suspends for as long as the condition took to check. One that reads the accessibility tree of a
    /// screen still loading holds the main actor for up to a second, and the load comes back to it many times.
    static func settle(
        until condition: () -> Bool, timeout: TimeInterval = settleInterval,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        var asked = Date()
        while !condition() {
            guard Date() < deadline else {
                return XCTFail(
                    "Timed out after \(timeout)s waiting for the hosted surface to settle", file: file, line: line
                )
            }
            try await Task.sleep(for: .seconds(max(0.01, Date().timeIntervalSince(asked))))
            asked = Date()
        }
    }
}

/// Reads the accessibility tree of a hosted surface: what VoiceOver would speak, and the elements it
/// would activate.
///
/// SwiftUI only builds its accessibility tree once an assistive client is attached, so a test process
/// has to ask for one first; without the activation below the hierarchy comes back empty and an
/// assertion over it silently passes on a screen that speaks nothing at all.
///
/// Every read waits until the screen is still (`ScreenStillness`), up to `readInterval`. While a transition
/// runs, an element can report where it was before or where it is going, and two elements read at different
/// moments can appear to overlap.
@MainActor
enum AccessibilityTree {

    /// The longest a read waits for a screen that keeps changing or a tree that is still empty.
    private static let readInterval: TimeInterval = 1

    /// Whether a test in this process has asked for a tree yet. SwiftUI keeps building one from then on.
    private(set) static var isRequested = false

    /// Every accessibility label in `root`, in traversal order - the strings VoiceOver reads as the
    /// user swipes down the screen.
    static func labels(in root: UIView) -> [String] {
        elements(in: root).compactMap(\.accessibilityLabel)
    }

    /// Every string VoiceOver would speak in `root` - each element's label *and* its hint, in
    /// traversal order.
    ///
    /// `labels(in:)` cannot answer "is this sentence announced once?", because a sentence attached
    /// to one element as a label and to another as a hint is spoken twice while appearing once in
    /// the labels. Counting over both is what makes that duplication assertable.
    static func spokenStrings(in root: UIView) -> [String] {
        elements(in: root).flatMap { [$0.accessibilityLabel, $0.accessibilityHint].compactMap(\.self) }
    }

    /// Every accessibility element in `root`, in traversal order, so a test can read where each one sits
    /// (its `accessibilityFrame`) and not only what it says. A test that looks up several labels on a
    /// surface it is not changing reads this once and looks them up in the result.
    static func elements(in root: UIView) -> [NSObject] {
        request()
        let deadline = Date().addingTimeInterval(readInterval)
        var stillness = (root as? UIWindow ?? root.window).map { ScreenStillness($0, quietFor: ScreenStillness.motion) }
        while true {
            RunLoop.main.run(mode: .default, before: min(deadline, Date().addingTimeInterval(ScreenStillness.look)))
            let isStill = stillness?.isStill() ?? true, isLate = Date() >= deadline
            guard isStill || isLate else { continue }
            let elements = currentElements(in: root)
            if isLate || !elements.isEmpty { return elements }
        }
    }

    /// The element carrying `label`, so a test can activate it exactly the way VoiceOver's double-tap
    /// does - driving the production control rather than reaching past it into the view model.
    static func element(labeled label: String, in root: UIView) -> NSObject? {
        element(whereLabel: { $0 == label }, in: root)
    }

    /// The first accessibility element whose label satisfies `predicate`, so a test can reach an element
    /// whose label carries live-changing text (a countdown's "N seconds remaining") by matching its
    /// stable prefix - and then read its traits or value. Used by US-CC14 to assert the countdown ring
    /// carries `.updatesFrequently`.
    static func element(whereLabel predicate: (String) -> Bool, in root: UIView) -> NSObject? {
        elements(in: root).first { $0.accessibilityLabel.map(predicate) ?? false }
    }

    /// Where the running countdowns sit in `window` right now, from the tree as it is: whether the screen
    /// is still depends on this, so it cannot wait for that.
    ///
    /// iOS gives a spinner the same `.updatesFrequently` trait, and a spinner means the opposite, that the
    /// screen is not ready. A countdown is the one that says a number.
    static func countdownFrames(in window: UIWindow) -> [CGRect] {
        request()
        return currentElements(in: window)
            .filter { $0.accessibilityTraits.contains(.updatesFrequently) }
            .filter { $0.accessibilityLabel?.contains(where: \.isNumber) ?? false }
            .map { window.convert($0.accessibilityFrame, from: nil) }
    }

    /// Attaches an assistive client, without which SwiftUI builds no tree. The tree follows on a later
    /// turn of the run loop.
    private static func request() {
        isRequested = true
        _ = UIApplication.shared.accessibilityActivate()
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    /// The elements under `root` right now, depth-first over both halves of the hierarchy - the
    /// accessibility children a node vends and the UIKit subviews under it - each once.
    private static func currentElements(in root: UIView) -> [NSObject] {
        var visited = Set<ObjectIdentifier>()
        var elements: [NSObject] = []

        func descend(_ node: NSObject) {
            guard visited.insert(ObjectIdentifier(node)).inserted else { return }
            if node.isAccessibilityElement { elements.append(node) }
            let count = node.accessibilityElementCount()
            if count != NSNotFound {
                for index in 0..<count {
                    if let child = node.accessibilityElement(at: index) as? NSObject { descend(child) }
                }
            }
            if let view = node as? UIView {
                for subview in view.subviews { descend(subview) }
            }
        }
        descend(root)
        return elements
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
