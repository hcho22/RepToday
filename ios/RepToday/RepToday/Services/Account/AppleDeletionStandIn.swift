#if DEBUG
import Foundation

/// A Debug-only stand-in for the Apple step of account deletion (ADR-0025), so the real screens can be
/// walked in the Simulator, which has no Apple Account and - with the stand-in sign-in - no account backend.
/// `-RepTodayAppleDeletion <case>` makes deletion behave as if the server answered that way. Nothing is sent
/// anywhere.
///
/// It only ever acts with the stand-in sign-in, and is compiled out of Release.
enum AppleDeletionStandIn: String {
    static let launchArgument = "RepTodayAppleDeletion"

    /// The person confirms and Apple's access is ended.
    case ended
    /// The person confirms and the server could not end it.
    case notEnded
    /// The person closes Apple's sheet.
    case canceled
    /// Apple's real sheet; a code from it counts as ended.
    case sheet
    /// Deletion refuses to start, as it does with no connection.
    case offline

    static var active: AppleDeletionStandIn? {
        UserDefaults.standard.string(forKey: launchArgument).flatMap(AppleDeletionStandIn.init)
    }

    var confirmation: any AppleDeletionConfirming {
        self == .sheet ? AppleIDDeletionConfirmation() : Confirmation(code: self == .canceled ? nil : "stand-in")
    }

    var remote: any SyncRemote { Remote(standIn: self) }

    private struct Confirmation: AppleDeletionConfirming {
        let code: String?
        func authorizationCode() async -> String? { code }
    }

    private struct Remote: SyncRemote {
        let standIn: AppleDeletionStandIn
        func push(_ changes: [PendingSyncChange]) async throws { throw SyncRemoteError.unreachable }
        func pull(since: Int, limit: Int) async throws -> SyncPullPage { throw SyncRemoteError.unreachable }
        func deleteAccount(appleAuthorizationCode: String?) async throws -> RemoteAccountDeletion {
            if standIn == .offline { throw SyncRemoteError.unreachable }
            let ended = appleAuthorizationCode != nil && standIn != .notEnded
            return RemoteAccountDeletion(isComplete: true, appleAccessEnded: ended)
        }
    }
}
#endif
