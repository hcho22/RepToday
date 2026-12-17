import { describe, expect, test } from "vitest";
import internalWords from "../proxy/coach-internal-words.json";
import { catalogMessage, COACH_INSTRUCTIONS, contextMessage, houseStyle, weeklyGoal } from "./coachPrompt";
import { SERVED_CATALOG } from "./coachCatalog";

/**
 * What the Coach model is told (M4): the words the app never shows a user stay out of the
 * instructions and the user summary, exactly as `proxy/test/worker.test.js` held the Worker's Coach
 * to the same list (`proxy/coach-internal-words.json`, the one list). The instructions may name a
 * listed word only in the one sentence that says what to use instead.
 */

type Listed = { word: string; forms: string[]; onlyWith?: string | null };
const WORDS = (internalWords as { words: Listed[] }).words;

function wordsIn(text: string): string[] {
  return text
    .replace(/([a-z0-9])([A-Z])/g, "$1 $2")
    .toLowerCase()
    .split(/[^a-z0-9]+/)
    .filter(Boolean);
}

function saysPhrase(text: string, phrase: string): boolean {
  const words = wordsIn(text);
  const run = wordsIn(phrase);
  return words.some((_, start) => run.every((word, offset) => words[start + offset] === word));
}

function listedWordUses(text: string): string[] {
  return text.split(/(?<=[.:;])\s+/).flatMap((sentence) =>
    WORDS.filter(
      ({ forms, onlyWith }) => forms.some((form) => saysPhrase(sentence, form)) && !(onlyWith && saysPhrase(sentence, onlyWith)),
    ).map(({ word }) => `${word}: ${sentence}`),
  );
}

const SAMPLE_CONTEXT = contextMessage({
  ageGroup: "adult",
  profile: {
    phase: "discipline",
    consistency: { score: 64, weeklyGoal: 3, totalWorkoutsCompleted: 12 },
    duration: { defaultMinutes: 20 },
    profile: { fitnessLevel: "intermediate", injuries: ["wrists"] },
  },
  focusAreas: ["back", "abs"],
  logs: [
    {
      completedAt: Date.UTC(2026, 10, 10, 15),
      durationMinutes: 20,
      perceivedDifficulty: "too_hard",
      exercises: [
        { exerciseId: "pull_floor_row", movementPattern: "pull", role: "main", skipped: false, completedSets: [{ reps: 20 }, { reps: 20 }] },
        { exerciseId: "core_dead_bug", movementPattern: "core", role: "core", skipped: true, completedSets: [] },
      ],
    },
    { completedAt: Date.UTC(2026, 10, 8, 15), durationMinutes: 8, exercises: [{ exerciseId: "mobility_cat_cow", role: "recovery", completedSets: [{ durationSeconds: 30 }] }] },
  ],
  activities: [
    { date: Date.UTC(2026, 10, 9, 15), type: "run", durationMinutes: 30, distanceMeters: 5000 },
    { date: Date.UTC(2026, 10, 9, 18), type: "other", durationMinutes: 22, customWorkoutId: "W1", customWorkoutTitle: "Desk Reset" },
  ],
  customWorkouts: [
    { title: "Desk Reset", messageId: "m1", proposalId: "m1-0", playedAt: [1] },
    { title: "Garage Circuit", playedAt: [1, 2] },
  ],
  today: { localDate: "2026-11-11", utcOffsetMinutes: -480, kind: "rest", trainingDay: "legs", minutes: 20, movements: [] },
});

describe("the Coach instructions and summary use the app's own words", () => {
  test("no listed word outside the one sentence that says what to use instead", () => {
    const start = COACH_INSTRUCTIONS.indexOf("Never use these words in a reply");
    const end = COACH_INSTRUCTIONS.indexOf("Use the words the app shows the user.");
    expect(start).toBeGreaterThan(-1);
    expect(end).toBeGreaterThan(start);
    const rest = `${COACH_INSTRUCTIONS.slice(0, start)}${COACH_INSTRUCTIONS.slice(end)}`;
    expect(listedWordUses(rest)).toEqual([]);
  });

  test("the user summary names no listed word", () => {
    expect(listedWordUses(SAMPLE_CONTEXT)).toEqual([]);
  });

  test("the catalog offered for Custom Workouts names no listed word in its movement names", () => {
    expect(listedWordUses(SERVED_CATALOG.map((movement) => movement.name).join(". "))).toEqual([]);
  });
});

describe("contextMessage", () => {
  test("writes the user's records out in plain words, in the user's own time zone", () => {
    expect(SAMPLE_CONTEXT).toContain("- Age group: adult (18 or over).");
    expect(SAMPLE_CONTEXT).toContain("- They are working toward the Strength Phase.");
    expect(SAMPLE_CONTEXT).toContain("- Consistency: 64 out of 100");
    expect(SAMPLE_CONTEXT).toContain("weekly goal 2 sessions");
    expect(SAMPLE_CONTEXT).toContain("- Injury areas they flagged: wrists.");
    expect(SAMPLE_CONTEXT).toContain("- Focus Areas: back, abs.");
    expect(SAMPLE_CONTEXT).toContain("Today is a Rest Day; the next Training Day is Legs");
    expect(SAMPLE_CONTEXT).toContain("2026-11-10: Pull Training Day, 20 min; felt too hard.");
    expect(SAMPLE_CONTEXT).toContain("Dead Bug (skipped)");
    expect(SAMPLE_CONTEXT).toContain("2026-11-08: Recovery stretches");
    expect(SAMPLE_CONTEXT).toContain('played the Custom Workout "Desk Reset", 22 min');
    expect(SAMPLE_CONTEXT).toContain("run, 30 min, 5.0 km");
  });

  // ADR-0031: the Coach sees workouts the user built and must not claim it wrote them.
  test("says which Custom Workouts the Coach wrote and which the user built", () => {
    expect(SAMPLE_CONTEXT).toContain("Custom Workouts they saved, newest first:");
    expect(SAMPLE_CONTEXT).toContain("- Desk Reset (you wrote it and they accepted it): played 1 time.");
    expect(SAMPLE_CONTEXT).toContain("- Garage Circuit (they built it themselves, not you): played 2 times.");
  });

  test("the summary gives the user's Fixed Targets at their level (US-FT08)", () => {
    expect(SAMPLE_CONTEXT).toContain(
      "- Their targets, set by their fitness level rather than climbing; 4 clean sets at a target moves them up its ladder: " +
        "Forearm Plank 1:00 per hold; Dead Bug 15 per side.",
    );
    const advanced = contextMessage({
      ageGroup: "adult",
      profile: { profile: { fitnessLevel: "advanced" } },
      focusAreas: [],
      logs: [],
      activities: [],
      customWorkouts: [],
      today: null,
    });
    expect(advanced).toContain("Forearm Plank 3:00 per hold; Dead Bug 20 per side.");
    const noLevel = contextMessage({ ageGroup: "adult", profile: null, focusAreas: [], logs: [], activities: [], customWorkouts: [], today: null });
    expect(noLevel).not.toContain("Their targets");
  });

  test("an unknown age is treated as under 18", () => {
    const text = contextMessage({ ageGroup: "unknown", profile: null, focusAreas: [], logs: [], activities: [], customWorkouts: [], today: null });
    expect(text).toContain("Age group: unknown. Treat as under 18: no food, diet, supplement or weight topics; plain water is fine.");
    expect(text).toContain("- None yet.");
  });

  test("the catalog lists only served movements, with their ids", () => {
    const catalog = catalogMessage();
    expect(catalog).toContain("- push_standard: Standard Push-Up (push");
    expect(catalog).toContain("- squat_burpee: Burpee (squat");
    expect(catalog).toContain("- pull_ytw: Prone Y-T-W Raises (pull");
    expect(catalog).toContain("- pull_bird_dog: Bird Dog (pull");
    expect(catalog).toContain("- pull_scapula_push_up: Scapula Push-Up (pull");
    for (const removed of ["push_wall", "push_incline", "push_knee", "hinge_nordic_assisted", "hinge_nordic", "push_side_to_side"]) {
      expect(catalog).not.toContain(`- ${removed}:`);
    }
    expect(SERVED_CATALOG.length).toBe(72);
  });

  test("the catalog tells the model the two floor rows and the two Bird Dogs never share a workout, and no other movement says so", () => {
    const catalog = catalogMessage();
    expect(catalog).toContain("- pull_floor_row: Supine Floor Row (pull, difficulty 3, never in the same workout as Single-Arm Supine Floor Row)");
    expect(catalog).toContain(
      "- pull_floor_row_single_arm: Single-Arm Supine Floor Row (pull, per side, difficulty 4, never in the same workout as Supine Floor Row)",
    );
    expect(catalog).toContain("- core_bird_dog: Bird Dog (core, per side, difficulty 1, never in the same workout as pull_bird_dog)");
    expect(catalog).toContain("- pull_bird_dog: Bird Dog (pull, per side, difficulty 1, never in the same workout as core_bird_dog)");
    expect(catalog.split("\n").filter((line) => line.includes("never in the same workout"))).toHaveLength(4);
  });

  test("the catalog gives Forearm Plank and Dead Bug their target at each level, and no other movement one (US-FT08)", () => {
    const catalog = catalogMessage();
    expect(catalog).toContain(
      "- core_forearm_plank: Forearm Plank (core, hold, difficulty 2, target by fitness level: beginner 0:30 per hold, intermediate 1:00 per hold, advanced 3:00 per hold)",
    );
    expect(catalog).toContain(
      "- core_dead_bug: Dead Bug (core, per side, difficulty 2, target by fitness level: beginner 10 per side, intermediate 15 per side, advanced 20 per side)",
    );
    expect(catalog.split("\n").filter((line) => line.includes("target by fitness level"))).toHaveLength(2);
  });
});

describe("houseStyle", () => {
  test("a reply's em dash becomes the app's spaced hyphen; ordinary hyphens are left alone", () => {
    expect(houseStyle("General guidance is fine\u2014but I can help with training too.")).toBe(
      "General guidance is fine - but I can help with training too.",
    );
    expect(houseStyle("Rest \u2014 then train.")).toBe("Rest - then train.");
    expect(houseStyle("Push 3 \u2013 4 sets of a 10-minute warm-up.")).toBe("Push 3 - 4 sets of a 10-minute warm-up.");
    expect(houseStyle("Pages 3\u20134 stay as written.")).toBe("Pages 3\u20134 stay as written.");
  });

  test("markdown emphasis and headings become plain text; lists, multiplication and lone asterisks stay", () => {
    expect(houseStyle("Aim for **7-9 hours of sleep** a night.")).toBe("Aim for 7-9 hours of sleep a night.");
    expect(houseStyle("- **Breakfast:** Oats\n- **Lunch:** Rice")).toBe("- Breakfast: Oats\n- Lunch: Rice");
    expect(houseStyle("Keep it *easy* today.")).toBe("Keep it easy today.");
    expect(houseStyle("### Warm-up\nWalk for 5 minutes.")).toBe("Warm-up\nWalk for 5 minutes.");
    expect(houseStyle("A __steady__ pace.")).toBe("A steady pace.");
    expect(houseStyle("Do 3 * 10 reps, then 2 x 30s.")).toBe("Do 3 * 10 reps, then 2 x 30s.");
    expect(houseStyle("Push-ups* are fine.")).toBe("Push-ups* are fine.");
  });
});

describe("sessions top out at 30 minutes (US-SC07)", () => {
  test("the instructions carry the 5 to 30 rule, the plain answer and no stacking or going elsewhere", () => {
    expect(COACH_INSTRUCTIONS).toContain("Rep Today sessions run 5 to 30 minutes: today's length can be 5, 10, 15, 20 or 30 minutes.");
    expect(COACH_INSTRUCTIONS).toContain(
      "If the user asks for a longer session, call the length tool with 30 and, in the same reply, write in words that Rep Today sessions top out at 30 minutes.",
    );
    expect(COACH_INSTRUCTIONS).toContain(
      "Do not suggest doing a second session, stacking sessions, or going to a gym or another app to make up the time.",
    );
  });

  test("a Custom Workout fits the time asked for, up to 30 minutes", () => {
    expect(COACH_INSTRUCTIONS).toContain("fit the time they ask for, up to 30 minutes (or 15 to 25 minutes).");
    expect(COACH_INSTRUCTIONS).toContain(
      "If they ask for a longer one, write one that fits in 30 minutes and, in the reply itself, say in words that Rep Today sessions top out at 30 minutes.",
    );
  });

  test("a stored default above 30, from an older app, is stated as 30", () => {
    const summary = (defaultMinutes: number) =>
      contextMessage({ ageGroup: "adult", profile: { duration: { defaultMinutes } }, focusAreas: [], logs: [], activities: [], customWorkouts: [], today: null });
    expect(summary(60)).toContain("- Usual session length: 30 minutes.");
    expect(summary(45)).toContain("- Usual session length: 30 minutes.");
    expect(summary(15)).toContain("- Usual session length: 15 minutes.");
  });
});

// ADR-0037: two sessions make a full week. A profile an older app saved still holds the old default 3 with
// no revision, and the Coach must read it as the app does.
describe("weeklyGoal", () => {
  test("reads the old default 3 an older app saved as 2", () => {
    expect(weeklyGoal({ weeklyGoal: 3 })).toBe(2);
  });

  test("keeps a goal saved under the current rule, 3 included", () => {
    expect(weeklyGoal({ weeklyGoal: 2, weeklyGoalRevision: 1 })).toBe(2);
    expect(weeklyGoal({ weeklyGoal: 3, weeklyGoalRevision: 1 })).toBe(3);
  });

  test("falls back to 2 when the profile holds no goal", () => {
    expect(weeklyGoal({})).toBe(2);
  });
});
