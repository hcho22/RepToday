#!/bin/bash
# Tries a simulator that starts from the files another one kept after its first start.
#   kept-trial.sh first <iOS major> <device>   first start and the build together, then packs the simulator's files
#   kept-trial.sh rest                         starts a new simulator from the unpacked files, then runs the tests on it
set -u
out=$PWD/kept-trial; mkdir -p "$out"; devices=~/Library/Developer/CoreSimulator/Devices
say() { echo "$(date +%T) $*" | tee -a "$out/timings.txt"; }
timed() { local n=$1 s; shift; s=$(date +%s); "$@" > "$out/$n.log" 2>&1; say "$n exit=$? $(( $(date +%s) - s ))s load$(sysctl -n vm.loadavg) $(sysctl -n vm.swapusage | grep -oE 'used = [0-9.M]+')"; }
busy() { top -l 2 -n 0 -s 10 | grep -E '^CPU usage' | tail -1 | awk '{print int(100 - $7)}'; }
idle() { local s b n=0; s=$(date +%s); while [ $(( $(date +%s) - s )) -lt "$1" ]; do b=$(busy); echo "$(date +%T) $b" >> "$out/busy.txt"; if [ "$b" -lt 25 ]; then n=$((n + 1)); else n=0; fi; [ $n -ge 2 ] && break; done; say "quiet after $(( $(date +%s) - s ))s, busy ${b}%"; }
SIGN=(CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=)
if [ "$1" = first ]; then
  runtime=$(xcrun simctl list runtimes available -j | jq -r --arg m "iOS-$2-" '[.runtimes[]|select(.identifier|contains($m))]|sort_by(.version|split(".")|map(tonumber))|last|.identifier')
  A=$(xcrun simctl create kept-first "$3" "$runtime"); say "$runtime $A"; echo "$runtime|$3" > "$out/kind"
  timed resolve xcodebuild -resolvePackageDependencies -project ios/RepToday/RepToday.xcodeproj -scheme RepToday -derivedDataPath build/dd
  timed first-start xcrun simctl bootstatus "$A" -b
  timed build xcodebuild -project ios/RepToday/RepToday.xcodeproj -scheme RepToday -configuration Debug -destination "platform=iOS Simulator,id=$A" -derivedDataPath build/dd "${SIGN[@]}" build-for-testing
  idle 600
  timed shutdown xcrun simctl shutdown "$A"
  du -sh "$devices/$A/data" | tee -a "$out/timings.txt"
  timed pack tar -C "$devices/$A" --zstd -cf kept.tzst data
  say "$(du -m kept.tzst)"; xcrun simctl delete "$A"; exit 0
fi
IFS='|' read -r runtime device < "$out/kind"
make() { local u; u=$(xcrun simctl create "$1" "$device" "$runtime"); rm -rf "$devices/$u/data"; tar -C "$devices/$u" -xf kept.tzst; echo "$u"; }
sudo purge; s=$(date +%s); B=$(make kept-b); say "unpack $(( $(date +%s) - s ))s"
timed kept-start xcrun simctl bootstatus "$B" -b
idle 240
( while sleep 20; do echo "$(date +%T) $(top -l 1 -n 0 | grep -E '^(CPU|PhysMem)' | tr '\n' ' ') $(sysctl -n vm.swapusage)"; done > "$out/during.txt" ) & w=$!
bash tools/parts-trial.sh 1 "$out/one" build/dd/Build/Products "$B" 2>&1 | tee -a "$out/timings.txt"
C=$(make kept-c); timed kept-start-2 xcrun simctl bootstatus "$C" -b
bash tools/parts-trial.sh 2 "$out/two" build/dd/Build/Products "$B" "$C" 2>&1 | tee -a "$out/timings.txt"
kill $w; rm -rf "$out"/one/dd* "$out"/two/dd*; gzip "$out"/one/*.log "$out"/two/*.log; cat "$out/busy.txt" | tr '\n' ' '
