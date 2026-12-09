# US-SC05: Retire Variations - validation

The never-shipped Variation is deleted ([ADR-0027](../../../docs/adr/0027-thirty-minute-session-cap.md)): `StationRole.variation`, `Exercise.variationOf`, the slot (`variationStations`, `variationItem`, the `variationSlots` arithmetic), the `hasTrainerArt` parameter chain and `hasBundledTrainerArt`, the loader's two Variation rules and `ExerciseLibraryError` cases, the swap's Variation exclusion, and `VariationSlotTests`.
What was built is in `docs/implementation-log.md` ("The 30-minute session cap: engine, Variation retirement and the hinge rotation"); the unit coverage is the matching row of `docs/test-coverage.md`.

## The sweep

`git grep -n -i 'variationOf\|StationRole.variation\|\.variation\b' ios/` on the branch returns only the Different workout press's `ReadyViewModel.variation` (`SessionVariation`) and the two tests that pin the retirement:

```text
ios/RepToday/RepTodayTests/ExerciseLibraryTests.swift:49:        XCTAssertFalse(raw.contains("variationOf"), "the catalog carries no Variation")
ios/RepToday/RepTodayTests/ModelsTests.swift:175:    func testExerciseCarryingTheRetiredVariationOfKeyStillDecodes() throws {
ios/RepToday/RepTodayTests/ModelsTests.swift:176:        // ADR-0027 retired the Variation and its `variationOf` field. No shipped catalog entry ever carried
ios/RepToday/RepTodayTests/ModelsTests.swift:187:          "variationOf": "push_standard"
ios/RepToday/RepTodayTests/ReadyDifferentWorkoutTests.swift:96:        XCTAssertEqual(h.viewModel.variation.offeredExerciseIds, moves(original))
ios/RepToday/RepTodayTests/ReadyDifferentWorkoutTests.swift:141:        XCTAssertEqual(h.viewModel.variation, .none, "a new length starts from its default session")
ios/RepToday/RepTodayTests/ReadyDifferentWorkoutTests.swift:176:        XCTAssertEqual(h.viewModel.variation, .none, "starting a session ends the Different workout sequence")
ios/RepToday/RepTodayTests/ReadyDifferentWorkoutTests.swift:222:        XCTAssertEqual(h.viewModel.variation, .none)
ios/RepToday/RepTodayTests/ReadyDifferentWorkoutTests.swift:241:        XCTAssertEqual(viewModel.variation, .none, "the request rolls back to the one that built the shown session")
```

- `ExerciseLibraryTests.testTheShippingCatalogLoadsWithTheVariationRulesGone` loads the shipping catalog through the service's integrity check and asserts it carries no `variationOf`.
- `ModelsTests.testExerciseCarryingTheRetiredVariationOfKeyStillDecodes` decodes an exercise persisted with `"variationOf": "push_standard"` (synthesized decoding ignores the key), and `testALoggedExerciseWithoutARoleDecodesAndCountsForProgression` decodes a role-less log and pins `StationRole.allCases` to main, practice, core and recovery.

## Asset ledger

No asset was added or removed, so `docs/asset-attribution.md` needs no row.
