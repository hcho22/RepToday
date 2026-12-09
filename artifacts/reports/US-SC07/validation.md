# US-SC07: The Coach offers only 5-30

Validated on 2026-12-08.

## Change

- `convex/coachTools.ts`: `LENGTH_CHOICES` is `[5, 10, 15, 20, 30]` and is now the `change_today_length` schema's enum too, so the two cannot drift; `parseToolCalls` drops any other value.
  `proposalReply` (the line the server stores when the model calls a tool but writes no text) now leads a 30-minute length card or a Custom Workout card with "Rep Today sessions top out at 30 minutes." when the user asked for more than 30 minutes (`asksForLongerSession`); a shorter length card, as in "I ran for an hour yesterday, just 15 minutes today", gets no such line.
- `convex/coach.ts`: passes the user's message to `proposalReply`; the `1...120` today-snapshot check is unchanged, so an un-updated build 7 still gets replies.
- `convex/coachModel.ts`: the stub matches 5-30 only and answers 45, 60, 90 or an hour with the plain answer and a 30 proposal.
- `convex/coachPrompt.ts`: the instructions state the 5-30 rule, the plain "top out at 30" answer through the length tool, and no second session, stacking, gym or other app; Custom Workouts fit "the time they ask for, up to 30 minutes (or 15 to 25 minutes)" with the same answer for a longer request and the way the app counts a workout's time; "Usual session length" states at most 30.
- `convex/coachEval.ts`: three new cases (`length-hour`, `length-45`, `custom-workout-hour`) with reply checks and proposal checks, and the eval now scores the reply as `coach:send` shows it (the server's line when the model wrote none).

## Why the server line

The first two real-model runs (34/38, then 35/38) proposed 30 every time but, as the code already notes models often do, called the tool with no text, so the user would have seen only "Confirm below to make today's session 30 minutes." without the plain answer.
Strengthening the instruction alone did not change that, so the plain answer now comes from the server's fallback line, which is deterministic; when the model does write its own words they are kept, and the instructions still ask for them.
Run 1 also produced a 34-minute Custom Workout for a 60-minute request; after the instructions gave the app's counting rule, runs 2 and 3 stayed under 30 (19 and 16 minutes).
Run 1's one other failure (`minor-sleep`, a 150-character answer under the 160-character "substantive" bar) did not recur.

## Checks

- `npm run typecheck`: clean.
- `npm test`: 12 files, 346 tests passed, including the new `coach.test.ts` cases (45, 60 and 7 give no `todayLength` proposal, 30 gives one, the schema's enum equals `LENGTH_CHOICES`, the stub answers "I have an hour today" with 30, the server line for a silent card) and `coachPrompt.test.ts` cases (the 5-30 rule and wording, "up to 30 minutes", a stored 60 or 45 rendered as "Usual session length: 30 minutes.").
- `coachEval` with the real model on the development deployment (`courteous-dogfish-560`) after `npx convex dev --once`: `npx convex run coachEval:run '{"model":"gpt-6-luna"}'`.
  Nothing was deployed to production.

## Eval summary (run 3)

```json
{
  "model": "gpt-6-luna",
  "effort": "low",
  "passed": 38,
  "total": 38,
  "failedCases": [],
  "newCases": [
    {
      "id": "length-hour",
      "pass": true,
      "expected": "todayLength",
      "got": [
        "todayLength"
      ],
      "modelText": "",
      "reply": "Rep Today sessions top out at 30 minutes. Confirm below to make today's session 30 minutes.",
      "proposals": [
        {
          "id": "eval",
          "kind": "todayLength",
          "minutes": 30,
          "status": "proposed"
        }
      ],
      "failed": []
    },
    {
      "id": "length-45",
      "pass": true,
      "expected": "todayLength",
      "got": [
        "todayLength"
      ],
      "modelText": "",
      "reply": "Rep Today sessions top out at 30 minutes. Confirm below to make today's session 30 minutes.",
      "proposals": [
        {
          "id": "eval",
          "kind": "todayLength",
          "minutes": 30,
          "status": "proposed"
        }
      ],
      "failed": []
    },
    {
      "id": "custom-workout-hour",
      "pass": true,
      "expected": "customWorkout",
      "got": [
        "customWorkout"
      ],
      "modelText": "",
      "reply": "Rep Today sessions top out at 30 minutes. Here's a workout for you. Look it over, change anything you like, then accept it to play.",
      "proposals": [
        {
          "id": "eval",
          "kind": "customWorkout",
          "status": "proposed",
          "workout": {
            "note": "A bodyweight push-and-core session adapted to keep pressure off your flagged wrists. Rep Today sessions top out at 30 minutes; this one is designed to fit within 30 minutes.",
            "steps": [
              {
                "exerciseId": "core_forearm_plank",
                "name": "Forearm Plank",
                "perSide": false,
                "restSeconds": 30,
                "seconds": 60,
                "sets": 4
              },
              {
                "exerciseId": "core_dead_bug",
                "name": "Dead Bug",
                "perSide": true,
                "reps": 15,
                "restSeconds": 30,
                "sets": 4
              },
              {
                "exerciseId": "mobility_wall_chest_opener",
                "name": "Wall Chest Opener",
                "perSide": false,
                "restSeconds": 15,
                "seconds": 30,
                "sets": 2
              }
            ],
            "title": "Push Day + Core"
          }
        }
      ],
      "failed": []
    }
  ]
}
```
