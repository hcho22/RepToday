#!/bin/bash

# Rotates the production usage-data shared secret: a new 256-bit value goes into the release item of
# the macOS login Keychain (the one tools/archive-release.sh reads) and onto the production Convex
# deployment's ANALYTICS_SHARED_SECRET variable, then tools/validate-production-telemetry.sh checks
# the boundary. From that moment the sink refuses every already-distributed build with 401; the app
# drops such events for good (AnalyticsDeliveryQueue retires 4xx other than 408/429), so older builds
# stop sending usage data and nothing retries or breaks. Only an archive made after this command
# carries the new value, so run it when the replacement build is about to be archived.
#
# Nothing here prints a value or passes one as a command argument: the Keychain write goes through
# security's command reader on stdin, the deployment write through the Convex CLI's stdin, and every
# message from either is scrubbed of the value. If the deployment write fails the Keychain is put
# back, so the two stores never differ after a failure of that step.

set -euo pipefail
set +x

readonly KEYCHAIN_SERVICE='com.reptoday.analytics.production'
readonly KEYCHAIN_ACCOUNT='release-archive'
readonly DEPLOYMENT='sensible-spider-810'
readonly DEPLOYMENT_VARIABLE='ANALYTICS_SHARED_SECRET'
readonly CONVEX_TIMEOUT_SECONDS=60
readonly CONFIRM_FLAG='--rotate-production'

if [[ $# -ne 1 || "$1" != "$CONFIRM_FLAG" ]]; then
    echo "usage: tools/rotate-production-telemetry-secret.sh $CONFIRM_FLAG" >&2
    echo "rotating makes every already-distributed build's usage data refused (401) from now on" >&2
    exit 64
fi

repo_root=$(git rev-parse --show-toplevel)
convex_bin="$repo_root/node_modules/.bin/convex"

fail() {
    local status=$1
    shift
    echo "error: $*" >&2
    exit "$status"
}

run_with_timeout() {
    local timeout_seconds=$1
    shift
    /usr/bin/perl -e 'my $timeout = shift @ARGV; alarm $timeout; exec @ARGV or die "exec failed: $!\n";' \
        "$timeout_seconds" "$@"
}

read_keychain() {
    security find-generic-password -s "$KEYCHAIN_SERVICE" -a "$KEYCHAIN_ACCOUNT" -w 2>/dev/null
}

# security's command reader reports no failure of its own, so the write is read back.
store_in_keychain() {
    local secret=$1 stored
    printf 'add-generic-password -U -s %s -a %s -w %s\n' "$KEYCHAIN_SERVICE" "$KEYCHAIN_ACCOUNT" "$secret" \
        | security -i > /dev/null 2>&1 || true
    stored=$(read_keychain) || stored=''
    if [[ "$stored" != "$secret" ]]; then
        unset stored
        fail 78 'the macOS Keychain did not store the production usage-data secret; unlock the login Keychain and retry'
    fi
    unset stored
}

[[ -x "$convex_bin" ]] || fail 69 'Convex CLI is unavailable; run npm ci first'
run_with_timeout "$CONVEX_TIMEOUT_SECONDS" "$convex_bin" env list --names-only --deployment "$DEPLOYMENT" \
    < /dev/null > /dev/null 2>&1 \
    || fail 69 "the Convex CLI cannot reach $DEPLOYMENT; log in with npx convex login and retry"

previous=$(read_keychain) || previous=''
secret=$(od -An -vtx1 -N32 /dev/urandom | tr -d ' \n')
[[ "$secret" =~ ^[[:xdigit:]]{64}$ ]] || { unset secret previous; fail 70 'the system random source did not yield 32 bytes'; }

store_in_keychain "$secret"
echo "setting $DEPLOYMENT_VARIABLE on $DEPLOYMENT"
if ! output=$(printf '%s' "$secret" | run_with_timeout "$CONVEX_TIMEOUT_SECONDS" "$convex_bin" env set \
    "$DEPLOYMENT_VARIABLE" --deployment "$DEPLOYMENT" 2>&1); then
    output=${output//"$secret"/<redacted>}
    if [[ -n "$previous" ]]; then
        store_in_keychain "$previous"
        echo 'the Keychain was put back to the previous value' >&2
    else
        security delete-generic-password -s "$KEYCHAIN_SERVICE" -a "$KEYCHAIN_ACCOUNT" > /dev/null 2>&1 || true
        echo 'the Keychain item was removed again' >&2
    fi
    unset secret previous
    printf '%s\n' "$output" >&2
    fail 69 "could not set $DEPLOYMENT_VARIABLE on $DEPLOYMENT; nothing was rotated"
fi
unset secret previous output
echo "rotated at $(date -u '+%Y-%m-%dT%H:%M:%SZ')"

"$repo_root/tools/validate-production-telemetry.sh" \
    || fail 1 'the production sink did not answer as expected after the rotation; the new value is in both stores'
echo 'next: archive the replacement build with tools/archive-release.sh'
