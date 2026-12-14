# ADR-0030: Spoken coaching uses the built-in voice and keeps going when the phone is locked

- Status: Accepted (decided 2026-12-14). The voice is built with the app open (US-VC01...US-VC03); keeping a session going with the phone locked is not built.

The continuous-circuit plan (US-CC10) ruled out spoken callouts so the app would not compete with music or VoiceOver, and the player pauses when the app leaves the screen.
We decided to add an audio-only voice, off until turned on, that lowers other audio, stays quiet under VoiceOver, and keeps the session running with the phone locked.
It uses the iPhone's built-in speech rather than recorded clips: it sounds synthetic, but it works offline and can say any move name, including one a user typed.

## Consequences

- With the voice on, leaving the app or locking the phone no longer pauses the session. With it off, the session pauses as before.
- Keeping a session alive in the background has to stay within App Store background-audio rules. That is not yet shown to work and is checked on a real device before the rest is built on it.
