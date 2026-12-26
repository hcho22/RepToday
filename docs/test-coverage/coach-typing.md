# Typing to the Coach (`CoachComposerTests`)

Types into the message box of the production `CoachTabView`, hosted in a real window.
Typing leaves every layer of the conversation in place, with a workout card still waiting for an answer on screen; the card is what shows a redraw, because a redraw replaces the layers of its rows.
Through a turn held open by a stand-in Coach, the draft follows what is typed, Send is on only when there is something to send, sending empties the box and puts the keyboard away, and "Coach is thinking", the message and then the reply appear.
A message the Coach refuses comes back to the box, and a draft cleared from outside empties it.
The first case fails when the box is drawn by the tab's own body.
