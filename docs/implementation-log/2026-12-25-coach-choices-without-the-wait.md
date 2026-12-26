# A choice in the Coach no longer waits for the server (2026-12-25)

Confirm, Not now, Undo and Accept and play save the choice on the phone first, then tell the server so the next Coach turn knows it.
The tap used to last until the server had answered: Undo stayed locked, Today was not rebuilt and the player did not open.

`CoachViewModel.record` now keeps the outcome and hands it to a task instead of awaiting it, so a tap ends once the phone has saved the change.
Each sending waits for the one before it, so the server still hears of an apply before its undo, and `loadHistory` waits for the last one before it sends what is still owed and reads the conversation.
Resending an outcome the server missed, dropping one it refuses for good, and showing owed outcomes over a reloaded history are unchanged, and so is the backend.

Time from the tap in the app, on an iPhone 17 simulator with iOS 27 and a stand-in server that takes a set time to answer:

| One server call takes | What | Before | After |
| --- | --- | --- | --- |
| 0 ms | Undo unlocks after Confirm | 41 ms | 12 ms |
| 0 ms | The player starts to appear | 631 ms | 636 ms |
| 1,000 ms | Undo unlocks after Confirm | 1,029 ms | 11 ms |
| 1,000 ms | The player starts to appear | 1,096 ms | 626 ms |

The review sheet closes before the player appears, which hides about the first half second, so only a slower call makes Accept and play feel different.

With a call slower than that, a person could also tap Play on the card while Accept and play was still waiting.
The late answer then closed the player and opened it again, with the countdown running on behind it.
That no longer happens, because Accept and play opens the player itself.

One fault is older than this change and now shows with slow calls too.
A player that opens while the review sheet is still closing appears, goes and appears again within about 20 ms, and going stops the spoken coaching.
With the voice on (it is off by default), the first line ("Next: Standard Push-Up, 10 reps. Go.") is therefore cut off as it starts.
Before, that happened with calls of 0 and 300 ms and not with one of 1,000 ms; now it happens with all three.
The repair belongs in `CoachTabView`, which should open the player once the sheet has closed.
