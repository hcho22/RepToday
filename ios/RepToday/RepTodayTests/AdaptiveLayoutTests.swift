import SwiftUI
import XCTest
@testable import RepToday

/// How screens use a display bigger than a phone's, and what their words call the device.
@MainActor
final class AdaptiveLayoutTests: XCTestCase {

    // MARK: Session layout

    func testPhoneSizesKeepThePhonesSession() {
        for size in [CGSize(width: 375, height: 647), CGSize(width: 402, height: 780), CGSize(width: 440, height: 870),
                     CGSize(width: 375, height: 490), CGSize(width: 520, height: 400)] {
            let layout = SessionLayout(width: size.width, height: size.height)
            XCTAssertEqual(layout.arrangement, .phone, "\(size)")
            XCTAssertEqual(layout.contentWidth, size.width - 2 * Theme.Spacing.screenMargin)
            XCTAssertLessThanOrEqual(layout.maxStageHeight, ExerciseDemoView.height)
            XCTAssertNil(layout.timerSize(bodyHeight: 500, wordsHeight: 0))
        }
    }

    func testAnUnmeasuredSessionIsAPhones() {
        let layout = SessionLayout(width: .infinity, height: .infinity)
        XCTAssertEqual(layout.arrangement, .phone)
        XCTAssertEqual(layout.maxStageHeight, ExerciseDemoView.height)
    }

    func testIPadSizesGrowTheSession() throws {
        let cases: [(CGSize, SessionLayout.Arrangement)] = [
            (CGSize(width: 1032, height: 1332), .column), (CGSize(width: 1376, height: 988), .sideBySide),
            (CGSize(width: 744, height: 1089), .column), (CGSize(width: 1133, height: 700), .sideBySide),
        ]
        for (size, arrangement) in cases {
            let layout = SessionLayout(width: size.width, height: size.height)
            XCTAssertEqual(layout.arrangement, arrangement, "\(size)")
            XCTAssertLessThanOrEqual(layout.contentWidth, size.width - 2 * Theme.Spacing.screenMargin)
            XCTAssertGreaterThan(layout.maxStageHeight, ExerciseDemoView.height, "the Trainer grows at \(size)")
            let timer = try XCTUnwrap(layout.timerSize(bodyHeight: size.height - 230, wordsHeight: 200))
            XCTAssertGreaterThan(timer, 132, "the timer grows at \(size)")
            XCTAssertLessThan(timer * 2.2, layout.wordsWidth, "its last seconds fit at \(size)")
        }
    }

    /// A short, wide window has little height: the timer shrinks to stay beside the Trainer.
    func testAShortWindowShrinksTheTimer() {
        let layout = SessionLayout(width: 1000, height: 490)
        XCTAssertEqual(layout.arrangement, .sideBySide)
        XCTAssertEqual(layout.timerSize(bodyHeight: 240, wordsHeight: 160), SessionLayout.timerSizeRange.lowerBound)
    }

    // MARK: Readable column

    func testTheColumnIsThePhonesMarginUntilTheScreenIsWider() {
        XCTAssertEqual(ReadableColumn.sideMargin(in: 402), Theme.Spacing.screenMargin)
        XCTAssertEqual(ReadableColumn.sideMargin(in: 1032), (1032 - Theme.Spacing.readableWidth) / 2)
    }

    func testScreenColumnCapsAndCentersItsContent() {
        func frame(in width: CGFloat) -> CGRect {
            var measured = CGRect.zero
            _ = HostedSurface.host(
                Color.clear
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { measured = $0 }
                    .screenColumn(),
                size: CGSize(width: width, height: 600)
            )
            return measured
        }
        let phone = frame(in: 402)
        XCTAssertEqual(phone.minX, 20, accuracy: 0.5)
        XCTAssertEqual(phone.width, 362, accuracy: 0.5)
        let pad = frame(in: 1032)
        XCTAssertEqual(pad.width, Theme.Spacing.readableWidth, accuracy: 0.5)
        XCTAssertEqual(pad.midX, 516, accuracy: 0.5)
    }

    // MARK: Wording

    func testWordsNameTheDevice() {
        XCTAssertEqual(DeviceWording(isPad: false).phone, "phone")
        XCTAssertEqual(DeviceWording(isPad: false).iPhone, "iPhone")
        XCTAssertEqual(DeviceWording(isPad: true).phone, "iPad")
        XCTAssertEqual(DeviceWording(isPad: true).iPhone, "iPad")
        XCTAssertEqual(DeviceWording.current.isPad, UIDevice.current.userInterfaceIdiom == .pad)
    }

    /// No sentence names the phone outright: on an iPad it would be wrong.
    func testNoSourceLineWritesThePhoneIntoItsWords() throws {
        let app = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("RepToday")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != "DeviceWording.swift" }
        XCTAssertGreaterThan(files.count, 100, "the scan is looking in the wrong place")
        let phrase = try NSRegularExpression(pattern: #"\b(?:(?:this|that|your|the|next) (?:i?phone)|iPhone)\b"#, options: .caseInsensitive)
        var offenders: [String] = []
        for file in files {
            for (index, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                // Words only: what follows a `//` (that is not a URL's) is a comment.
                let words = line.replacingOccurrences(of: #"(^|\s)//.*$"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"DeviceWording\.current\.\w+"#, with: "", options: .regularExpression)
                if phrase.firstMatch(in: words, range: NSRange(words.startIndex..., in: words)) != nil {
                    offenders.append("\(file.lastPathComponent):\(index + 1)")
                }
            }
        }
        XCTAssertEqual(offenders, [], "use DeviceWording.current so an iPad reads \"iPad\"")
    }
}
