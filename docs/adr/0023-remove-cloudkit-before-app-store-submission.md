# ADR-0023: CloudKit is removed before App Store submission

- Status: Accepted (decided 2026-12-01); implemented 2026-12-01.
- Date: 2026-12-01
- Deciders: captain (2026-12-01)
- Completes: [ADR-0016](0016-clerk-accounts-convex-local-first.md) - its last consequence, which kept the iCloud mirror for a pre-account user's one-time import "until a later build".
- Relates to: `CONTEXT.md` -> "Account"; `artifacts/reports/accounts-m3/validation.md`.

## Context

ADR-0016 moved every user's data to their Rep Today account and kept one piece of iCloud: a pre-account user's first launch on an account build mirrored their private iCloud database once, so history that was only in iCloud reached the phone before the phone uploaded it.
That kept `NSPersistentCloudKitContainer`, the iCloud container entitlement, the push environment and the remote-notification background mode in the app, and account deletion also deleted the old iCloud zone.
The plan was to remove them once every TestFlight user had moved.

Rep Today is being prepared for App Store submission.
It has never been on the App Store, so few if any users still have history only in iCloud.
Apple does not allow Health data to be stored in iCloud, and a CloudKit-mirrored store that could hold workouts read from Health is a review-rejection risk.

## Decision

**The app no longer uses iCloud or CloudKit in any form; the upload window is treated as passed.**

1. The store is a plain `NSPersistentContainer` over the same two files (`RepToday.sqlite`, the Cloud configuration; `RepToday-Local.sqlite`, the Local one), the same model and the same options.
   Persistent history tracking and remote-change notifications stay on for the Cloud store: a store that tracked history opens read-only without it, and every Cloud store an earlier build wrote did.
   No history is purged; the mirror's bookkeeping tables stay in old stores, unread.
   The configuration keeps its name "Cloud".
2. A pre-account user's one-time move still runs, without the iCloud wait: after the one-time sign-in, everything on the phone is queued in the sync outbox and uploads.
   The stage that waited is renamed `queuingUpload` and keeps its persisted raw value (`importingFromICloud`), so an install that stopped there resumes there.
3. Account deletion no longer deletes the old iCloud zone: without the entitlement the app cannot reach it.
   The settings copy no longer says deletion reaches iCloud.
4. The entitlements lose `com.apple.developer.icloud-container-identifiers`, `com.apple.developer.icloud-services` and `aps-environment`, and `Info.plist` loses the `remote-notification` background mode.
   Nothing else used push: the Coach's reminders are local notifications (`UNCalendarNotificationTrigger`), which need neither.
   Sign in with Apple and HealthKit are unchanged.

## Consequences

- History that existed only in a user's iCloud, and never reached their phone or account, is no longer recoverable by the app (accepted by the captain).
- Rep Today data a user kept in iCloud from before accounts stays in their own private iCloud database until they remove it in the device's iCloud settings; the app cannot read or delete it, and the privacy policy says so.
- Upgrades keep every record: `CloudKitRemovalUpgradeTests` opens a store the build before wrote with the mirror on (a committed fixture, since only an entitled build can run the mirror) and one it wrote with the mirror off, and checks every record, the outbox, writability and history tracking.
- The iCloud container in the Apple Developer portal is left in place; unused, it is harmless.
- Restoring CloudKit later would reattach the same store files.
