# Privacy manifest and App Privacy answers

Rep Today ships a privacy manifest, `ios/RepToday/RepToday/PrivacyInfo.xcprivacy`, at the root of the app bundle.
Apple's upload checks read it for the "required reason" APIs the app calls, and Xcode's privacy report combines it with the manifests of the SDKs the app links.
This page lists every declaration in it, why each is there, and the answers in App Store Connect's App Privacy section that must match it.

The manifest is an engineering reading of what the code does.
The App Privacy answers are entered by hand in App Store Connect, so the two only agree if whoever enters them follows the table below.
`PrivacyManifestGuardTests` fails the unit run if the manifest leaves the bundle, loses the UserDefaults declaration, or its collected data types, their Linked flags or their purposes differ from the list in the test.
The test does not read this page, so a change to that list must be made here by hand too.

## Wiring

XcodeGen adds every file under `ios/RepToday/RepToday/` to the app target, and treats a `.xcprivacy` file as a resource, so the manifest needs no entry of its own in `project.yml`.
After `xcodegen generate` it appears in the generated project's Copy Bundle Resources phase and lands at `RepToday.app/PrivacyInfo.xcprivacy`.
Moving it out of that folder, or excluding it, drops it from the app.

## Tracking

`NSPrivacyTracking` is `false` and `NSPrivacyTrackingDomains` is empty.
The app links no advertising or attribution SDK, never reads the advertising identifier, and shares no data with data brokers or advertisers.
Nothing the app sends is combined with other companies' data for advertising or measurement.

## Required-reason APIs

| Category | Reason | Why |
| --- | --- | --- |
| UserDefaults (`NSPrivacyAccessedAPICategoryUserDefaults`) | `CA92.1` | The app reads and writes its own settings and small state: `AppState` (onboarding, the telemetry opt-out, the per-install telemetry id, one-time notes), `ServiceContainer`, account deletion, sync and the legacy account move, Today's choices, reminders, StoreKit transaction bookkeeping and the session-completion telemetry. No App Group is shared with another app or extension, so `1C8F.1` does not apply. |

The other categories were looked for in the app's own Swift sources and are not used:

- File timestamp: no `creationDate`, `modificationDate`, `contentModificationDateKey`, `attributesOfItem` or `stat` call.
  The profile photo store reads and writes its files without reading their attributes.
- System boot time: no `systemUptime` or `mach_absolute_time`.
- Disk space: no `volumeAvailableCapacity*`, `systemFreeSize` or `statfs`.
- Active keyboards: no `activeInputModes`.

A later change that calls one of these must add its category and reason here and in the manifest.

## Collected data

"Collected" means it leaves the phone to Rep Today's servers (the Convex deployment and the Clerk account service) or to a provider acting for Rep Today (OpenAI, for the Coach).
Data that stays on the phone, or only in Apple Health, is not collected.
Accounts are for people 16 and over and the Coach for people 18 and over ([ADR-0026](adr/0026-age-rules-for-accounts-coach-and-premium.md)), so the types marked Linked are collected only from people 16 and over, and nothing goes to OpenAI for anyone under 18.
The age someone gives before signing in stays on the phone until they have an account.
Nothing is used for tracking.

| App Privacy category | Data type | Manifest key | Linked to the user | Purposes | What it is |
| --- | --- | --- | --- | --- | --- |
| Contact Info | Email Address | `EmailAddress` | Yes | App Functionality | The account's sign-in email (or Apple's private relay address), held by Clerk. |
| Contact Info | Name | `Name` | Yes | App Functionality | The name entered in onboarding, stored with the profile, and any name Apple or Google sign-in gives Clerk. |
| Identifiers | User ID | `UserID` | Yes | App Functionality | The Clerk user id that owns the account data; the Coach's abuse-prevention id sent to OpenAI is a one-way hash of it. |
| Health & Fitness | Fitness | `Fitness` | Yes | App Functionality, Analytics | Completed sessions, Outside Activities (some suggested from Apple Health workouts), Custom Workouts and the training program settings, synced to the account. When the user messages the Coach, recent sessions and activities, Custom Workouts, progress (Strength Phase and Consistency), usual session length, weekly goal and today's plan are sent to OpenAI; the training program settings are not. Session length and rated difficulty also go out in the anonymous usage events below. |
| Health & Fitness | Health | `Health` | Yes | App Functionality | Flagged injury areas, height and weight, stored with the profile. Only the injury areas are also sent to OpenAI for Coach replies; height and weight never are. |
| User Content | Photos or Videos | `PhotosorVideos` | Yes | App Functionality | The account's Clerk profile image: the profile photo the user sets, or the Google picture Clerk copies from a Google sign-in. |
| User Content | Other User Content | `OtherUserContent` | Yes | App Functionality | The Coach conversation, stored with the account and sent to OpenAI to write a reply. |
| Purchases | Purchase History | `PurchaseHistory` | Yes | App Functionality, Analytics | The Premium subscription's product, period end and original transaction id, kept with the account so the Coach can check Premium; the anonymous trial-started and subscribe usage events record a purchase, and the subscribe event names its product. |
| Other Data | Other Data Types | `OtherDataTypes` | Yes | App Functionality | Age (and, when it was given after setup, the date), sex, fitness level, Focus Areas, the stated reason for training and the move picked as a goal, stored with the profile. The age group (18 or over, or not; never the age), fitness level and Focus Areas are also sent to OpenAI for Coach replies. |
| Usage Data | Product Interaction | `ProductInteraction` | No | Analytics | The 13 anonymous usage events (onboarding, sessions, return days, paywall), sent unless the user turns them off in Settings. |
| Diagnostics | Performance Data | `PerformanceData` | No | Analytics | `generation_ms`, how long building today's session took, on the Ready Screen event. |
| Identifiers | Device ID | `DeviceID` | No | Analytics | The random per-install id the usage events carry. It is not the advertising identifier or `identifierForVendor`, never sent with the account, and replaced when the account is deleted. |

Two readings above are deliberately on the cautious side, and the captain decides them when entering the answers:

- The usage events are counted under Fitness and Purchase History as Analytics too.
  App Store Connect asks one Linked question per data type, so those two types read as linked for Analytics although the usage events themselves carry no account.
  Answering Analytics as not linked would need the type split, which App Store Connect does not allow.
- The per-install id is declared as a Device ID.
  It is app-scoped and random rather than a device identifier, but it does let the server group one install's events, so declaring it is the safer answer.

Deleting an account with Apple linked adds no collected type (ADR-0025).
Apple's one-time code goes from the phone to Rep Today's server and back to Apple, together with a check against the Apple user id Clerk already holds; it serves that one request and none of it is kept.

The usage endpoint and the account backend see the caller's IP address, as any server does; Rep Today's rate limiter keeps it for a few minutes to throttle abuse and derives no location from it.
Clerk does derive one for its own sign-in records, which is why Coarse Location appears below.

### Declared by the Clerk SDK

The app's manifest declares what Rep Today collects; Clerk's own manifest, shipped inside the app as `Clerk_ClerkKit.bundle/PrivacyInfo.xcprivacy`, declares what the sign-in service collects.
Xcode's privacy report and App Store Connect combine the two, so the App Privacy answers include Clerk's types as well:

| App Privacy category | Data type | Linked to the user | Purposes | Answer for Rep Today |
| --- | --- | --- | --- | --- |
| Location | Coarse Location | Yes | App Functionality | **Declare.** Clerk records the approximate location of each sign-in session, derived from its IP address. |
| Diagnostics | Other Diagnostic Data | Yes | App Functionality | **Declare.** Clerk records the device and client of each sign-in session. |
| Contact Info | Phone Number | Yes | App Functionality | **Do not declare**, as long as Rep Today's Clerk instance offers no phone-number sign-in and asks for no phone number (today it offers Apple, Google and email-code sign-in). Clerk's manifest lists it because other apps use phone sign-in; if phone sign-in is ever turned on, declare it. |

Name, Email Address, User ID and Photos or Videos, which Clerk's manifest also lists, are already in the table above with the same answers.
Clerk's SDK can also send development telemetry to Clerk; the app turns it off (`telemetryEnabled: false` in `ClerkAccountAuthService`), so it adds nothing.

## App Store Connect answers

In App Store Connect > the app > App Privacy:

1. "Do you or your third-party partners collect data from this app?": **Yes**.
2. Select each data type in the two tables above that is marked to declare, and nothing else.
3. For each, answer "linked to the user's identity" and the purposes exactly as the tables say.
4. For every type, "used for tracking purposes": **No**.

The earlier per-feature records (`artifacts/reports/accounts-m3/validation.md`, `artifacts/reports/coach-agent-m4/validation.md`, `artifacts/reports/profile-photo/validation.md`) agree with this table, except that this page adds Performance Data and Device ID for the usage events, Analytics as a second purpose of Fitness and Purchase History, and Clerk's Coarse Location and Other Diagnostic Data, and puts accepted Custom Workouts under Fitness where the Coach record puts them under Other User Content (both types are declared either way).
This page is the current answer.

## Privacy Policy

App Review can compare the published Privacy Policy with these answers, so the policy must cover what they declare.
Its source is `gtm/03-site/privacy.html`, published at `reptoday.app/privacy`.
It is the owner's own policy and no lawyer has reviewed it.

- [x] The Coarse Location and the device and client records Clerk keeps for each sign-in: section 4, "Location and device records Clerk keeps"; published.
- [x] The profile photo Clerk stores when the user sets one, or copies from a Google sign-in: section 3, "Your profile photo", and section 4; published.
- [ ] The finished text of 2026-12-03, with no draft wording: in the repository; publishing it needs the captain's approval.
  It states the age rules (13 without an account, 16 for an account, 18 for Premium and the Coach), so publish it with the app and server release that enforces them, not earlier.
  It also describes the Apple confirmation at account deletion (ADR-0025), so that step must be in the same or an earlier app and server release.

Not confirmed, so the policy does not state it: how long Clerk keeps these records and images, and what it keeps after a user is deleted.
Clerk's data processing terms, which the policy links, say it may store data anywhere it or its sub-processors have facilities.

## Third-party SDKs

The app links one Swift package product, Clerk's `ClerkKit` 1.7.1 (pinned in `project.yml`), statically.
It ships its own privacy manifest (above), which declares UserDefaults with `CA92.1` and no tracking.
`Package.resolved` also lists Nuke and PhoneNumberKit, but only Clerk's `ClerkKitUI` product uses them and the app does not link it, so neither is in the app.
Clerk is not on Apple's list of commonly used SDKs that need a signature, and it is a source package rather than a binary, so no signature applies.

## Checking a build

Xcode has no command-line privacy report.
To see the combined report: archive the app (`tools/archive-release.sh`, or Product > Archive), open Window > Organizer, select the archive, right-click it and choose Generate Privacy Report.
The PDF lists the app's manifest and `Clerk_ClerkKit.bundle`'s, and should match the tables on this page.
