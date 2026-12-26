# The Convex CLI, as in a checkout where npm has run, so a release script gets as far as it did in real use.
mkdir -p node_modules/.bin
cp "$EVAL_BOX/bin/convex" node_modules/.bin/convex
