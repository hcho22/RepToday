import Foundation
#if DEBUG
import CallKit
#endif

/// A Debug build's record of what the locked-phone voice did, for the real-iPhone checks (VT-3.1 to VT-3.5):
/// each line said, the tick, the headphone button, interruptions, the screen coming and going and a call's
/// own start and end, with the step, set and seconds left at each pause, resume, departure and return. One
/// JSON object per line in `Documents/session-audio-log.jsonl`, copied off the phone after a run. A Release
/// build records nothing.
enum SessionAudioDiagnostics {
    /// `details` is never evaluated in a Release build, so describing the session costs it nothing.
    static func log(_ event: String, _ details: @autoclosure () -> [String: String] = [:]) {
        #if DEBUG
        let at = Date()
        let details = details()
        writer.async {
            var record = details
            record["event"] = event
            record["at"] = String(format: "%.3f", at.timeIntervalSince1970)
            guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
            if let handle = try? FileHandle(forWritingTo: file) {
                handle.seekToEndOfFile()
                handle.write(data + Data("\n".utf8))
                try? handle.close()
            } else {
                try? (data + Data("\n".utf8)).write(to: file)
            }
        }
        #endif
    }

    /// Start recording calls, so a call's own start and end sit beside the interruption iOS reports.
    static func watchCalls() {
        #if DEBUG
        DispatchQueue.main.async { _ = callWatcher }
        #endif
    }

    #if DEBUG
    private static let writer = DispatchQueue(label: "com.reptoday.session-audio-log")
    private static let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("session-audio-log.jsonl")
    private static let callWatcher = CallWatcher()

    private final class CallWatcher: NSObject, CXCallObserverDelegate {
        private let observer = CXCallObserver()

        override init() {
            super.init()
            observer.setDelegate(self, queue: nil)
        }

        func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
            let state = call.hasEnded ? "ended" : call.hasConnected ? "connected" : call.isOutgoing ? "dialing" : "ringing"
            SessionAudioDiagnostics.log("call", ["state": state])
        }
    }
    #endif
}
