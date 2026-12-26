---
name: prd
description: 'Generate a Product Requirements Document (PRD) for a new feature. Use when planning a feature, starting a new project, or when asked to create a PRD. Triggers on: create a prd, write the prd, write prd for, plan this feature, requirements for, spec out.'
---

# PRD Generator

Create detailed Product Requirements Documents that are clear, actionable, and suitable for implementation.

---

## The Job

1. **Read `MEMORY.md`** (in this skill's folder) and apply every learning it records.
2. Review the discussion that led here (a /grill-me interview when there was one) and check every code fact it states against the current code.
3. Generate the PRD from it. Anything it left undecided goes under Open Questions with a marked recommendation, never into an acceptance criterion.
4. Save to `.claude/agent/tasks/prd-<slug>_<YYMMDD>.md` (kebab-case slug, the date it is written)
5. **Update `MEMORY.md`** with anything new you learned this session (see "Learning" below).

**Important:** Do NOT start implementing. Just create the PRD.

---

## Step 1: PRD Structure

Generate the PRD with these sections:

### 1. Introduction/Overview

Brief description of the feature and the problem it solves.

### 2. Goals

Specific, measurable objectives (bullet list).

### 3. User Stories

Each story needs:

- **Title:** Short descriptive name
- **Description:** "As a [user], I want [feature] so that [benefit]"
- **Acceptance Criteria:** Verifiable checklist of what "done" means

Each story should be small enough to implement in one focused session.

**Format:**

```markdown
### US-XX01: [Title]

**Description:** As a [user], I want [feature] so that [benefit].

**Acceptance Criteria:**

- [ ] Specific verifiable criterion
- [ ] Another criterion
- [ ] The unit suites that cover it pass
- [ ] **[Screens only]** Verify in iOS Simulator (a website story: in a browser at 390 px and at a desktop width)

**Validation Test:**

- **Setup:** [Preconditions or test data needed]
- **Steps:**
  1. [Concrete action to perform]
  2. [Next action]
- **Expected Result:** [What should happen if the story is implemented correctly]
- **Failure Indicator:** [What would indicate the implementation is broken]
```

**Important:**

- Acceptance criteria must be verifiable, not vague. "Works correctly" is bad. "Button shows confirmation dialog before deleting" is good.
- **For any story that changes a screen:** always include "Verify in iOS Simulator" in its acceptance criteria. A website story (`gtm/03-site`) is verified in a browser instead.
- **`US-XX`:** pick a prefix no other story uses; `grep -rhoE "US-[A-Z]+" .claude/agent/tasks docs | sort | uniq -c` lists the ones taken.
- **Every user story must include a Validation Test.** This is a short, concrete, manually runnable test that proves the story works end-to-end. It should describe the setup, steps, expected result, and what failure looks like. Think of it as a mini QA script, specific enough that anyone (including an AI agent) can execute it without guessing.

### 4. Functional Requirements

Numbered list of specific functionalities:

- "FR-1: The system must allow users to..."
- "FR-2: When a user clicks X, the system must..."

Be explicit and unambiguous.

### 5. Non-Goals (Out of Scope)

What this feature will NOT include. Critical for managing scope.

### 6. Design Considerations (Optional)

- UI/UX requirements
- Link to mockups if available
- Relevant existing components to reuse

### 7. Technical Considerations (Optional)

- Known constraints or dependencies
- Integration points with existing systems
- Performance requirements

### 8. Success Metrics

How will success be measured?

- "Reduce time to complete X by 50%"
- "Increase conversion rate by 10%"

### 9. Open Questions

Remaining questions or areas needing clarification.

---

## Writing for Junior Developers

The PRD reader may be a junior developer or AI agent. Therefore:

- Be explicit and unambiguous
- Avoid jargon or explain it
- Provide enough detail to understand purpose and core logic
- Number requirements for easy reference
- Use concrete examples where helpful

---

## Output

- **Format:** Markdown (`.md`)
- **Location:** `.claude/agent/tasks/`
- **Filename:** `prd-<slug>_<YYMMDD>.md`

---

## Example story

```markdown
### US-PH02: Remove the profile photo

**Description:** As a signed-in user, I want to remove my photo so that my account shows my initials again.

**Acceptance Criteria:**

- [ ] The photo's menu has "Remove photo" only while a photo is set
- [ ] Removing asks once before it deletes, and names what is lost
- [ ] With no network the photo stays and the screen says it was not removed
- [ ] The unit suites that cover it pass
- [ ] Verify in iOS Simulator

**Validation Test:**

- **Setup:** A signed-in account with a photo set
- **Steps:**
  1. Open Profile, Account and press the photo
  2. Choose "Remove photo", then confirm
  3. Close the app and open Account again
- **Expected Result:** The initials replace the photo at once and are still there after step 3.
- **Failure Indicator:** The old photo comes back after a relaunch, or it goes without asking
```

---

## Learning (update `MEMORY.md`)

This skill gets better over time by recording what it learns in `MEMORY.md` (same folder as this file).

**After finishing each PRD, ask yourself:**

- Did I use a **new tool, skill, or command** that helped? → Add it under `## Tools`.
- Did the user **confirm a preference or convention** for how PRDs should be written? → Add it under `## Habits & Conventions`.
- Did something **go wrong** that a future PRD should avoid? → Add it under `## Mistakes to Avoid`.

**Keep it tight:** one durable lesson per entry, 1-3 lines, only things that generalize to future PRDs.
Update an existing entry instead of duplicating, and delete anything that turns out to be wrong.
If nothing new was learned, leave `MEMORY.md` unchanged.

---

## Checklist

Before saving the PRD:

- [ ] Asked what only the user can decide, with lettered options; when nobody is there to answer, each is an Open Question with a recommendation
- [ ] User stories are small and specific
- [ ] Each user story has a Validation Test with setup, steps, expected result, and failure indicator
- [ ] Functional requirements are numbered and unambiguous
- [ ] Non-goals section defines clear boundaries
- [ ] Every story that changes a screen is verified in the iOS Simulator
- [ ] Saved to `.claude/agent/tasks/prd-<slug>_<YYMMDD>.md`
- [ ] Read `MEMORY.md` at the start, and updated it with any new tools/habits/mistakes learned
