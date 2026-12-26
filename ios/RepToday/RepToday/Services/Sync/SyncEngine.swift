import Foundation

/// Where the device last read the account's changes up to (`sync:pull`'s cursor), kept per account.
protocol SyncCursorStore: Sendable {
    func cursor() -> Int
    func setCursor(_ cursor: Int)
    func reset()
}

/// The cursor in `UserDefaults`, cleared with the account.
struct DefaultsSyncCursorStore: SyncCursorStore, @unchecked Sendable {
    // `UserDefaults` is thread-safe; the wrapper only holds the reference and a key.
    private let defaults: UserDefaults
    static let key = "Sync.pullCursor"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func cursor() -> Int { defaults.integer(forKey: Self.key) }
    func setCursor(_ cursor: Int) { defaults.set(cursor, forKey: Self.key) }
    func reset() { defaults.removeObject(forKey: Self.key) }
}

/// Brings back the plan and history an account already holds, for a device that has just signed in
/// to it (US-AU02). `SyncEngine` is the implementation; onboarding depends only on this.
protocol AccountRestoring: Sendable {
    /// Replaces the device's synced records with everything the account holds. Returns the kinds of
    /// record found. A restore that fails leaves no synced records behind, so nothing from one account
    /// can stay on a device that goes on to sign in to another.
    func restoreFromAccount() async throws -> Set<SyncRecordType>
    /// Erases whatever a restore wrote, for a user who goes on without an account: nothing of an account
    /// they tried may stay on the phone, where it could later upload to another one. Sends nothing.
    func discardRestoredRecords() async throws
}

/// Says whether an account already holds records of its own, before a device that has its own plan
/// links to it (`AccountLinker`). `SyncEngine` is the implementation.
protocol AccountPlanChecking: Sendable {
    func accountHoldsRecords() async throws -> Bool
}

/// What one sync cycle did.
struct SyncReport: Equatable, Sendable {
    /// Outbox entries settled by uploading (or because there was nothing to upload).
    var uploaded = 0
    /// Pulled records that changed the device's store.
    var applied = 0
    /// Records still waiting after the cycle.
    var pending = 0
    /// The kinds of record pulled.
    var pulledTypes: Set<SyncRecordType> = []
}

/// One sync cycle over the outbox and the account (M3, US-AU03): upload everything waiting, then pull
/// whatever changed on the account since the cursor. When the upload's answer shows that nothing else
/// had changed since the cursor, the pull could only return what was just sent, so the cursor moves
/// past it instead.
///
/// Uploading first means a pulled record can only replace a local one that is not waiting (or is
/// older), the same newest-wins rule the account applies. Every step is safe to interrupt: an outbox
/// entry is removed only after the account confirmed it (and only if it did not change meanwhile),
/// and the cursor moves only past records this device has saved - so a cycle killed at any point resumes
/// with nothing lost and nothing duplicated (the account's upsert is keyed by record id).
///
/// Cycles never overlap: a request while one runs joins it.
actor SyncEngine: AccountRestoring, AccountPlanChecking {
    private let store: any SyncStore
    /// The linked account's backend.
    private let remote: any SyncRemote
    /// The backend as the session just signed in to, before the device links to it. Only ever read from.
    private let unlinkedRemote: any SyncRemote
    private let cursorStore: any SyncCursorStore
    private let pushBatchSize: Int
    private let pullPageSize: Int
    /// Bounds one cycle, so a device whose records keep changing still finishes a cycle.
    private let maxRoundsPerCycle: Int
    private var running: Task<SyncReport, Error>?

    init(
        store: any SyncStore,
        remote: any SyncRemote,
        cursorStore: any SyncCursorStore,
        unlinkedRemote: (any SyncRemote)? = nil,
        pushBatchSize: Int = 25,
        pullPageSize: Int = 100,
        maxRoundsPerCycle: Int = 40
    ) {
        self.store = store
        self.remote = remote
        self.unlinkedRemote = unlinkedRemote ?? remote
        self.cursorStore = cursorStore
        self.pushBatchSize = pushBatchSize
        self.pullPageSize = pullPageSize
        self.maxRoundsPerCycle = maxRoundsPerCycle
    }

    /// Runs one cycle, or joins the one already running.
    @discardableResult
    func sync() async throws -> SyncReport {
        if let running {
            return try await running.value
        }
        let task = Task { try await self.runCycle() }
        running = task
        defer { running = nil }
        return try await task.value
    }

    /// Waits for a running cycle to end, whatever its outcome.
    func waitForIdle() async {
        _ = try? await running?.value
    }

    /// Pulls everything the account holds into an emptied store, from the start - how a device that
    /// has just signed in to an existing account during onboarding, holding no data of its own, gets
    /// that account's plan and history back. Returns the kinds of record the account held. Whatever an
    /// earlier or a failed restore wrote is erased, so a partly restored account never stays behind.
    func restoreFromAccount() async throws -> Set<SyncRecordType> {
        await waitForIdle()
        try await store.eraseSyncedRecords()
        cursorStore.reset()
        do {
            return try await pullAll(from: unlinkedRemote).types
        } catch {
            try? await store.eraseSyncedRecords()
            cursorStore.reset()
            throw error
        }
    }

    func discardRestoredRecords() async throws {
        await waitForIdle()
        try await store.eraseSyncedRecords()
        cursorStore.reset()
    }

    /// Whether the account just signed in to holds any record. Reads one, and writes nothing anywhere.
    func accountHoldsRecords() async throws -> Bool {
        let page = try await unlinkedRemote.pull(since: 0, limit: 1)
        return !page.records.isEmpty || page.hasMore
    }

    /// The first step of linking a phone that already has a plan (ADR-0024): reads everything the
    /// account holds onto the phone before anything is uploaded, the account's plan winning
    /// (`SyncApplyRule.accountPlanWins`). Safe to repeat after an interruption.
    /// `finish` is part of the same run, so `waitForIdle` waits for it too.
    func combineWithAccount(
        finish: @escaping @Sendable (SyncReport) async throws -> Void = { _ in }
    ) async throws -> SyncReport {
        await waitForIdle()
        let task = Task {
            let report = try await self.runCombine()
            try await finish(report)
            return report
        }
        running = task
        defer { running = nil }
        return try await task.value
    }

    private func runCombine() async throws -> SyncReport {
        var report = SyncReport()
        cursorStore.reset()
        var hasMore = true
        while hasMore {
            let pulled = try await pullAll(from: remote, rule: .accountPlanWins)
            report.applied += pulled.applied
            report.pulledTypes.formUnion(pulled.types)
            hasMore = pulled.hasMore
        }
        return report
    }

    private func runCycle() async throws -> SyncReport {
        var report = SyncReport()
        let pushed = try await pushAll()
        report.uploaded = pushed.settled
        if !pushed.leftNothingToPull {
            let pulled = try await pullAll(from: remote)
            report.applied = pulled.applied
            report.pulledTypes = pulled.types
        }
        report.pending = try await store.pendingCount()
        return report
    }

    /// Uploads the outbox in batches until it is empty or the round budget is spent. `leftNothingToPull`
    /// is whether the last upload's answer showed that the account holds nothing this device has not seen.
    private func pushAll() async throws -> (settled: Int, leftNothingToPull: Bool) {
        var settled = 0
        var leftNothingToPull = false
        for _ in 0..<maxRoundsPerCycle {
            try Task.checkCancellation()
            let batch = try await store.pendingChanges(limit: pushBatchSize)
            guard !batch.isEmpty else { break }
            let uploadable = batch.filter { $0.content != nil }
            if !uploadable.isEmpty {
                if let result = try await remote.push(uploadable),
                   result.serverSeq - result.applied == cursorStore.cursor() {
                    cursorStore.setCursor(result.serverSeq)
                    leftNothingToPull = true
                } else {
                    leftNothingToPull = false
                }
            }
            try await store.acknowledge(batch.map {
                SyncAcknowledgement(type: $0.type, recordId: $0.recordId, revision: $0.revision)
            })
            settled += batch.count
            if batch.count < pushBatchSize {
                break
            }
        }
        return (settled, leftNothingToPull)
    }

    /// Pulls every page after the cursor, saving each page before moving the cursor past it.
    private func pullAll(
        from remote: any SyncRemote,
        rule: SyncApplyRule = .newestWins
    ) async throws -> (applied: Int, types: Set<SyncRecordType>, hasMore: Bool) {
        var applied = 0
        var hasMore = false
        var types: Set<SyncRecordType> = []
        var since = cursorStore.cursor()
        for _ in 0..<maxRoundsPerCycle {
            try Task.checkCancellation()
            let page = try await remote.pull(since: since, limit: pullPageSize)
            applied += try await store.apply(page.records, rule: rule)
            types.formUnion(page.records.map(\.type))
            since = max(since, page.cursor)
            cursorStore.setCursor(since)
            hasMore = page.hasMore
            if !hasMore {
                break
            }
        }
        return (applied, types, hasMore)
    }
}
