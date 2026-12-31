# Learning a usual session length keeps newer changes (2026-12-30)

When the app opens it can learn a new usual session length in the background, from the sessions finished since it last looked.
It then saved the whole profile Today had read a moment earlier, with only the length changed.
An injury switched on in Settings, a focus area or another phone's change that arrived in between was undone, and the older copy was sent to the account too.
An earned Strength Phase survived, because a save never lowers the phase.

- **The rule.** `DeterministicSessionPolicyService.reprogram` hands the learning to `UserServiceProtocol.updateDuration(for:_:)`, which works on the stored length and writes that one field in one step, as `advancePhase(to:for:)` does for the phase.
- **What follows from it.** A length another phone learned in the meantime is learned from, not replaced.
  A profile erased in the meantime, by signing out or deleting the account, is no longer written back.
- **What did not change.** The length is still saved before the policy, whose date decides which sessions count next time, and the note on Today still names the new length.
- **Evidence.** `LearnedLengthSaveTests`.
