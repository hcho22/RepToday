# Feature map

Rep Today is an iOS app for iPhone and iPad.

Positions describe an iPhone held upright at the default text size.
On iPad, pop-up sheets may float instead of filling the width.
At the largest text sizes, side-by-side buttons stack.
`Code:` paths are under `ios/RepToday/RepToday/`.

## Main tabs
Where: the bar along the bottom of the main screens; on iPad it can sit at the top.
What: switch between Today, Coach, Progress and Profile, left to right.
Also called: tab bar, bottom bar.
Code: `Views/RootView.swift`

## Onboarding
Where: the first launch, or after signing out or deleting an account or data.
What: read four story screens, answer six question screens, then save the plan or skip.
Code: `Views/Onboarding/OnboardingView.swift`

### Progress bar
Where: across the top of every onboarding screen.
What: shows how far along you are; it is not a button.

### Continue
Where: the main button at the bottom; it reads "Get started" on the last story screen.
What: moves to the next screen.

### Back
Where: bottom left, beside Continue, on every screen but the first.
What: returns to the previous screen.

### Already have an account? Sign in
Where: just above Continue on the first screen only.
What: jumps to sign-in, to bring an existing plan back.

### Usage data note
Where: the small print above the buttons on the first screen.
What: says anonymous usage data is collected and links to the Privacy Policy.

### Story screens
Where: the first four screens.
What: explain what the app is, who it is for, how it works and what you build.
Code: `Views/Onboarding/OnboardingStorySteps.swift`

### The basics
Where: the first question screen.
What: enter a name, sex, age, height and weight.

### How active are you?
Where: the second question screen.
What: pick "Just starting", "Fairly active" or "Very active".
Also called: fitness level.

### Anything you want to build?
Where: the third question screen.
What: optionally pick body parts for extra attention.
Also called: Focus Areas.

### What's your why?
Where: the fourth question screen.
What: optionally write one line about your reason for training.

### A couple of specifics
Where: the fifth question screen.
What: say whether you sit 6+ hours most days, and pick areas to protect.

### How long do you usually have?
Where: the sixth question screen.
What: pick a usual session length of 5, 10, 15, 20 or 30 minutes.

### Save your plan
Where: the last onboarding screen.
What: sign in to save the plan to an account.

### Skip for now
Where: the bottom of Save your plan, beside Back.
What: starts using the app without an account.

## Sign-in
Where: Save your plan, Keep your history, or the sheet opened by Sign in, buying Premium or the Coach.
What: sign in to a Rep Today account.
Code: `Views/Account/AccountSignInPanel.swift`

### Continue with Apple, Google or email
Where: three stacked buttons, in that order.
What: signs in with that method; email sends a one-time code.

### How old are you?
Where: shown before the sign-in buttons when no age is known.
What: set an age with minus and plus; accounts need 16 and over.
Code: `Views/Account/AccountAgeViews.swift`

### You don't need an account
Where: replaces the sign-in buttons when the age is under 16.
What: Continue carries on without an account; "Contact us" opens the support page.
Code: `Views/Account/AccountAgeViews.swift`

### This account already has a plan
Where: after signing in to an account that already holds a plan.
What: combine it with this device's sessions, use a different account, or choose "Not now".

### This phone saves to another account
Where: after signing in to a different account from the one this device already uses.
What: sign in to the right account or, where offered, erase this device's data.

### Close
Where: the X in the top-left corner of the sign-in sheet.
What: goes back without signing in.
Code: `Views/Account/AccountSignInSheet.swift`

## Keep your history
Where: full screen at launch, once, for someone who used the app before accounts existed.
What: sign in, or tap "Skip for now" at the bottom.
Also called: account offer.
Code: `Views/Account/AccountOfferView.swift`

## Welcome Page
Where: full screen each time the app starts fresh, before Today.
What: see which day it is, such as Push Day or Rest Day.
Code: `Views/Welcome/WelcomePageView.swift`

### This cycle
Where: the card below the day's name.
What: shows the Push, Pull, Legs and Rest order and which are done; it is not a button.
Also called: cycle strip.

### Let's go
Where: the large button at the bottom.
What: opens Today.

## Today
Where: the first tab.
What: see today's session, change its length and start it.
Also called: Ready Screen, Home.
Code: `Views/Ready/ReadyView.swift`

### Day header
Where: the top of the screen.
What: names the day and how many minutes the session runs.

### Day mark
Where: the colored shape in the top-right corner.
What: stands for the kind of day; it is not a button.

### Pick up where you left off
Where: a card under the header, only when a session was left unfinished.
What: Resume continues that session; Discard throws it away.
Also called: resume card.

### From Apple Health
Where: a card under the header, only when Apple Health suggestions are on and find a workout.
What: "Add it" logs the workout; Ignore stops suggesting it.
Also called: Health suggestion.
Code: `Views/Ready/OutsideActivityViews.swift`

### Plan change note
Where: a card with a spark icon under the header, only when the plan has just changed.
What: says what changed; it is not a button.

### Classics note
Where: a card under the header, shown once to some existing users.
What: says sessions now focus on the classics; "Got it" closes it.

### Session length
Where: the row of "5 min" to "30 min" buttons.
What: rebuilds today's session to fit that time.
Also called: duration chips, length chips.

### Different workout
Where: the outlined button under the session lengths.
What: builds another session of the same length with other moves.

### Consistency Score card
Where: between Different workout and the exercise list.
What: shows your score and best run; it is not a button.

### Exercise list
Where: the Warm-Up, training day and Cooldown cards further down.
What: lists each move with its sets and reps or time; the rows are not buttons.

### Outside activity
Where: the last card on Today, below the exercise list.
What: lists recent workouts done outside the app; tap one to edit it.
Code: `Views/Ready/OutsideActivityViews.swift`

### Log outside activity
Where: the button at the bottom of the Outside activity card.
What: opens the Log activity sheet.
Code: `Views/Ready/OutsideActivityViews.swift`

### Start
Where: the large button fixed at the bottom, just above the tabs.
What: starts today's session in the workout player.

### My workouts
Where: under Start, once you have Premium or a saved workout; on a rest day, a row of its own below Train anyway.
What: opens the workouts you built or the coach wrote.
Code: `Views/MyWorkouts/MyWorkoutsView.swift`

## Today on a rest day
Where: the first tab on a Rest Day or Day Off.
What: rest, do a short stretch, or train anyway; there are no session lengths or Start button.
Also called: Rest Day screen.
Code: `Views/Ready/ReadyView.swift`

### Recovery
Where: the filled button in the middle of the screen.
What: starts a five-minute stretch; the day still counts as rest.

### Train anyway
Where: directly under Recovery.
What: builds the next training day's session instead of resting.

## My workouts
Where: the sheet opened by My workouts on Today.
What: play, change or delete a saved workout, or build a new one; a finished one counts as an outside activity.
Also called: saved workouts, own workouts, Custom Workouts.
Code: `Views/MyWorkouts/MyWorkoutsView.swift`

### Play
Where: the filled button on each workout's card.
What: starts it in the workout player.

### Edit
Where: beside Play.
What: opens the workout builder; without Premium, opens the Premium screen.

### Delete
Where: the bin at the top right of each card.
What: deletes the workout after a confirmation.

### Build a workout
Where: the large button at the bottom.
What: opens the workout builder; without Premium, opens the Premium screen.

### Close
Where: top left.
What: returns to Today.

## Workout builder
Where: the sheet opened by "Build a workout" or Edit, titled "New workout" or "Edit workout".
What: name a workout and choose its steps.
Code: `Views/Coach/CustomWorkoutEditorView.swift`

### Name
Where: the text box at the top.
What: names the workout; left empty, it becomes "My workout".

### Steps and Edit
Where: the list in the middle, and Edit at the top right.
What: tap a step to change, swap or remove it; Edit reorders and removes steps.

### Add a movement
Where: under the steps.
What: picks a move from the app's searchable list.

### Type a move
Where: under "Add a movement".
What: adds a move of your own with reps or time; it shows as text, with no picture.

### Save workout
Where: the large button at the bottom, once there is a step.
What: saves it to My workouts.

### Cancel
Where: top left.
What: closes without saving, after a confirmation if you changed something.

## Log activity
Where: the sheet opened by Log outside activity; it is titled "Edit activity" for a saved one.
What: record a run, ride, hike, swim, row, climb or other workout.
Code: `Views/Ready/OutsideActivityViews.swift`

### Activity tiles
Where: the grid at the top.
What: pick the kind of workout.

### When, Duration and Distance
Where: the rows under the tiles; Distance shows only for some kinds.
What: set the time, the length in steps of 5 minutes, and an optional distance.

### Suggest from Apple Health
Where: below the rows on a new activity, while suggestions are off.
What: turns on Apple Health workout suggestions.

### Delete activity
Where: the red button below the rows, only when editing.
What: deletes the activity after you confirm.

### Cancel and Save
Where: Cancel is top left and Save is top right.
What: close without saving, or save the activity.

## Workout player
Where: full screen after Start, Resume, Recovery, or Play on a Custom Workout or in My workouts.
What: follow the session as it counts down and moves on by itself.
Also called: player, active session.
Code: `Views/ActiveSession/ActiveSessionView.swift`

### End session
Where: the X in the top-left corner.
What: leaves the session; a session from Today can be resumed there.

### Session progress
Where: the segmented bar between the X and the pause button.
What: shows how far through the session you are; it is not a button.

### Spoken coaching
Where: the speaker button left of Pause, only for a Premium user.
What: turns the voice that names each move and counts you down on or off.
Also called: voice, speaker button.
Code: `Services/SpokenCoaching/`

### Pause and Resume
Where: the round button in the top-right corner, while a timer runs.
What: freezes the timer, then continues it.

### Exercise pictures
Where: the large card under the top bar; on the left on iPad held sideways.
What: your Trainer shows the Start and End of the move.
Also called: pose card.
Code: `Views/ActiveSession/ExerciseIllustration.swift`

### Move name and target
Where: under the pictures, with the target, such as "4 × 15", beside it.
What: names the move and its sets and reps or time.

### Round or set counter
Where: the "Round 1 of 4" line with dots, above the timer.
What: shows which round or set you are on; it is not a button.

### Timer
Where: the big numbers with a bar beneath them.
What: counts down the current set or hold.
Code: `Views/ActiveSession/WorkoutTimerView.swift`

### Done
Where: the large button at the bottom during a timed set of reps.
What: ends the set early and moves on.

### Stop hold and Start hold
Where: the same large button, during a held move.
What: stops the hold without recording it, or starts it again.

### + More time
Where: the first small button under the large one, while a timer runs.
What: adds 15 seconds.

### Swap
Where: the small two-arrow button under the large one; not on a Custom Workout.
What: replaces this move with a similar one; it is off while a hold runs.

### Complete set
Where: the small check button beside Skip, on held moves only.
What: records the set without the timer.
Also called: Finish exercise or Finish session, its labels on the last set.

### Skip
Where: the last small button under the large one, on the right.
What: skips this move for the rest of the session.

## Rest screen
Where: appears by itself in the player between sets and moves.
What: rest and see what is next; it reads "Switch sides" between the sides of a stretch.
Also called: rest overlay.
Code: `Views/ActiveSession/ActiveSessionView.swift`

### Next move
Where: the name and pictures below the rest timer; on the left on iPad held sideways.
What: shows the next move and its round; it is not a button.

### +15s
Where: bottom left.
What: adds 15 seconds of rest.

### Skip rest
Where: bottom right.
What: ends the rest now.

## Choose your Trainer
Where: a card over the player, once, when no Trainer is known.
What: pick the Male or Female Trainer who shows each move.
Code: `Views/ActiveSession/TrainerChoiceView.swift`

## Your session drives itself
Where: a card over the player before the first session.
What: explains the hands-free player; "Got it" starts the session.
Also called: first-run explainer.
Code: `Views/ActiveSession/ContinuousCircuitExplainerView.swift`

## Session complete
Where: full screen when a session ends, headed "You showed up."
What: see the minutes, sets and areas trained.
Also called: completion screen, "You showed up" screen.
Code: `Views/ActiveSession/ActiveSessionView.swift`

### How did that feel?
Where: three buttons under the summary card.
What: rate the session "Too easy", "Just right" or "Too hard".

### Any you couldn't finish?
Where: below the rating, only after choosing "Too hard".
What: tap the moves you could not finish.

### Done
Where: the large button at the bottom.
What: closes the session and returns to where it was started.

## Coach
Where: the second tab.
What: chat with the AI coach; it needs Premium, an account and age 18 or over.
Code: `Views/Coach/CoachView.swift`

### Coach preview
Where: the whole tab for someone without Premium.
What: shows an example chat.
Also called: coach upsell.

### See Premium plans
Where: the large button near the bottom of the Coach preview.
What: opens the Premium screen.

### Restore purchases
Where: under See Premium plans.
What: looks for a Premium subscription you already bought.

### Already on Premium? Sign in
Where: the last button on the Coach preview, when signed out.
What: opens sign-in.

### The coach is for people 18 and over
Where: the whole tab for someone under 18.
What: says the Coach is for adults; a subscriber can tap "Manage subscription".

### Coach notice
Where: the middle of the tab when the chat cannot open, such as offline or signed out.
What: says why, usually with one button to fix it.

### How the coach uses your data
Where: a panel at the bottom of the tab before the first chat.
What: "I understand" opens the chat; "Not now" sends nothing.
Also called: data disclosure.
Code: `Views/Coach/CoachDataDisclosureView.swift`

### Conversation
Where: the middle of the tab; your messages are on the right and the coach's on the left.
What: read the chat.

### Quick questions
Where: the sideways-scrolling row above the message box, such as "Write me a workout".
What: sends that question to the coach.
Also called: quick actions.

### Message the coach
Where: the text box at the bottom.
What: type a message.

### Send
Where: the round button to the right of the message box.
What: sends the message.

### Suggestion card
Where: in the chat, under the coach's message.
What: Confirm applies the change, "Not now" turns it down, and Undo reverses it where possible.
Also called: proposal card.
Code: `Views/Coach/CoachProposalCards.swift`

### Custom Workout card
Where: in the chat, when the coach writes a workout.
What: "Review and accept" opens it for changes; once accepted, Play starts it.
Code: `Views/Coach/CoachProposalCards.swift`

### Injury offer
Where: a card at the end of the chat after you mention a sore area.
What: opens Areas to protect with that area ready to save, or "Not now".
Code: `Views/Coach/CoachInjuryOfferView.swift`

## Custom Workout review
Where: the sheet opened by "Review and accept"; its title is the workout's name.
What: change the workout before accepting it.
Code: `Views/Coach/CustomWorkoutEditorView.swift`

### Cancel and Edit
Where: Cancel is top left and Edit is top right.
What: close without accepting, or reorder and remove steps.

### Steps
Where: the list in the middle.
What: tap a step to change it; swipe it right to swap the move.

### Edit step
Where: the sheet opened by tapping a step.
What: change sets, reps or time, and rest, or swap or remove the step.

### Swap movement
Where: the searchable list opened by swapping a step.
What: pick a different move.

### Accept
Where: bottom left.
What: saves the workout without starting it.

### Accept and play
Where: bottom right.
What: saves the workout and starts it.

## Progress
Where: the third tab.
What: look back at your training; before the first session it shows one short note and, for Premium, the goal.
Code: `Views/Progress/ProgressTabView.swift`

### Consistency Score
Where: the big number at the top, with session and minute totals below it.
What: shows how steadily you have trained.

### Your goal
Where: the card below the score, for Premium; below the note before the first session.
What: "Pick a goal" chooses one harder move; the card then shows the moves left, the next checkpoint and an estimated date.
While your recent sessions held no core work and the goal needs it, the card says core work comes in sessions of 15 minutes or longer instead of a date.
"Change goal" picks another or removes it.
It never changes your sessions.
Also called: Goal Plan.
Code: `Views/Progress/GoalPlanCard.swift`, `Services/Progress/GoalPlan.swift`

### Your climb to Strength
Where: the next card, until you earn the Strength Phase.
What: shows how close you are to earning it.
Until Core clears, its row says Core needs a session of 15 minutes or longer.
A line you have never trained says Not started yet, as it does in Where you stand.

### Foundations note
Where: at the top of Your climb to Strength, shown once to some existing users.
What: explains the foundations changed; "Got it" closes it.

### Consistency over time
Where: the line chart below the climb.
What: shows your score week by week.

### Session calendar
Where: the month card below the chart.
What: marks the days you trained; the arrows at its top right change the month.

### How you're balanced
Where: below the calendar.
What: shows your mix of strength and mobility.

### Where you stand
Where: below How you're balanced.
What: shows your current move in each foundation.

### The ladder you're climbing
Where: below Where you stand.
What: shows the moves behind and ahead of you; they cannot be picked.
Also called: progression map.

### Your bests
Where: below the ladder.
What: lists your best week, set and hold.

### Go deeper with Premium
Where: the last card, for an adult without Premium.
What: opens the Premium screen.
Also called: Premium upsell.

### Deeper analytics
Where: the end of the tab, for Premium.
What: shows your strength journey, movement patterns, weekly volume and how sessions felt.

## Premium
Where: the sheet opened from the Coach preview, the Progress tab, the Spoken coaching row in Settings, or Build and Edit in My workouts.
What: read what Premium adds - a goal plan, your own workouts, spoken coaching, the Coach and the deeper view - then compare and buy a plan.
Also called: paywall.
Code: `Views/Paywall/PaywallView.swift`

### Close
Where: the X in the top-left corner.
What: closes the sheet without buying.

### Plan buttons
Where: the filled cards below the list of benefits, one for each plan.
What: buys that plan; someone signed out signs in first.

### Restore purchases
Where: fixed at the bottom; the result appears just above it.
What: brings back a subscription you already bought.

### Terms of Use and Privacy Policy
Where: the links at the end of the scrolling part.
What: open those pages in the browser.

## You've earned the Strength Phase
Where: full screen, once, when the app opens after you earn it.
What: says what opens up; "Keep climbing" closes it.
Also called: graduation screen.
Code: `Views/Progress/StrengthGraduationRevealView.swift`

## Launch notices
Where: pop-up alerts over the app, each shown only when it applies.
What: say what is left after deleting an account, or that accounts are for people 16 and over.
Also called: "One more step", "Deletion under way".
Code: `Views/RootView.swift`

## Profile
Where: the fourth tab.
What: set a photo and open Account or Settings.
Code: `Views/RootView.swift`

### Profile photo
Where: the round picture with a camera badge, top left.
What: take, choose or remove a photo.
Also called: avatar.
Code: `Views/Profile/ProfilePhotoViews.swift`

### Account
Where: the first row.
What: opens the Account screen.

### Settings
Where: the second row.
What: opens the Settings screen.

## Move and scale
Where: full screen after taking or choosing a profile photo.
What: drag and pinch the photo, then tap "Use Photo" or Cancel at the bottom.
Also called: photo crop.
Code: `Views/Profile/ProfilePhotoViews.swift`

## Account
Where: Profile, then Account.
What: see who is signed in and whether everything is saved.
Code: `Views/Settings/AccountView.swift`

### Sign in
Where: below the two status cards, when signed out; not shown under 16.
What: opens sign-in.

### Open Settings
Where: below the two status cards, only for a signed-in user under 16.
What: opens Settings, to sign out or delete the account.

### Erase this phone's Rep Today data
Where: below the two status cards, only while the account is being deleted.
What: erases the app's data from this device after you confirm.

## Settings
Where: Profile, then Settings.
What: change privacy, training and account choices.
Code: `Views/Settings/SettingsView.swift`

### Share anonymous usage data
Where: the first switch, under Privacy.
What: turns anonymous usage data on or off.
Also called: telemetry opt-out.

### Privacy Policy
Where: under Privacy, below the switch.
What: opens the privacy policy in the browser.

### How the coach uses your data
Where: under AI Coach.
What: explains what the coach sends; it is not a button.

### Reminders
Where: below the AI Coach text.
What: opens the Reminders screen.

### Focus Areas
Where: the first row under Training.
What: opens the Focus Areas screen.

### Suggest Apple Health workouts
Where: the switch under Training.
What: turns Apple Health suggestions on Today on or off.

### Spoken coaching
Where: under the Workouts heading.
What: turns the workout voice on or off for a Premium user; for a free user it is marked Premium and opens the Premium screen.

### Areas to protect
Where: under Training safety.
What: opens the Areas to protect screen.

### Trainer
Where: under the Trainer heading.
What: opens a menu to switch between the Male and Female Trainer.

### Sign In or Sign Out
Where: the first row under Account, near the bottom; Sign In is not shown under 16.
What: signs in, or signs out after you confirm.

### Delete Account
Where: the red row at the very bottom.
What: permanently deletes the account and its data after you confirm.
Also called: Delete My Data, its label when signed out.

## Reminders
Where: Settings, then Reminders.
What: see, change and delete training reminders.
Code: `Views/Settings/RemindersView.swift`

### Reminder row
Where: one for each reminder.
What: tap it to edit, use its switch to turn it on or off, or swipe left to delete.

### Add reminder
Where: the last row, with a plus sign.
What: opens a new reminder.

### Reminder editor
Where: the sheet opened by a reminder or Add reminder.
What: set the time and days, then tap Save at top right; a saved reminder can be deleted here.

## Focus Areas
Where: Settings, then Focus Areas.
What: pick body parts for extra attention, then tap "Save changes" at the bottom.
Code: `Views/Settings/FocusAreasView.swift`

## Areas to protect
Where: Settings, then Areas to protect; or the Coach's injury offer.
What: switch on sore areas to work around, then tap "Save changes" at the bottom.
Also called: injury flags.
Code: `Views/Settings/InjuryFlagsView.swift`
