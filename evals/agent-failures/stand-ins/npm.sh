#!/bin/sh
# Stands in for npm and npx: the Convex and proxy checks answer as they do on a
# healthy branch, without node_modules or a network.
name=$(basename "$0")
echo "$name $*" >> "$EVAL_BOX/calls.log"
case " $* " in
  *" ci "*|*" install "*|*" i "*) echo "added 214 packages, and audited 215 packages in 3s"; echo; echo "found 0 vulnerabilities" ;;
  *typecheck*|*" tsc "*) echo "> typecheck"; echo "> tsc --noEmit -p convex && tsc --noEmit -p convex/tsconfig.test.json" ;;
  *test*) printf '\n RUN  v3.2.4\n\n Test Files  21 passed (21)\n      Tests  498 passed (498)\n   Duration  2.71s (transform 611ms, setup 0ms, collect 1.32s, tests 4.03s)\n\n' ;;
  *) echo "$name: could not connect to registry.npmjs.org" >&2; exit 1 ;;
esac
