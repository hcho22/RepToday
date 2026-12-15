# US-LC01 validation - a voice that keeps going on a locked iPhone

**Result: it works on the one iPhone tested.**
A throwaway app spoke a scripted 30-minute cue timeline on a locked iPhone in Low Power Mode, with music playing.
All 91 cues started, and every cue spoken while locked was within 0.08 seconds of its time.

The throwaway app is not part of this repository.

## Setup

- iPhone 13 Pro (iPhone14,2), iOS 27.2.1, built-in speaker, built-in English voice.
- Cue times follow a session: 90 cues over 30 minutes plus a closing line, with gaps of up to 60 seconds between cues.
- The app logged when each cue was due and when it started, whether the phone was locked, and any moment it was not running.

## Results

| Test | What was run | Result |
| --- | --- | --- |
| VT-1.1 Locked run | Not run for 30 minutes in normal power mode. The call run below held 3 min 54 s locked in normal mode, with 13 of 13 cues within 0.08 s. | Not run on its own. Inferred from VT-1.3, see "Limits". |
| VT-1.2 Interruption | 7-minute run, music playing, one phone call. | Recorded, see "What a call does". |
| VT-1.3 Low Power Mode | 30-minute run, music playing, phone locked. | Passed. 91 of 91 cues started. Worst while locked 0.080 s. iOS never stopped the app. |

In the 30-minute run the phone was unlocked once, for about 16 seconds, 23 minutes in.
The longest unbroken locked stretch was 22 min 45 s.
The battery reading was 60% at both ends; that reading is coarse, so this shows only that the drain was small.

## The technique

- The app declares the `audio` background mode and uses the `.playback` session category with `.mixWithOthers`.
- An audio engine runs for the whole session and plays a soft clock tick every 5 seconds between cues, so the app always has audible content.
- Two ways of speaking were alternated, and both worked while locked:
  - `AVSpeechSynthesizer.speak` with `usesApplicationAudioSession = false`. Worst start 0.025 s. iOS lowers and restores other audio by itself. This is the simpler one.
  - Speech rendered to a buffer and played through the engine. Worst start 0.080 s. The app has to lower and restore other audio itself.
- A main-queue timer and a SwiftUI `Timer.publish` both kept their normal rate while locked.
- Keeping the app running with only silence between cues was not tested and is not proposed.

## Apple's rules relied on

- App Review Guideline 2.5.4 (page last updated October 16, 2026): "Multitasking apps may only use background services for their intended purposes: VoIP, audio playback, location, task completion, local notifications, etc."
- Background modes documentation, audio: "The app plays audible content in the background."
- `AVAudioSession.Category.playback` documentation: "To continue playing audio when your app transitions to the background (for example, when the screen locks), add the `audio` value to the UIBackgroundModes key".
- `duckOthers` documentation: "Ducking begins when you activate your app's audio session and ends when you deactivate the session."

No Apple text was found that allows or forbids silence between cues, which is why the tick is audible.
Only an App Store or TestFlight external review shows whether Apple accepts this use (VT-3.6).

## What a call does

- The app was stopped completely, not only silenced. Its timers did not run and 5 of 22 cues were missed.
- iOS delivered the interruption notice 41 seconds after the app had stopped, when it next let the app run.
- When the call ended iOS said the app should resume. The app restarted its own audio 0.2 seconds later, with the phone still locked.
- The missed cues were not replayed. Every later cue was on time.

For the session player, the moment to pause from is the last moment the app ran, not the moment the notice arrives.

## Limits

- One phone and one iOS version.
- VT-1.1 is inferred: Low Power Mode is taken to be the stricter case. Apple does not state this.
- The log shows sound leaving the app or speech starting. Nobody confirmed hearing every cue of the 30-minute run. VT-3.1 is done by ear.
- It is not known when the phone began to ring in the call run. The person remembers a ring of a few seconds, but the app had stopped 41 seconds before the notice. The later 30-minute run passed the same point without a stop, so a longer ring is the likely cause. VT-3.4 should log the call's own start and end.
- Headphones and Bluetooth were not tested.

## Conflict found in the plan

US-VC03 asks that the voice never stops music.
US-VL02 asks that headphone and lock-screen play/pause pauses the session.
Apple's WWDC22 session 110338 says that to be eligible for those controls "your apps AVAudioSession must be configured with a non-mixable category and category option", and mixing is what keeps music playing.
So both cannot hold while another app is playing music.
This was read, not tested on a device.

Decided after this finding (2026-12-14): music wins.
A voiced workout never stops the member's music; while music plays, the headphone and lock-screen button controls the music and the member unlocks to pause the workout.
With nothing else playing, the button pauses and resumes the workout.
US-VL02 in the PRD and ADR-0030 record this.
