# ADR-0030: Spoken coaching uses the built-in voice and keeps going when the phone is locked

- Status: Accepted (decided 2026-12-14). The voice with the app open is built (US-VC01...US-VC03), and so is keeping a session going with the phone locked (US-VL01, US-VL02); the locked case's real-iPhone checks are recorded in `artifacts/reports/US-VL01/validation.md`.

The continuous-circuit plan (US-CC10) ruled out spoken callouts so the app would not compete with music or VoiceOver, and the player pauses when the app leaves the screen.
We decided to add an audio-only voice, off until turned on, that lowers other audio, stays quiet under VoiceOver, and keeps the session running with the phone locked.
It uses the iPhone's built-in speech rather than recorded clips: it sounds synthetic, but it works offline and can say any move name, including one a user typed.

## Consequences

- With the voice on, leaving the app or locking the phone no longer pauses the session. With it off, the session pauses as before.
- Keeping a session alive in the background has to stay within App Store background-audio rules ("The app plays audible content in the background"). The locked-phone check proved on a real iPhone that this holds when the app keeps its audio session for the whole session and plays a soft clock tick every five seconds while off screen (`artifacts/reports/US-LC01/validation.md`). The tick is heard; keeping the app alive with silence was not tried, since no Apple text allows it. Only App Review shows whether Apple accepts it (VT-3.6).
- The member's music always wins (decided 2026-12-14, after the check). iOS gives the headphone and lock-screen play button only to an app that does not mix its sound with others, and mixing is what keeps music playing. So when other audio is playing as a voiced session starts or resumes, the session mixes with it and the button controls the music; the member unlocks to pause the workout. When nothing else is playing, the session takes the sound alone and the button pauses and resumes the workout. Music started during such a session interrupts it like a call: the workout pauses, and on resume it mixes with the music.
- A call or any other interruption pauses the session until the member resumes it, never by itself. iOS can stop the whole app around a call and report it only later, so the pause dates from the last moment the app ran.
