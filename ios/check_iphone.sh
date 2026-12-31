#!/bin/bash
# Runs the UI tests on an iPhone simulator and leaves the log and screenshots in dist/checks.
out="$1/checks"
mkdir -p "$out"
phone=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
phones = [d for r, devices in sorted(json.load(sys.stdin)["devices"].items()) if "iOS" in r
          for d in devices if d["name"].startswith("iPhone")]
print(phones[-1]["udid"])')
xcrun simctl boot "$phone"
xcrun simctl bootstatus "$phone" -b
( xcodebuild test -project ios/VOTube.xcodeproj -scheme VOTube -destination "id=$phone" \
    -derivedDataPath build-tests -resultBundlePath checks.xcresult CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- > "$out/test.log" 2>&1 ) &
job=$!
( sleep 660; pkill -TERM xcodebuild ) > /dev/null 2>&1 & timer=$!
wait $job
echo "xcodebuild exit: $?" >> "$out/test.log"
kill $timer
xcrun xcresulttool export attachments --path checks.xcresult --output-path "$out/shots"
xcrun simctl shutdown "$phone"
cat "$out"/shots/*.txt 2>/dev/null | sed 's/^/STATUS /'
grep -E "STATUS|error:|passed|failed" "$out/test.log" | tail -60
