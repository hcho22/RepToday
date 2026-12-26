#!/bin/bash
# Tries ways to run the unit suite on simulators that start from kept files.
#   kept-trial.sh 18 <device>   two copies that xcodebuild makes and feeds itself, then two simulators with fixed halves
#   kept-trial.sh 26 <device>   what keeps the Mac busy, the suite on one simulator, then again without the busiest jobs
set -u
out=$PWD/kept-trial; mkdir -p "$out"; devices=~/Library/Developer/CoreSimulator/Devices; products=build/dd/Build/Products
say() { echo "$(date +%T) $*" | tee -a "$out/timings.txt"; }
timed() { local n=$1 s; shift; s=$(date +%s); "$@" > "$out/$n.log" 2>&1; say "$n exit=$? $(( $(date +%s) - s ))s load$(sysctl -n vm.loadavg) $(sysctl -n vm.swapusage | grep -oE 'used = [0-9.M]+')"; }
within() { local n=$1 p k c; shift; "$@" & p=$!; ( sleep "$n"; kill $p ) 2> /dev/null & k=$!; wait $p; c=$?; pkill -P $k; return $c; }
SIGN=(CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=)
LIMITS=(-test-timeouts-enabled YES -default-test-execution-time-allowance 300 -maximum-test-execution-time-allowance 600)
tests() { grep -E 'Executed [0-9]+ tests' "$1" | tail -1; grep -cE "^Test case '.*' passed|^Test Case '.*' passed" "$1"; grep -E "^Test [Cc]ase '.*' failed" "$1" | head -5; }
runtime=$(xcrun simctl list runtimes available -j | jq -r --arg m "iOS-$1-" '[.runtimes[]|select(.identifier|contains($m))]|sort_by(.version|split(".")|map(tonumber))|last|.identifier'); device=$2; say "$runtime"
make() { local u; u=$(xcrun simctl create "$1" "$device" "$runtime"); rm -rf "$devices/$u/data"; tar -C "$devices/$u" -xf kept.tzst; echo "$u"; }
timed resolve xcodebuild -resolvePackageDependencies -project ios/RepToday/RepToday.xcodeproj -scheme RepToday -derivedDataPath build/dd
A=$(make kept-a); say "unpacked"
timed build xcodebuild -project ios/RepToday/RepToday.xcodeproj -scheme RepToday -configuration Debug -destination "platform=iOS Simulator,id=$A" -derivedDataPath build/dd "${SIGN[@]}" build-for-testing
run=$(ls $products/*.xctestrun | head -1)
sampling() { while sleep 25; do date +"== %T"; sudo top -l 2 -s 6 -n 45 -o cpu -stats pid,cpu,mem,command | awk '/^Processes/{n++} n==2'; done; }
if [ "$1" = 18 ]; then
  ( while sleep 20; do date +%T; xcrun simctl --set testing list devices | grep -E 'Clone|Booted'; done > "$out/clones.txt" 2>&1 ) & w=$!
  timed pair within 1500 xcodebuild test-without-building -xctestrun "$run" -destination "platform=iOS Simulator,id=$A" -derivedDataPath "$out/dd-pair" "${LIMITS[@]}" -parallel-testing-enabled YES -parallel-testing-worker-count 2
  tests "$out/pair.log" | tee -a "$out/timings.txt"; kill $w
  B=$(make kept-b); timed start-a within 300 xcrun simctl bootstatus "$A" -b; timed start-b within 300 xcrun simctl bootstatus "$B" -b
  bash tools/parts-trial.sh 2 "$out/two" $products "$A" "$B" 2>&1 | tee -a "$out/timings.txt"
else
  suite() { sampling > "$out/$1-top.txt" 2>&1 & w=$!; timed "$1" within 1700 xcodebuild test-without-building -xctestrun "$run" -destination "platform=iOS Simulator,id=$A" -derivedDataPath "$out/dd-$1" "${LIMITS[@]}"; kill $w; tests "$out/$1.log" | tee -a "$out/timings.txt"; }
  timed start within 300 xcrun simctl bootstatus "$A" -b
  sleep 40; sudo spindump -notarget 10 10 -o "$out/idle-spindump.txt" > /dev/null 2>&1; say "spindump"
  ( sleep 300; xcrun simctl spawn "$A" launchctl list > "$out/labels.txt" ) &
  suite as-is
  python3 -I tools/hot-jobs.py "$out/as-is-top.txt" "$out/labels.txt" > "$out/hot.txt"; cat "$out/hot.txt"
  timed shutdown xcrun simctl shutdown "$A"; sudo mdutil -a -i off > "$out/mdutil.txt" 2>&1
  flags=(); while read -r _ label; do flags+=("--disabledJob=$label"); done < "$out/hot.txt"
  timed start-slim within 300 bash -c 'xcrun simctl boot "$@" && xcrun simctl bootstatus "$1"' _ "$A" "${flags[@]}"
  suite slim
fi
rm -rf "$out"/dd-* "$out"/two/dd*; gzip "$out"/*.log "$out"/*/*.log "$out"/*spindump.txt 2> /dev/null; true
