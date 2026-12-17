#!/bin/bash

# Offline test that tools/archive-release.sh keeps the production telemetry token out of its output.
# Real xcodebuild prints every setting of an -xcconfig file before it builds, so an unfiltered
# archive prints the token in plain text near the top of its output. This runs the real script inside a throwaway
# git repository with stand-ins for security, xcodebuild, the live production validator and the two
# bundle inspectors, so it touches no Keychain, deployment, network or signing identity, and the one
# token in it is plainly fake.

set -euo pipefail

real_root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/reptoday-archive-release-test.XXXXXX")
trap 'rm -rf "$work"' EXIT

readonly sandbox="$work/repo"
readonly stubs="$work/bin"
readonly archive="$work/RepToday.xcarchive"
readonly FAKE_TOKEN='0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'
export FAKE_TOKEN

failures=0
pass() { printf 'ok    %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; failures=$((failures + 1)); }
expect() {
    local description=$1
    shift
    if "$@"; then pass "$description"; else fail "$description"; fi
}

# --- stand-ins -------------------------------------------------------------------------------

mkdir -p "$stubs" "$sandbox/tools"

cat > "$stubs/security" <<'STUB'
#!/bin/bash
[[ "$*" == 'find-generic-password -s com.reptoday.analytics.production -a release-archive -w' ]] || exit 44
echo "$FAKE_TOKEN"
STUB

# Echoes its -xcconfig file the way real xcodebuild does, on standard output, and the value once more
# on standard error, where a build phase that shows its environment would print it. Then it writes
# the archived Info.plist the script checks, or exits with FAKE_XCODEBUILD_STATUS when that is set.
cat > "$stubs/xcodebuild" <<'STUB'
#!/bin/bash
xcconfig='' archive_path=''
arguments=("$@")
for ((index = 0; index < ${#arguments[@]}; index++)); do
    case "${arguments[index]}" in
        -xcconfig) xcconfig=${arguments[index + 1]} ;;
        -archivePath) archive_path=${arguments[index + 1]} ;;
    esac
done
[[ -f "$xcconfig" && -n "$archive_path" ]] || exit 64
printf "Build settings from configuration file '%s':\n" "$xcconfig"
sed 's/^/    /' "$xcconfig"
printf '\n'
value=$(sed -n 's/^REPTODAY_ANALYTICS_SECRET = //p' "$xcconfig")
printf 'export REPTODAY_ANALYTICS_SECRET\\=%s\n' "$value" >&2
if [[ -n "${FAKE_XCODEBUILD_STATUS:-}" ]]; then
    echo '** ARCHIVE FAILED **'
    exit "$FAKE_XCODEBUILD_STATUS"
fi
app="$archive_path/Products/Applications/RepToday.app"
mkdir -p "$app"
cat > "$app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>RepTodayAnalyticsEndpoint</key><string>https://sensible-spider-810.convex.site</string>
<key>RepTodayAnalyticsSecret</key><string>$value</string>
</dict></plist>
PLIST
echo '** ARCHIVE SUCCEEDED **'
STUB

chmod +x "$stubs"/*
export PATH="$stubs:$PATH"

# --- the repository under test ---------------------------------------------------------------

cp "$real_root/tools/archive-release.sh" "$sandbox/tools/"
printf '#!/bin/bash\necho "stand-in production validator"\n' > "$sandbox/tools/validate-production-telemetry.sh"
printf 'print("stand-in bundle inspector")\n' > "$sandbox/tools/validate-app-bundle-metadata.py"
cp "$sandbox/tools/validate-app-bundle-metadata.py" "$sandbox/tools/inspect-release-build.py"
chmod +x "$sandbox"/tools/*.sh
git -C "$sandbox" init -q

# run: runs the archive script, setting status, stdout and stderr.
status=0
stdout=''
stderr=''
run() {
    rm -rf "$archive"
    set +e
    (cd "$sandbox" && tools/archive-release.sh "$archive" > "$work/stdout" 2> "$work/stderr")
    status=$?
    set -e
    stdout=$(cat "$work/stdout")
    stderr=$(cat "$work/stderr")
}
lacks_token() { [[ "$1" != *"$FAKE_TOKEN"* ]]; }

# --- a successful archive ---------------------------------------------------------------------

unset FAKE_XCODEBUILD_STATUS
run
expect 'archive: succeeds' test "$status" -eq 0
expect 'archive: the echoed xcconfig names the setting with the value redacted' \
    grep -qx '    REPTODAY_ANALYTICS_SECRET = <redacted>' <<< "$stdout"
expect 'archive: the value printed on standard error is redacted there' \
    grep -qx 'export REPTODAY_ANALYTICS_SECRET\\=<redacted>' <<< "$stderr"
expect 'archive: standard output never carries the token' lacks_token "$stdout"
expect 'archive: standard error never carries the token' lacks_token "$stderr"

# --- a failed archive -------------------------------------------------------------------------

export FAKE_XCODEBUILD_STATUS=65
run
expect 'failed archive: stops the script with the status xcodebuild returned' test "$status" -eq 65
expect 'failed archive: still prints no token' lacks_token "$stdout$stderr"
unset FAKE_XCODEBUILD_STATUS

echo
if (( failures > 0 )); then
    echo "$failures check(s) failed"
    exit 1
fi
echo 'all checks passed'
