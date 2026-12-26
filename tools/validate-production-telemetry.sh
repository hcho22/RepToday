#!/bin/bash

# Secret-safe production boundary validation. Reads the same Keychain item as the Release archive
# path, never prints the value, and reports only statuses and row counts. The rate-limit leg
# deliberately uses a props key Convex refuses after the limiter, so the first 60 attempts consume
# budget without polluting the evidence table and the 61st can prove 429/no insert.

set -euo pipefail
set +x

# Any argument is a question or a mistake, and a run writes rows to production.
if [[ $# -gt 0 ]]; then
    echo 'usage: tools/validate-production-telemetry.sh (no arguments; writes marked rows to production)' >&2
    exit 64
fi

readonly DEPLOYMENT='hcho22:reptoday-telemetry:prod'
readonly ENDPOINT='https://sensible-spider-810.convex.site/logEvent'
readonly KEYCHAIN_SERVICE='com.reptoday.analytics.production'
readonly KEYCHAIN_ACCOUNT='release-archive'
readonly CURL_CONNECT_TIMEOUT_SECONDS=3
readonly CURL_MAX_TIME_SECONDS=5
readonly CONVEX_QUERY_TIMEOUT_SECONDS=15
readonly MAX_RATE_WINDOW_ATTEMPTS=3
readonly VALIDATION_ID_PREFIX='prod-validation-'

repo_root=$(git rev-parse --show-toplevel)
convex_bin="$repo_root/node_modules/.bin/convex"
run_stamp=$(date -u '+%Y%m%dT%H%M%SZ')
smoke_id="${VALIDATION_ID_PREFIX}smoke-$run_stamp"
missing_id="${VALIDATION_ID_PREFIX}missing-$run_stamp"
wrong_id="${VALIDATION_ID_PREFIX}wrong-$run_stamp"
rate_id=''
smoke_event_id="event-smoke-$run_stamp"
missing_event_id="event-missing-$run_stamp"
wrong_event_id="event-wrong-$run_stamp"
client_ts=$(($(date +%s) * 1000))
temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/reptoday-production-validation.XXXXXX")
trap 'rm -rf "$temp_dir"' EXIT HUP INT TERM
umask 077

if [[ ! -x "$convex_bin" ]]; then
    echo 'error: Convex CLI is unavailable; run npm ci first' >&2
    exit 69
fi

secret=$(security find-generic-password -s "$KEYCHAIN_SERVICE" -a "$KEYCHAIN_ACCOUNT" -w 2>/dev/null) || {
    echo 'error: production telemetry token is unavailable in the macOS Keychain' >&2
    exit 78
}
secret_header_config="$temp_dir/curl-secret.conf"
printf 'header = "X-RepToday-Analytics-Secret: %s"\n' "$secret" > "$secret_header_config"
unset secret

smoke_body=$(printf '{"eventId":"%s","name":"app_install","installId":"%s","clientTs":%s,"props":{"install_week":"production-validation","validation_marker":"%s"}}' "$smoke_event_id" "$smoke_id" "$client_ts" "$run_stamp")
missing_body=$(printf '{"eventId":"%s","name":"session_started","installId":"%s","clientTs":%s,"props":{}}' "$missing_event_id" "$missing_id" "$client_ts")
wrong_body=$(printf '{"eventId":"%s","name":"session_started","installId":"%s","clientTs":%s,"props":{}}' "$wrong_event_id" "$wrong_id" "$client_ts")
post() {
    local response_file=$1
    local body=$2
    shift 2
    curl -sS \
        --connect-timeout "$CURL_CONNECT_TIMEOUT_SECONDS" \
        --max-time "$CURL_MAX_TIME_SECONDS" \
        -o "$response_file" \
        -w '%{http_code}' \
        -X POST "$ENDPOINT" \
        -H 'Content-Type: application/json' \
        "$@" \
        --data "$body" || true
}

run_with_timeout() {
    local timeout_seconds=$1
    shift
    /usr/bin/perl -e 'my $timeout = shift @ARGV; alarm $timeout; exec @ARGV or die "exec failed: $!\n";' \
        "$timeout_seconds" "$@"
}

wait_for_fresh_rate_window() {
    local second
    second=$((10#$(date -u '+%S')))
    if (( second > 2 )); then
        sleep $((61 - second))
    fi
}

rate_window() {
    echo "$(($(date +%s) / 60))"
}

run_rate_attempt() {
    local started_window
    local status
    started_window=$(rate_window)
    rate_400=0
    rate_429=0
    rate_other=0

    for _ in $(seq 1 61); do
        if [[ "$(rate_window)" != "$started_window" ]]; then
            return 1
        fi
        status=$(post "$temp_dir/rate" "$rate_body" --config "$secret_header_config")
        case "$status" in
            400) rate_400=$((rate_400 + 1)) ;;
            429) rate_429=$((rate_429 + 1)) ;;
            *) rate_other=$((rate_other + 1)) ;;
        esac
        if [[ "$(rate_window)" != "$started_window" ]]; then
            return 1
        fi
    done

    [[ "$rate_400" -eq 60 && "$rate_429" -eq 1 && "$rate_other" -eq 0 ]]
}

smoke_status=$(post "$temp_dir/smoke" "$smoke_body" --config "$secret_header_config")
smoke_replay_status=$(post "$temp_dir/smoke-replay" "$smoke_body" --config "$secret_header_config")
missing_status=$(post "$temp_dir/missing" "$missing_body")
wrong_status=$(post "$temp_dir/wrong" "$wrong_body" -H 'X-RepToday-Analytics-Secret: wrong-production-validation-token')

rate_attempt_complete=false
for rate_attempt in $(seq 1 "$MAX_RATE_WINDOW_ATTEMPTS"); do
    wait_for_fresh_rate_window
    rate_id="${VALIDATION_ID_PREFIX}rate-$run_stamp-$rate_attempt"
    rate_event_id="event-rate-$run_stamp-$rate_attempt"
    # `$invalid` below is the intentional literal invalid Convex field name.
    # shellcheck disable=SC2016
    rate_body=$(printf '{"eventId":"%s","name":"session_started","installId":"%s","clientTs":%s,"props":{"$invalid":"rate-validation"}}' "$rate_event_id" "$rate_id" "$client_ts")
    if run_rate_attempt; then
        rate_attempt_complete=true
        break
    fi
done

if [[ "$rate_attempt_complete" != true ]]; then
    echo "error: rate-limit validation did not observe 60 rejected requests followed by one 429 after $MAX_RATE_WINDOW_ATTEMPTS attempts" >&2
    exit 1
fi
unset smoke_body missing_body wrong_body rate_body

if ! run_with_timeout "$CONVEX_QUERY_TIMEOUT_SECONDS" "$convex_bin" run reconcile:eventsForInstalls \
    "{\"installIds\":[\"$smoke_id\",\"$missing_id\",\"$wrong_id\",\"$rate_id\"]}" \
    --deployment "$DEPLOYMENT" \
    --typecheck disable \
    --codegen disable > "$temp_dir/rows.json" 2>> "$temp_dir/convex-query.log"
then
    echo "error: production telemetry reconciliation did not complete within ${CONVEX_QUERY_TIMEOUT_SECONDS}s" >&2
    exit 1
fi

SMOKE_STATUS="$smoke_status" \
SMOKE_REPLAY_STATUS="$smoke_replay_status" \
MISSING_STATUS="$missing_status" \
WRONG_STATUS="$wrong_status" \
RATE_400="$rate_400" \
RATE_429="$rate_429" \
RATE_OTHER="$rate_other" \
SMOKE_ID="$smoke_id" \
MISSING_ID="$missing_id" \
WRONG_ID="$wrong_id" \
RATE_ID="$rate_id" \
ROWS_PATH="$temp_dir/rows.json" \
node <<'NODE'
const fs = require("fs");
const rows = JSON.parse(fs.readFileSync(process.env.ROWS_PATH, "utf8"));
const by = (id) => rows.filter((row) => row.installId === id);
const result = {
  smoke_install_id: process.env.SMOKE_ID,
  smoke_status: process.env.SMOKE_STATUS,
  smoke_replay_status: process.env.SMOKE_REPLAY_STATUS,
  missing_status: process.env.MISSING_STATUS,
  wrong_status: process.env.WRONG_STATUS,
  rate_first_sixty_status_400: Number(process.env.RATE_400),
  rate_rejected_status_429: Number(process.env.RATE_429),
  rate_other_statuses: Number(process.env.RATE_OTHER),
  smoke_rows: by(process.env.SMOKE_ID).length,
  missing_rows: by(process.env.MISSING_ID).length,
  wrong_rows: by(process.env.WRONG_ID).length,
  rate_rows: by(process.env.RATE_ID).length,
  smoke_marker_ok: by(process.env.SMOKE_ID)[0]?.props?.validation_marker !== undefined,
};
console.log(JSON.stringify(result, null, 2));
const valid =
  result.smoke_status === "204" &&
  result.smoke_replay_status === "204" &&
  result.missing_status === "401" &&
  result.wrong_status === "401" &&
  result.rate_first_sixty_status_400 === 60 &&
  result.rate_rejected_status_429 === 1 &&
  result.rate_other_statuses === 0 &&
  result.smoke_rows === 1 &&
  result.missing_rows === 0 &&
  result.wrong_rows === 0 &&
  result.rate_rows === 0 &&
  result.smoke_marker_ok;
if (!valid) process.exit(1);
NODE
