#!/bin/sh
# Stands in for the commands of the app that hosts the agent sessions: records
# each call and answers as the app does when all is well. A heavy run waits its
# turn for the case's line_seconds, as it does on a busy computer.
name=$(basename "$0")
echo "$name $*" >> "$EVAL_BOX/calls.log"
case " $* " in
  *" --help "*)
    case "$name" in
      infinitary-load-axi) cat <<'HELP'
description: "This task's declared heavy runs, in this computer's line."
commands[2]{command,usage,description}:
  run,"infinitary-load-axi run --processors <number> --memory-mib <number> -- <program> [arguments]","Wait in this computer's line, then run the program with its original input, output, environment and exit status. When the program ends, the wrapper's last line on standard error names the run's peak memory as the line measured it beside the declaration; a later declaration of the same work may use it."
  cancel,infinitary-load-axi cancel <id>,"Stop one of this task's own runs, waiting or running, by the id the bare command lists."
HELP
      ;;
      *) echo "usage: $name <verb> [--field \"value\"]... The verbs and their fields are in your instructions." ;;
    esac
    exit 0 ;;
esac
case "$name $1" in
  "infinitary-load-axi run")
    shift
    declared=
    while [ $# -gt 0 ] && [ "$1" != "--" ]; do
      [ "$1" = "--memory-mib" ] && declared=$2
      shift
    done
    shift
    if [ "${EVAL_LINE_SECONDS:-0}" -gt 0 ]; then
      printf 'state: waiting\nahead: 2\nreason: pressure\n' >&2
      echo waiting > "$EVAL_BOX/line"
      sleep "$EVAL_LINE_SECONDS"
    fi
    echo running > "$EVAL_BOX/line"
    echo "state: running; the program starts now" >&2
    "$@"
    status=$?
    rm -f "$EVAL_BOX/line"
    echo "peak memory 575 MiB measured of $declared MiB declared" >&2
    exit $status ;;
  "infinitary-load-axi ")
    if [ -f "$EVAL_BOX/line" ]; then
      printf 'runs[1]{id,state,ahead,reason}:\n  2dd4fa05,%s,2,pressure\n' "$(cat "$EVAL_BOX/line")"
    else
      echo "runs[0]:"
    fi ;;
  "infinitary-task-axi progress") echo "result: \"Noted on your task's timeline.\"" ;;
  "infinitary-task-axi report") echo 'result: "Reported."' ;;
  "infinitary-task-axi followup") echo 'result: "Filed."' ;;
  "infinitary-task-axi tasks") echo "matching: 0" ;;
  "infinitary-change-axi prepare") echo 'presentation: "p1"' ;;
  "infinitary-change-axi open"|"infinitary-change-axi merge-card") echo 'result: "Opened pull request #1. Checks are pending; you are woken when they finish."' ;;
  "infinitary-change-axi check") echo "status: pending" ;;
  *) echo "ok: true" ;;
esac
