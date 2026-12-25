import XCTest
import SwiftUI
@testable import RepToday

/// The completion screen's summary card keeps each number on one line. A resumed session that finished
/// at 11 minutes showed "11" broken into "1" over "1" beside its sets count on a 393 pt phone at the default
/// text size, and at the largest non-accessibility size a sets count broke the same way on 375 pt and
/// 430 pt phones: the card shared its width evenly with the "You trained" column, whose flexibility
/// squeezed the numbers. This finishes a real resumed session on the production `ActiveSessionView` at
/// 11 minutes and 24 sets and asserts both stat tiles are one number line plus one unit line tall,
/// across the small, default and large phone widths and three text sizes. PNGs go to a temporary
/// directory unless `REPTODAY_EVIDENCE_DIR` or `REPTODAY_WRITE_EVIDENCE=1` sends them elsewhere.
@MainActor
final class CompletionStatWrapEvidenceTests: XCTestCase {

    private var window: UIWindow?

    private struct Phone {
        let size: CGSize
        /// The small phone is an iPhone SE (3rd generation): a 20 pt status bar, no home indicator.
        var safeArea: UIEdgeInsets? { size.width < 390 ? UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0) : nil }
    }

    private let phones = [
        Phone(size: CGSize(width: 375, height: 1600)),
        Phone(size: CGSize(width: 393, height: 1600)),
        Phone(size: CGSize(width: 430, height: 1600)),
    ]
    private let textSizes: [DynamicTypeSize] = [.large, .xxxLarge, .accessibility3]

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    private func labels() -> [String] {
        guard let root = window?.rootViewController?.view else { return [] }
        return AccessibilityTree.labels(in: root)
    }

    private func pump(until predicate: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate() { return true }
            HostedSurface.pump(for: 0.1)
        }
        return predicate()
    }

    /// A session of a warm-up stretch, 22 push-up sets and one plank set, started `minutes` ago and parked
    /// on the plank with everything before it done, so finishing logs `minutes` minutes and 24 sets
    /// covering strength and mobility - the shape of the resumed session the bug was found on.
    private func parkedOnTheLastSet(minutes: Int) async throws -> ActiveSessionState {
        let service = try MockExerciseService()
        func prescription(_ id: String, sets: Int, value: Int) async throws -> PrescribedExercise {
            let found = try await service.exercise(id: id)
            let exercise = try XCTUnwrap(found, "no \(id) in the offered catalog")
            return PrescribedExercise(
                id: UUID(), exercise: exercise, sets: sets,
                reps: exercise.isHold ? nil : value, durationSeconds: exercise.isHold ? value : nil,
                restSeconds: 15, role: .main
            )
        }
        let workout = Workout(
            id: UUID(), createdAt: Date(), shape: .blend, focusPillar: nil, requestedMinutes: 30, wasReturn: false,
            blocks: [
                WorkoutBlock(id: UUID(), title: "Warm-up", category: .mobility,
                             exercises: [try await prescription("mobility_cat_cow", sets: 1, value: 8)]),
                WorkoutBlock(id: UUID(), title: "Push Day", category: .strength,
                             exercises: [try await prescription("push_standard", sets: 22, value: 15)]),
                WorkoutBlock(id: UUID(), title: "Core", category: .strength,
                             exercises: [try await prescription("core_forearm_plank", sets: 1, value: 30)]),
            ],
            trainingDay: .push
        )
        let fresh = ActiveSessionState(fresh: workout)
        var completed: [UUID: [CompletedSet]] = [:]
        for slot in fresh.slots.dropLast() {
            let set = CompletedSet(reps: slot.prescription.reps, durationSeconds: slot.prescription.durationSeconds)
            completed[slot.prescription.id] = Array(repeating: set, count: slot.prescription.sets)
        }
        return ActiveSessionState(
            workout: fresh.workout, slots: fresh.slots, currentStepIndex: fresh.slots.count - 1, currentSet: 1,
            completedSets: completed, skippedStepIDs: [],
            startedAt: Date().addingTimeInterval(-Double(minutes) * 60 - 20), rest: nil
        )
    }

    /// The height of one line of `font` at `size`, as SwiftUI sets a custom font: scaled for its text
    /// style and rounded to a whole point.
    private func lineHeight(_ font: ThemeFont, at size: DynamicTypeSize) throws -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        let style = try XCTUnwrap(font.uiTextStyle)
        let pointSize = UIFontMetrics(forTextStyle: style).scaledValue(for: font.size, compatibleWith: traits).rounded()
        return try XCTUnwrap(UIFont(name: font.name, size: pointSize)).lineHeight
    }

    func testEachNumberStaysOnOneLine() async throws {
        for phone in phones {
            for textSize in textSizes {
                let variant = "\(Int(phone.size.width))-\(textSize)"
                let state = try await parkedOnTheLastSet(minutes: 11)
                window = nil
                let (_, hosted) = await HostedSurface.host(
                    ActiveSessionView(resuming: state, user: MockPersistence.sampleUser)
                        .environment(\.dynamicTypeSize, textSize),
                    size: phone.size, settleFor: 1.0, emulatingSafeArea: phone.safeArea
                )
                window = hosted
                let root = try XCTUnwrap(window?.rootViewController?.view)
                XCTAssertTrue(pump(until: { AccessibilityTree.element(labeled: "Finish session", in: root) != nil }, timeout: 10),
                              "\(variant): \(labels())")
                XCTAssertTrue(try XCTUnwrap(AccessibilityTree.element(labeled: "Finish session", in: root)).accessibilityActivate())
                XCTAssertTrue(pump(until: { self.labels().contains("11 minutes") }, timeout: 10), "\(variant): \(labels())")
                // Let the numbers finish counting up.
                HostedSurface.pumpUntilStill(upTo: 1.0, quietFor: ScreenStillness.arrival)

                let numberFont = phone.size.width < ActiveSessionView.narrowCompletionWidth
                    ? ActiveSessionView.narrowStatFont : ActiveSessionView.statFont
                let numberLine = try lineHeight(numberFont, at: textSize)
                let oneLineTile = numberLine + (try lineHeight(ActiveSessionView.statUnitFont, at: textSize))
                for label in ["11 minutes", "24 sets"] {
                    let tile = try XCTUnwrap(AccessibilityTree.element(labeled: label, in: root)?.accessibilityFrame,
                                             "\(variant): no \(label) tile; tree reads \(labels())")
                    // A number broken across lines adds a whole number line to its tile.
                    XCTAssertLessThan(tile.height, oneLineTile + numberLine / 2,
                                      "\(variant): \"\(label)\" is \(tile.height) pt tall, more than one number line over its unit")
                }

                HostedSurface.pumpUntilStill(upTo: 0.4)
                let image = HostedSurface.capture(root, size: phone.size, afterScreenUpdates: true)
                let path = try EvidenceOutput.write(image, named: "completion-11-minutes-\(variant).png",
                                                    for: EvidenceOutput.Story.completionStatWrap)
                print("COMPLETION STAT EVIDENCE: \(path)")
            }
        }
    }
}
