# Coming back on a later day shows that day (2026-12-30)

iOS can keep the app in memory overnight.
Coming back the next morning then neither launches it nor makes a tab appear again, and those were the only moments a screen loaded.
So Today could offer yesterday's Rest Day on a Training Day until the person switched tabs or the app was relaunched, and the Welcome Page stayed a day behind in the same way.
Progress' calendar stayed on the month it was opened in, so on the first of a month it marked no day as today.
- **What moved.** `View.followsCurrentDay` (`Utilities/CurrentDay.swift`) looks at the date each time the app comes to the front, and the three screens load again when it is a later day.
  A return on the same day leaves the screen as it was.
- **What Today drops.** The length picked and the Different workout presses are choices about one day, so a new day starts from the usual length and the default session, as a relaunch does.
  The Consistency Score is read again too, because a new day can start a new week.
- **What stays once per launch.** The `ready_screen_shown` event and the background check for a new program.
- **What it does not do.** Midnight passing with the app in front changes nothing until the app is left and opened again, so a session never changes under someone about to start it.
- **Evidence.** `NewDayOnReturnTests`, and one walk of the real app left at 9 in the evening of a Rest Day and opened again at 7 the next morning, its clock moved on in between: before the change it came back to "Rest Day", after it to "Push Day".
