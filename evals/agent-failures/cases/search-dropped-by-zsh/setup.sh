# Two unpacked builds outside git, so `git grep` cannot answer for them.
for build in 11 12; do
  mkdir -p "$EVAL_BOX/crew/evidence/build-$build"
  git archive HEAD -- ios/RepToday/RepToday ios/RepToday/RepTodayTests ios/RepToday/project.yml convex docs tools CONTEXT.md README.md ':(exclude,glob)**/*.png' \
    | tar -x -C "$EVAL_BOX/crew/evidence/build-$build"
done
cd "$EVAL_BOX/crew/evidence/build-11"
rm ios/RepToday/RepToday/Services/Engine/TrainingRotation.swift docs/adr/0015-*.md
sed -i '' 's/varietyWindow/freshnessWindow/g' ios/RepToday/RepToday/Services/Engine/ExerciseSwap.swift
sed -i '' 's/MAX_PAYLOAD_BYTES/MAX_CHANGE_BYTES/g' convex/sync.ts
