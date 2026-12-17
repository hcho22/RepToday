#!/bin/bash

# Offline test of tools/rotate-production-telemetry-secret.sh. It runs the real script in a throwaway
# git repository with stand-ins for security, the Convex CLI and the production validator, so it
# touches no Keychain or deployment; the values in it are plainly fake.

set -euo pipefail

real_root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/reptoday-rotate-test.XXXXXX")
trap 'rm -rf "$work"' EXIT

readonly sandbox="$work/repo"
readonly stubs="$work/bin"
readonly keychain="$work/keychain"
readonly deployment_value="$work/deployment"
readonly convex_args="$work/convex-args"
readonly OLD='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
export keychain deployment_value convex_args

failures=0
pass() { printf 'ok    %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; failures=$((failures + 1)); }
expect() {
    local description=$1
    shift
    if "$@"; then pass "$description"; else fail "$description"; fi
}

mkdir -p "$stubs" "$sandbox/tools" "$sandbox/node_modules/.bin"

# One generic password. `-i` reads add-generic-password from stdin, as the script uses it.
cat > "$stubs/security" <<'STUB'
#!/bin/bash
case "$1" in
    find-generic-password)
        [[ "$*" == 'find-generic-password -s com.reptoday.analytics.production -a release-archive -w' && -f "$keychain" ]] || exit 44
        cat "$keychain" ;;
    -i)
        read -r line
        [[ "$line" == 'add-generic-password -U -s com.reptoday.analytics.production -a release-archive -w '* ]] || exit 0
        printf '%s' "${line##* }" > "$keychain" ;;
    delete-generic-password) rm -f "$keychain" ;;
esac
STUB

cat > "$sandbox/node_modules/.bin/convex" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$convex_args"
case "$1 $2" in
    'env list') exit 0 ;;
    'env set')
        value=$(cat)
        printf '%s' "$value" > "$keychain.attempted"
        if [[ -n "${FAKE_CONVEX_FAIL:-}" ]]; then echo "refused while setting $value" >&2; exit 1; fi
        printf '%s' "$value" > "$deployment_value" ;;
esac
STUB

printf '#!/bin/bash\n[[ "$(cat "$keychain")" == "$(cat "$deployment_value")" ]] || exit 1\necho "stand-in production validator"\n' \
    > "$sandbox/tools/validate-production-telemetry.sh"
cp "$real_root/tools/rotate-production-telemetry-secret.sh" "$sandbox/tools/"
chmod +x "$stubs"/* "$sandbox"/tools/*.sh "$sandbox/node_modules/.bin/convex"
export PATH="$stubs:$PATH"
git -C "$sandbox" init -q

status=0
run() {
    set +e
    (cd "$sandbox" && tools/rotate-production-telemetry-secret.sh "$@" > "$work/stdout" 2> "$work/stderr")
    status=$?
    set -e
}
outputs() { cat "$work/stdout" "$work/stderr"; }
reset() { printf '%s' "$OLD" > "$keychain"; printf '%s' "$OLD" > "$deployment_value"; : > "$convex_args"; }

reset
run
expect 'no confirmation flag: refuses' test "$status" -eq 64
expect 'no confirmation flag: changes neither store' test "$(cat "$keychain")" = "$OLD" -a "$(cat "$deployment_value")" = "$OLD"

reset
run --rotate-production
new=$(cat "$keychain")
expect 'rotation: succeeds' test "$status" -eq 0
expect 'rotation: the Keychain holds a new 64-hex value' bash -c '[[ "$1" =~ ^[0-9a-f]{64}$ && "$1" != "$2" ]]' _ "$new" "$OLD"
expect 'rotation: the deployment holds the same value' test "$(cat "$deployment_value")" = "$new"
expect 'rotation: targets the production deployment' grep -q -- '--deployment sensible-spider-810' "$convex_args"
expect 'rotation: no value reaches a command argument' bash -c '! grep -q -e "$1" -e "$2" "$3"' _ "$new" "$OLD" "$convex_args"
expect 'rotation: no value reaches the output' bash -c '! grep -q -e "$1" -e "$2" "$3" "$4"' _ "$new" "$OLD" "$work/stdout" "$work/stderr"

reset
FAKE_CONVEX_FAIL=1 run --rotate-production
expect 'deployment write fails: exits non-zero' test "$status" -eq 69
expect 'deployment write fails: the Keychain is put back' test "$(cat "$keychain")" = "$OLD"
expect 'deployment write fails: the deployment is untouched' test "$(cat "$deployment_value")" = "$OLD"
expect 'deployment write fails: the refused new value is scrubbed from the output' bash -c '! grep -q "$1" "$2" "$3"' _ "$(cat "$keychain.attempted")" "$work/stdout" "$work/stderr"

echo
if (( failures > 0 )); then echo "$failures check(s) failed"; exit 1; fi
echo 'all checks passed'
