# Typing to the Coach no longer redraws the conversation (2026-12-26)

The Coach's message box was part of the tab's own body, and SwiftUI redraws the whole view that reads a value when the value changes.
So every key rebuilt the whole conversation, and a suggested workout still waiting for an answer had its rows thrown away and made again each time.
- **What moved.** The field and Send, word for word, into `CoachComposer` in `Views/Coach/CoachView.swift`.
  The tab keeps the focus and the guard that lets one message out at a time.
  The conversation stays a plain stack, for the reason its comment gives.
- **What it saves.** Typing 42 characters rebuilt the conversation 42 times before and never after.
  On a fast Mac, in an optimised build of this screen around a stand-in view model, the main thread's work for a key (middle of three runs' medians) went from 18 ms to 4 ms at 60 messages and from 45 ms to 5 ms at 200.
  Two replies in five carried a card there, half of them workouts, all answered.
  With those cards still waiting for an answer it went from 26 ms to 4 ms and from 72 ms to 4 ms; without any card, from 8 ms to 4 ms at 200.
  So the gain depends on suggested workouts, and it was not measured on a phone.
- **What to keep.** The tab's body must not read the draft or `canSend`, or the cost comes back.
- **Evidence.** `CoachComposerTests`.
