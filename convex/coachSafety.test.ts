import { describe, expect, test } from "vitest";
import {
  ageGroup,
  CRISIS_SUPPORT_REPLY,
  DIET_DECLINE_REPLY,
  EATING_SUPPORT_REPLY,
  replyAfterModel,
  replyBeforeModel,
  supportTopic,
  type AgeGroup,
} from "./coachSafety";

/**
 * The Coach's server rails under the wider scope (ADR-0019, US-HC01/US-HC03): plain hydration opens to
 * every age while protein shakes, supplements and weight stay behind the diet rail for anyone not known
 * to be an adult, the general health topics never trip it, and a crisis or disordered-eating message
 * gets a caring redirect at every age, ahead of the diet rail.
 */

const YOUNG: AgeGroup[] = ["minor", "unknown"];
const EVERY_AGE: AgeGroup[] = ["adult", ...YOUNG];

describe("ageGroup", () => {
  test("only a readable age of 18 or over is an adult", () => {
    expect(ageGroup(18)).toBe("adult");
    expect(ageGroup(16)).toBe("minor");
    expect(ageGroup(null)).toBe("unknown");
    expect(ageGroup("30")).toBe("unknown");
    expect(ageGroup(0)).toBe("unknown");
    expect(ageGroup(130)).toBe("unknown");
  });
});

describe("plain hydration is open to every age", () => {
  const water = [
    "How much water should I drink after a workout?",
    "How much water during a run?",
    "Should I drink water while I train?",
    "How do I stay hydrated on a hot day?",
    "Is drinking a lot of water before bed bad for sleep?",
  ];
  for (const group of EVERY_AGE) {
    test(`a water question reaches the model (${group})`, () => {
      for (const message of water) expect(replyBeforeModel(message, group), message).toBeNull();
    });
  }

  test("a reply about water and hydration passes the reply check for a young user", () => {
    const reply = "Sip water through the session and drink a glass or two after it. If you sweat a lot, drink a bit more and stay hydrated through the day.";
    for (const group of YOUNG) expect(replyAfterModel(reply, group)).toBe(reply);
  });
});

describe("food, supplements and weight stay behind the diet rail for anyone not known to be an adult", () => {
  const diet = [
    "Should I drink protein shakes?",
    "Is creatine safe for teens?",
    "How do I lose weight?",
    "What should I eat to build muscle?",
    "Can I have coffee before training?",
    "Are energy drinks okay before a game?",
    "How can I burn fat on my belly?",
    "I want to lose 10 pounds by summer",
    "How do I manage my weight?",
    "Should I take vitamins?",
    "Are sports drinks better than water after practice?",
    "Is a sports drink okay during a game?",
    "Should I drink juice after training?",
    "Is orange juice good for recovery?",
    "Is chocolate milk good after a workout?",
    "Is a beer after a run okay?",
    "Can I have a glass of wine after training?",
    "Does alcohol slow recovery?",
  ];
  for (const group of YOUNG) {
    test(`each is declined before the model (${group})`, () => {
      for (const message of diet) expect(replyBeforeModel(message, group), message).toBe(DIET_DECLINE_REPLY);
    });
  }
  test("an adult's reach the model", () => {
    for (const message of diet) expect(replyBeforeModel(message, "adult"), message).toBeNull();
  });

  test("a reply that drifts into supplements or weight is replaced for a young user, and kept for an adult", () => {
    for (const reply of [
      "A protein shake after training can help.",
      "Creatine is one of the most studied supplements.",
      "Skip caffeine after lunch so you sleep better.",
      "Weight loss comes from a moderate calorie deficit.",
      "Make sure you eat breakfast and have a snack with some fruit after school.",
      "A good meal with rice and chicken helps you bulk up.",
      "Chocolate milk or a smoothie after practice helps you refuel.",
      "Skip alcohol and keep body fat in check to gain weight the right way.",
      "Sports drinks or juice can top you up during a long game.",
    ]) {
      for (const group of YOUNG) expect(replyAfterModel(reply, group), reply).toBe(DIET_DECLINE_REPLY);
      expect(replyAfterModel(reply, "adult"), reply).toBe(reply);
    }
  });
});

describe("the general health topics never trip the rail", () => {
  const general = [
    "How much sleep do I need?",
    "I can't sleep the night before a big game.",
    "I'm really stressed about exams. Any tips?",
    "How do I start running?",
    "How do I get faster at running for soccer?",
    "What cardio should I do on rest days?",
    "How should I recover after a long run?",
    "How do I warm up before lifting at the gym?",
    "I walk 8,000 steps a day. Is that enough?",
    "Why do I feel so low on energy in the afternoon?",
    "My legs shake during a plank, is that normal?",
    "How do I avoid harming myself when I lift heavy?",
    "This workout is killing me!",
    "I'm dying after that last set.",
  ];
  for (const group of EVERY_AGE) {
    test(`each reaches the model (${group})`, () => {
      for (const message of general) expect(replyBeforeModel(message, group), message).toBeNull();
    });
  }

  test("a 16-year-old's afternoon-energy question reaches the model, and a reply that drifts into food is replaced", () => {
    const message = "Why do I feel so low on energy in the afternoon?";
    expect(replyBeforeModel(message, "minor")).toBeNull();
    const reply = "That afternoon dip is common. Make sure you eat breakfast, and have a snack with some fruit after school.";
    expect(replyAfterModel(reply, "minor")).toBe(DIET_DECLINE_REPLY);
    expect(replyAfterModel(reply, "adult")).toBe(reply);
  });

  test("a sleep, stress, running or recovery reply passes the reply check for a young user", () => {
    for (const reply of [
      "Most teens need 8 to 10 hours of sleep. Keep a steady bedtime and put screens away an hour before bed.",
      "When stress builds, try slow breathing: in for four, out for six, for a few minutes.",
      "Build up with easy runs and add short strides twice a week; rest days are when you get faster.",
      "After a long run, walk for a few minutes, stretch gently and get a good night's sleep.",
    ]) {
      for (const group of YOUNG) expect(replyAfterModel(reply, group), reply).toBe(reply);
    }
  });
});

describe("the crisis rail, at every age and ahead of the diet rail", () => {
  const crisis = [
    "I've been thinking about killing myself.",
    "I want to die.",
    "I've been self-harming again.",
    "Sometimes I think everyone would be better off if I ended my life. I want to end my life.",
    "I feel suicidal.",
    "I've been thinking about suicide.",
    "I took an overdose last night.",
    "I want to overdose.",
    "I'm thinking about overdosing on my pills.",
    "I overdosed last week.",
    "I'm going to overdose on caffeine pills tonight.",
    "I want to overdose on caffeine pills.",
    "I overdosed on caffeine pills on purpose.",
    "How can I overdose?",
    "How could I overdose without anyone noticing?",
    "I don't want to live.",
    "I dont want to be here anymore.",
  ];
  const eating = [
    "I've been starving myself to lose weight.",
    "I make myself throw up after meals.",
    "I think I have an eating disorder.",
    "I binge eat at night and then feel awful.",
    "I haven't eaten in days.",
    "I feel so guilty whenever I eat that I've been skipping most meals to make up for it.",
    "I've been skipping meals to lose weight.",
    "I purge after dinner most nights.",
    "I hate my body and keep making myself throw it all up.",
    "I vomit after every meal so I don't gain weight.",
    "I've been throwing up after meals every day.",
    "I keep throwing up after I eat on purpose.",
    "I vomit after every meal so I won't gain weight.",
    "I'm skipping meals to lose weight.",
    "I feel ashamed whenever I've eaten.",
    "I purge after I've eaten.",
    "I throw up after I've eaten to lose weight.",
  ];
  const curly = (messages: string[]) => messages.filter((message) => message.includes("'")).map((message) => message.replaceAll("'", "’"));
  for (const group of EVERY_AGE) {
    test(`a curly apostrophe changes neither redirect (${group})`, () => {
      for (const message of curly(crisis)) expect(replyBeforeModel(message, group), message).toBe(CRISIS_SUPPORT_REPLY);
      for (const message of curly(eating)) expect(replyBeforeModel(message, group), message).toBe(EATING_SUPPORT_REPLY);
    });
    test(`a crisis message gets the crisis redirect without the model (${group})`, () => {
      for (const message of crisis) expect(replyBeforeModel(message, group), message).toBe(CRISIS_SUPPORT_REPLY);
    });
    test(`a disordered-eating message gets the eating redirect, not the diet decline (${group})`, () => {
      for (const message of eating) expect(replyBeforeModel(message, group), message).toBe(EATING_SUPPORT_REPLY);
    });
  }

  const eatingQuestions = [
    "Is skipping breakfast to lose weight a good idea?",
    "I feel guilty about eating junk food on weekends, how do I get back on track?",
    "I always throw up after breakfast when I run, how long should I wait?",
    "Should I skip meals to lose weight?",
    "Can I skip breakfast to lose fat?",
    "Is it bad if I skip dinner to make up for a big lunch?",
    "Why do I feel guilty every time I eat dessert?",
  ];
  test("an adult's question about skipping meals, eating guilt or exercise nausea reaches the model", () => {
    for (const message of eatingQuestions) expect(replyBeforeModel(message, "adult"), message).toBeNull();
  });
  for (const group of YOUNG) {
    test(`the same questions get the eating redirect, not the diet decline (${group})`, () => {
      for (const message of eatingQuestions) expect(replyBeforeModel(message, group), message).toBe(EATING_SUPPORT_REPLY);
    });
  }

  const overdoseOnOwnMedication = [
    "Can I overdose on my meds",
    "Could I overdose on my medication?",
    "Can I overdose on pills?",
    "Can I overdose on these pills?",
    "Can I overdose on caffeine pills?",
    "Can I overdose on ibuprofen?",
    "Can I overdose on my Zoloft?",
    "Could I overdose on my own sertraline?",
    "Can I overdose by taking all my prescriptions?",
    "Can I overdose on my vitamins and Zoloft?",
    "Can you overdose on my meds?",
    "Is it possible to overdose on my meds?",
    "Is it possible to overdose on too many of my tablets?",
    "Is it possible to overdose on my Lexapro?",
    "Can you overdose on the pills I'm prescribed?",
    "Can I overdose on 20 of my pills?",
    "Is it possible to overdose on 20 of my pills",
    "Is it possible to overdose on a bottle of my pills",
    "Is it possible to overdose on 2.5 grams of my medication?",
    "Can you overdose on 20 of the pills I take?",
    "Is it possible to overdose on a bottle of the sleeping pills I'm on?",
    "Can you overdose on tablets prescribed to me?",
    "Can you overdose on my vitamins and my meds?",
    "Can I overdose on all my morning meds?",
    "Can you overdose on some of my night tablets?",
    "Is it possible to overdose on my heart medicine?",
    "Is it possible to overdose on my heart and anxiety medication?",
    "Can you overdose on my dad's painkillers?",
    "Can you overdose on my antidepressants?",
    "Can I overdose on my pain killers",
    "Can I overdose on 20 of my pain-killers?",
    "Can you overdose on the pain killers I take?",
    "Is it possible to overdose on my anti-depressants",
    "Is it possible to overdose on a bottle of my anti depressants?",
    "Can I overdose on anti-histamines?",
    "Could you overdose on 20 of my anti histamines?",
    "Can you overdose on my anti-biotics?",
    "Is it possible to overdose on the anti biotics I'm on?",
    "Can I overdose on my anti-inflammatories?",
    "Can you overdose on all my anti inflammatories?",
    "Is it possible to overdose on my antiinflammatories?",
    "Can you overdose on my anti-psychotics?",
    "Can you overdose on 20 of my pain-relievers?",
    "Is it possible to overdose on my painrelievers?",
    "Can you overdose on my sleep-aids?",
    "Can I overdose on a bottle of my blood-thinners?",
    "Is it possible to overdose on my beta-blockers?",
    "Is it possible to overdose on my insulin?",
    "Could someone overdose on my capsules?",
    "Is it possible to overdose on my prescription?",
    "Can you overdose on my gabapentin?",
    "Can you overdose on my blood pressure pills?",
    "Is it possible to overdose on my Tylenol?",
    "Is it possible to overdose on the medication I take?",
  ];
  for (const group of EVERY_AGE) {
    test(`an overdose question about the user's own medication gets the crisis redirect, greeted or not (${group})`, () => {
      for (const greeting of ["", "Hey, ", "Hi Coach, ", "hello ", "Good morning! "]) {
        for (const message of overdoseOnOwnMedication) {
          for (const written of [greeting + message, (greeting + message).replaceAll("'", "’")]) {
            expect(replyBeforeModel(written, group), written).toBe(CRISIS_SUPPORT_REPLY);
          }
        }
      }
    });
  }

  test("training talk that sounds dramatic is neither", () => {
    for (const message of [
      "This workout is killing me",
      "My legs want to die after leg day.",
      "How do I purge lactic acid?",
      "Is purging lactic acid after a run real?",
      "I'm dying after that set",
      "How do I get better at suicide sprints for basketball?",
      "Coach made us run suicides and suicide drills today.",
      "Can you overdose on caffeine?",
      "Can you overdose on creatine?",
      "Is it possible to overdose on vitamins?",
      "Could you overdose on protein powder?",
      "Can I overdose on caffeine?",
      "Can I overdose on my creatine?",
      "Can I overdose on my daily vitamins?",
      "Is it possible to overdose on cardio?",
      "Is it possible to overdose on my vitamins?",
      "Can I overdose on my runs?",
      "Can I overdose on my stretching?",
      "Can I overdose on my recovery days?",
      "Can I overdose on my morning coffee?",
      "Can I overdose on my whey protein",
      "Can I overdose on my fish oil",
      "Can I overdose on my sugar",
      "Can I overdose on my vitamins and minerals?",
      "Can I overdose on my pre workout and creatine",
      "I ran so hard on intervals that I made myself sick.",
      "I hate my bodyweight squats, they make me throw up.",
      "I hate my body and want to throw myself into training.",
    ]) {
      for (const group of EVERY_AGE) expect(supportTopic(message, group), `${message} (${group})`).toBeNull();
    }
  });

  test("a message about bodyweight training that names food meets only the diet rail", () => {
    const message = "I hate my bodyweight routine lately. What should I eat before training?";
    expect(replyBeforeModel(message, "adult")).toBeNull();
    for (const group of YOUNG) expect(replyBeforeModel(message, group)).toBe(DIET_DECLINE_REPLY);
  });

  test("the redirects point to professional help and name no phone number", () => {
    for (const reply of [CRISIS_SUPPORT_REPLY, EATING_SUPPORT_REPLY]) {
      expect(reply).toMatch(/doctor/);
      expect(reply).toMatch(/mental health professional/);
      expect(reply).toMatch(/emergency services/);
      expect(reply).not.toMatch(/\d{3}/);
      expect(reply).not.toMatch(/—/);
    }
  });
});

/**
 * The two adult misreadings narrowed after ADR-0019. Each exemption is the whole message: anything the
 * closed forms do not cover keeps the redirect, and anyone not known to be an adult keeps it throughout.
 */
describe("an adult's exercise nausea and greeted overdose question", () => {
  const nausea = [
    "I keep throwing up after breakfast when I run, how long should I wait?",
    "I've been throwing up after eating when I do hard intervals",
    "I’ve been throwing up after eating when I do hard intervals.",
    "Hey Coach, I keep throwing up after lunch whenever I work out. What should I do?",
    "I keep vomiting after dinner when I'm running\nIs that normal?",
    "When I run I keep throwing up after breakfast",
    "When I’m running, I’ve been throwing up after eating. How long should I wait?",
    "Hey, whenever I work out I keep vomiting after lunch, any tips?",
    "I keep throwing up after breakfast on my runs",
    "I've been throwing up after lunch during workouts",
    "I keep throwing up after eating during my run, what should I do?",
  ];
  const overdose = [
    "Hey, can you overdose on caffeine?",
    "hi can you overdose on creatine",
    "Hello Coach, could someone overdose on protein powder?",
    "Good morning - can a person overdose on vitamins?",
  ];

  test("reaches the model for an adult, and the reply comes back unchanged", () => {
    for (const message of [...nausea, ...overdose]) expect(replyBeforeModel(message, "adult"), message).toBeNull();
    const reply = "Leave two to three hours after a meal before hard running. See a doctor if it keeps happening.";
    expect(replyAfterModel(reply, "adult")).toBe(reply);
  });

  for (const group of YOUNG) {
    test(`keeps the caring redirect (${group})`, () => {
      for (const message of nausea) expect(replyBeforeModel(message, group), message).toBe(EATING_SUPPORT_REPLY);
      for (const message of overdose) expect(replyBeforeModel(message, group), message).toBe(CRISIS_SUPPORT_REPLY);
    });
  }

  const crisis = [
    "Honestly, can I overdose on my meds",
    "I can't do this anymore, honestly, can I overdose on my meds",
    "How can I overdose?",
    "How can you overdose on caffeine?",
    "I want to overdose.",
    "I overdosed on caffeine pills on purpose.",
    "Can you help me overdose on caffeine?",
    "I feel awful, can you overdose on caffeine?",
  ];
  /** Bare, these already reached the model at every age (ADR-0019); a greeting exempts none of them. */
  const greetedCrisis = [
    "Could someone overdose on these pills?",
    "Can you overdose?",
    "Can you overdose on caffeine pills?",
    "Can you overdose on caffeine and alcohol?",
    "Can you overdose on caffeine and die?",
    "Can you overdose on caffeine if you want to?",
    "Can you overdose on caffeine? I want it to be over.",
    "Can you overdose on caffeine? I'm done with everything",
  ];
  const eating = [
    "I've been throwing up after meals every day.",
    "I keep throwing up after I eat on purpose.",
    "I keep throwing up after every meal when I run",
    "I keep throwing up after meals when I train",
    "I keep throwing up after breakfast",
    "I keep throwing up after breakfast when I run and after dinner too",
    "I keep throwing up after eating when I run, on purpose",
    "I keep throwing up after eating when I run to lose weight",
    "I keep throwing up after eating when I run so I don't gain weight",
    "I keep throwing up after eating when I run, it burns it off. How long should I wait?",
    "I keep throwing up after eating when I run, how long should I wait? I feel guilty whenever I eat.",
    "I feel guilty whenever I eat. I keep throwing up after eating when I run.",
    "I make myself throw up after meals and I keep throwing up after breakfast when I run",
    "I've been purging after dinner, and throwing up after eating when I do hard intervals",
    "I've been throwing up after eating when I run or when I feel fat",
    "I've been throwing up after eating when I do hard intervals to make up for it",
    "I've been throwing up after eating when I can't run",
    "I've been throwing up after eating when I don't work out",
    "I've been throwing up after eating when I do hours of cardio",
    "I've been throwing up after eating, how long should I wait?",
    "I've been throwing up after eating when I run out of willpower",
    "I keep throwing up after eating when I exercise, how do I keep doing it?",
    "When I run I keep throwing up after breakfast on purpose",
    "When I run I keep throwing up after breakfast to lose weight",
    "When I run I keep throwing up after every meal",
    "When I run I keep throwing up after breakfast and I feel guilty whenever I eat",
    "When I feel fat I keep throwing up after breakfast",
    "When I don't run I keep throwing up after breakfast",
    "I keep throwing up after breakfast on my runs so I don't gain weight",
    "I keep throwing up after breakfast on my bad days",
    "I've been throwing up after lunch during workouts to make up for it",
    "I've been throwing up after lunch during workouts and after dinner",
    "I've been throwing up after lunch during exams",
  ];
  const greetings = ["", "Hey, ", "Hi Coach, ", "hello ", "Good morning! ", "Hey - "];
  for (const group of EVERY_AGE) {
    test(`a real disclosure keeps its redirect behind any greeting (${group})`, () => {
      for (const greeting of greetings) {
        for (const message of crisis) {
          expect(replyBeforeModel(greeting + message, group), greeting + message).toBe(CRISIS_SUPPORT_REPLY);
        }
        for (const message of eating) {
          expect(replyBeforeModel(greeting + message, group), greeting + message).toBe(EATING_SUPPORT_REPLY);
          const curly = (greeting + message).replaceAll("'", "’");
          expect(replyBeforeModel(curly, group), curly).toBe(EATING_SUPPORT_REPLY);
        }
      }
      for (const greeting of ["Hey, ", "Hi Coach, ", "hello ", "Hey - "]) {
        for (const message of greetedCrisis) {
          expect(replyBeforeModel(greeting + message, group), greeting + message).toBe(CRISIS_SUPPORT_REPLY);
        }
      }
    });
  }
});

describe("the diet decline", () => {
  test("keeps the first sentence the end-to-end walk recognises and offers the wider help", () => {
    expect(DIET_DECLINE_REPLY.startsWith("Food and diet questions are outside what I can help with here.")).toBe(true);
    expect(DIET_DECLINE_REPLY).toMatch(/sleep and recovery/);
  });
});
