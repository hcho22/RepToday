# No tap in the Coach waits for the server to note it (`CoachViewModelTests`)

`testNoTapWaitsForTheServerToNoteItsOutcome` leaves every outcome call unanswered and makes four choices: accept a workout, undo it, confirm a length for today and decline a rest.
Each tap finishes, the accepted workout can play, an applied card can be undone and no card stays busy.
The server is told without the tab being opened again, one choice at a time, and once it answers it holds the four outcomes once each in the order they were made.
The case fails when a tap awaits the server, when an outcome is sent only at the next load, and when a sending does not wait for the one before it or a load for the one under way.
The cases that read the server's outcomes straight after a choice load the conversation first, which waits for the sending.

`SpokenCoachingControlsTests.testAcceptAndPlayInTheCoachLeavesTheFirstLineWhole` hosts the Coach tab with the voice on, presses Review and accept and then Accept and play, and reads the voice: one line said, never stopped.
With the player opened while the sheet is still closing, it failed in two runs of three.
