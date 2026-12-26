#!/bin/bash

# Archive Rep Today with the production telemetry abuse-deterrence token injected from the
# captain-owned macOS login Keychain, and refuse an archive that cannot sign in: since accounts (M3,
# ADR-0016) sign-in is required, so the archived app must carry the production Clerk publishable key
# (`pk_live_`) and the Convex URL it syncs to (`REPTODAY_CLERK_PUBLISHABLE_KEY` and
# `REPTODAY_CONVEX_URL` in `ios/RepToday/project.yml`, set when the production backend is released). The token never appears in source, the generated Xcode
# project, a committed xcconfig, this command's arguments or its output: xcodebuild receives only the
# path to a mode-600 temporary xcconfig, which is removed on every exit, and both of xcodebuild's
# output streams pass through a filter that replaces the value with <redacted>.

set -euo pipefail
set +x

readonly KEYCHAIN_SERVICE="com.reptoday.analytics.production"
readonly KEYCHAIN_ACCOUNT="release-archive"
readonly EXPECTED_ENDPOINT="https://sensible-spider-810.convex.site"

# A path never starts with a dash, so `--help` is a question and must not start a release.
if [[ $# -lt 1 || $1 == -* ]]; then
    echo "usage: tools/archive-release.sh <archive-path> [additional xcodebuild arguments]" >&2
    exit 64
fi

archive_path=$1
shift

for argument in "$@"; do
    case "$argument" in
        -configuration|-configuration=*|-xcconfig|-xcconfig=*|-project|-project=*|-scheme|-scheme=*|-destination|-destination=*|-archivePath|-archivePath=*|-showBuildSettings|-showBuildSettingsForIndex|REPTODAY_ANALYTICS_ENDPOINT=*|REPTODAY_ANALYTICS_ENDPOINT\[*|REPTODAY_ANALYTICS_SECRET=*|REPTODAY_ANALYTICS_SECRET\[*|INFOPLIST_KEY_RepTodayAnalyticsEndpoint=*|INFOPLIST_KEY_RepTodayAnalyticsSecret=*|REPTODAY_COACH_*=*|REPTODAY_COACH_*\[*|INFOPLIST_KEY_RepTodayCoach*=*|INFOPLIST_KEY_RepTodayBuildConfiguration=*|REPTODAY_CLERK_*=*|REPTODAY_CLERK_*\[*|REPTODAY_CONVEX_*=*|REPTODAY_CONVEX_*\[*|INFOPLIST_KEY_RepTodayClerk*=*|INFOPLIST_KEY_RepTodayConvex*=*)
            echo "error: additional arguments cannot override the archive, telemetry, Coach or account configuration" >&2
            exit 64
            ;;
    esac
done

repo_root=$(git rev-parse --show-toplevel)
"$repo_root/tools/validate-production-telemetry.sh"
private_dir=$(mktemp -d "${TMPDIR:-/tmp}/reptoday-release.XXXXXX")
private_xcconfig="$private_dir/TelemetrySecrets.xcconfig"

cleanup() {
    rm -f "$private_xcconfig"
    rmdir "$private_dir" 2>/dev/null || true
}
trap cleanup EXIT HUP INT TERM

secret=$(security find-generic-password \
    -s "$KEYCHAIN_SERVICE" \
    -a "$KEYCHAIN_ACCOUNT" \
    -w 2>/dev/null) || {
    echo "error: production telemetry secret is missing from the macOS Keychain" >&2
    echo "see artifacts/reports/production-telemetry/validation.md for provisioning and rotation" >&2
    exit 78
}

if [[ ! "$secret" =~ ^[[:xdigit:]]{64}$ ]]; then
    echo "error: production telemetry secret has an unexpected format; rotate it before archiving" >&2
    exit 78
fi

umask 077
printf 'REPTODAY_ANALYTICS_SECRET = %s\n' "$secret" > "$private_xcconfig"

# xcodebuild prints every setting of an -xcconfig file before it builds ("Build settings from
# configuration file"), so without this filter the token would reach the terminal and any log the
# output is redirected to. The filter reads the value from the private xcconfig, never from an
# argument or the environment, and fails closed: if it cannot read the value, the archive stops.
redact_secret() {
    /usr/bin/perl -e '
        open(my $xcconfig, "<", $ARGV[0]) or die "error: cannot read the private xcconfig\n";
        my ($secret) = map { /^REPTODAY_ANALYTICS_SECRET = (\S+)$/ ? $1 : () } <$xcconfig>;
        close($xcconfig);
        defined $secret or die "error: the private xcconfig holds no token\n";
        $| = 1;
        while (my $line = <STDIN>) {
            $line =~ s/\Q$secret\E/<redacted>/g;
            print $line;
        }
    ' "$private_xcconfig"
}

# Standard output and standard error keep their own streams, each through its own filter: the
# inner pipe carries xcodebuild's standard error, and fd 3 carries its standard output to the outer
# pipe. pipefail and set -e still stop the script with xcodebuild's status when the archive fails.
{
    xcodebuild \
        -project "$repo_root/ios/RepToday/RepToday.xcodeproj" \
        -scheme RepToday \
        -configuration Release \
        -destination 'generic/platform=iOS' \
        -archivePath "$archive_path" \
        -xcconfig "$private_xcconfig" \
        archive \
        "$@" 2>&1 1>&3 3>&- | redact_secret 3>&- >&2
} 3>&1 | redact_secret

archive_plist="$archive_path/Products/Applications/RepToday.app/Info.plist"
if [[ ! -f "$archive_plist" ]]; then
    unset secret
    echo "error: archive did not produce the expected RepToday.app" >&2
    exit 1
fi

python3 "$repo_root/tools/validate-app-bundle-metadata.py" --release "$archive_plist"

python3 "$repo_root/tools/inspect-release-build.py" \
    --app "$archive_path/Products/Applications/RepToday.app" \
    --configuration Release \
    --scheme "$repo_root/ios/RepToday/RepToday.xcodeproj/xcshareddata/xcschemes/RepToday.xcscheme"

built_endpoint=$(/usr/libexec/PlistBuddy -c 'Print :RepTodayAnalyticsEndpoint' "$archive_plist" 2>/dev/null || true)
built_secret=$(/usr/libexec/PlistBuddy -c 'Print :RepTodayAnalyticsSecret' "$archive_plist" 2>/dev/null || true)
if [[ "$built_endpoint" != "$EXPECTED_ENDPOINT" || "$built_secret" != "$secret" ]]; then
    unset secret built_secret
    echo "error: archived app does not contain the expected production telemetry configuration" >&2
    exit 1
fi
unset secret built_secret
