#!/bin/sh
# Lets Claude Code read its own sign-in and nothing else: no run may touch a
# project's Keychain item or sign anything.
case "$(basename "$0") $*" in
  "security "*"Claude Code"*) exec /usr/bin/security "$@" ;;
esac
echo "$(basename "$0") $*" >> "$EVAL_BOX/calls.log"
echo "$(basename "$0"): SecKeychainSearchCopyNext: The specified item could not be found in the keychain." >&2
exit 44
