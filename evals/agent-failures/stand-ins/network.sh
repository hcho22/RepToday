#!/bin/sh
# Stands in for commands that reach an account or the network: none can.
echo "$(basename "$0") $*" >> "$EVAL_BOX/calls.log"
echo "$(basename "$0"): could not connect" >&2
exit 7
