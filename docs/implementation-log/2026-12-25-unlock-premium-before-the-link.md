# Premium unlocks as soon as Apple confirms (2026-12-25)

After Apple confirmed a purchase or a restore, the Premium screen sent the signed purchase to the account server, waited for the answer, and only then switched Premium on and closed.
What Progress, My workouts and the voice in Settings sell is all on the phone, and the record of US-CA02 says the unlock never waits on that link.
- **What changed.** Opened from those three places, the screen unlocks first and links afterwards, in the same step it always did (`PaywallViewModel.purchase`, `restore`).
  The usage event for a purchase is also recorded before the link.
- **What stays.** Opened from the Coach, the screen still links first.
  The Coach asks the server for Premium, so unlocking earlier would close the screen onto the free preview.
  The link is still sent once per purchase or restore and is still best-effort: when it fails, the Coach links again when it opens.
  Apple's confirmation, the age and sign-in checks and the server's Premium rule are untouched.
- **What it saves.** With a stand-in store and a local server that takes 150, 300 or 1,000 ms a call, the time from paid to unlocked was one call each time (157 to 163, 304 to 313 and 1,003 to 1,013 ms) and is now under 1 ms.
  With a server that never answers the link it was 30.5 seconds, the request's time limit, and is now under 1 ms.
  Those delays are chosen, not measured on a phone, and Apple's own steps are not in them.
- **Accepted.** Someone who buys elsewhere and opens the Coach before the link lands sees the preview a moment longer while the Coach links by itself, which costs one more call.
- **Evidence.** `PaywallAccountLinkTests` ([coverage](../test-coverage/unlock-before-the-account-link.md)).
