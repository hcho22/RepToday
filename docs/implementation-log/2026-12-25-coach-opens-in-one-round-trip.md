# The Coach tab opens after one server answer, not two (2026-12-25)

The first time a Premium member opened the Coach tab after starting the app, it asked the server whether the account holds Premium, waited, and only then asked for the saved conversation, so two round trips passed before the conversation showed.
The second question needs nothing from the first: `coach:history` answers with the caller's own conversation whether or not the account holds Premium.

On a first load `CoachViewModel.load()` now reads StoreKit on the phone beside the Premium check, and when StoreKit says Premium it asks for the conversation at once.
The answer is used only after the server has said Premium.

- **What stays.** The server alone opens the Coach (ADR-0017), the age and account checks still come before any call, and a free account asks for no conversation.
- **Returning to the tab keeps its order.** The conversation is already on screen, so nobody waits, and a card answered or a message sent while the check is out would be undone by a conversation read before it.
- **It never waits for StoreKit.** If StoreKit has not answered when the server has, the conversation is asked for then, and the late StoreKit answer asks for nothing.
- **A lost answer.** An early request that fails is sent once more after the Premium check.
- **What it costs.** One more StoreKit read on the phone at each first load, and one unused `coach:history` call when the phone says Premium but the account turns out not to hold it.

The app's own `CoachViewModel`, compiled into a macOS program with stand-in services that take a set time per call, shows the conversation after about:

| Each call takes | Before | After |
| --- | --- | --- |
| 50 ms | 100 ms | 50 ms |
| 150 ms | 300 ms | 150 ms |
| 300 ms | 600 ms | 300 ms |
| 1,000 ms | 2,000 ms | 1,000 ms |

It makes two server calls either way.
How long the live calls take was not measured.
