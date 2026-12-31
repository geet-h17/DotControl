#!/bin/zsh
# Builds DotControl on this Mac and opens it. Safe to run again after an update.
cd "$(dirname "$0")" || exit 1
LOG="$PWD/build log.txt"
APP="$HOME/Applications/DotControl.app"
ID="local.dotcontrol.app"

finish() {
  echo
  echo "$1"
  echo "$1" >> "$LOG"
  echo "You can close this window."
  exit "$2"
}

echo "DotControl build, $(date)" > "$LOG"
echo "macOS $(sw_vers -productVersion), $(uname -m)" >> "$LOG"
echo "Building DotControl. This takes a minute or two."

if [[ "$(sw_vers -productVersion | cut -d. -f1)" -lt 13 ]]; then
  finish "DotControl needs macOS 13 or later." 1
fi
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
NEW="$WORK/DotControl.app"
mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources"
TARGET="$(uname -m)-apple-macosx13.0"

# Apple's command line tools sometimes keep an old file after an update, which stops
# every Swift build. So try each set of tools on a tiny test and use one that works.
cat > "$WORK/test.swift" <<'SWIFT'
import AppKit
import AVFoundation
import CoreBluetooth
import ServiceManagement
import Speech
import WebKit
print(NSApplication.shared)
SWIFT
CLT="/Library/Developer/CommandLineTools"
: > "$WORK/empty.modulemap"
cat > "$WORK/overlay.yaml" <<YAML
{ "version": 0, "case-sensitive": "false", "roots": [ { "type": "directory", "name": "$CLT/usr/include/swift",
  "contents": [ { "type": "file", "name": "module.modulemap", "external-contents": "$WORK/empty.modulemap" } ] } ] }
YAML

FLAGS=()
FOUND=""
try_tools() {
  local name="$1" folder="$2"
  shift 2
  [[ -d "$folder" ]] || return 1
  echo "Checking $name..."
  export DEVELOPER_DIR="$folder"
  FLAGS=("$@")
  if xcrun swiftc -typecheck -swift-version 5 -target "$TARGET" "${FLAGS[@]}" "$WORK/test.swift" > "$WORK/check.txt" 2>&1; then
    echo "using $name at $folder" >> "$LOG"
    xcrun swiftc --version >> "$LOG" 2>&1
    FOUND="$name"
    return 0
  fi
  echo "$name at $folder can't build:" >> "$LOG"
  grep -E "error|license|agree" "$WORK/check.txt" | cut -c1-300 | head -8 >> "$LOG"
  return 1
}

for xcode in /Applications/Xcode*.app(N) "$HOME"/Applications/Xcode*.app(N); do
  try_tools "Xcode" "$xcode/Contents/Developer" && break
done
[[ -n "$FOUND" ]] || try_tools "Command Line Tools" "$CLT"
[[ -n "$FOUND" ]] || try_tools "Command Line Tools with a workaround" "$CLT" -vfsoverlay "$WORK/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$WORK/overlay.yaml"

if [[ -z "$FOUND" ]]; then
  if grep -qiE "license|agree" "$LOG"; then
    finish "Open Xcode once and accept its licence, then run this again." 1
  fi
  if [[ ! -d "$CLT" ]]; then
    xcode-select --install
    finish "Apple's developer tools are needed. Finish the install that just opened, then run this again." 1
  fi
  finish "Apple's developer tools on this Mac can't build apps right now. Tell Claude: it can read \"build log.txt\" in this folder." 1
fi

echo "Building with $FOUND..."
if ! xcrun swiftc -O -swift-version 5 -target "$TARGET" "${FLAGS[@]}" Sources/**/*.swift -o "$NEW/Contents/MacOS/DotControl" > "$WORK/build.txt" 2>&1; then
  grep -A4 "error:" "$WORK/build.txt" | cut -c1-400 | head -200 >> "$LOG"
  grep "error:" "$WORK/build.txt" | cut -c1-300 | head -10
  finish "The build didn't work. Tell Claude: it can read \"build log.txt\" in this folder." 1
fi
cp Resources/Info.plist "$NEW/Contents/Info.plist"
cp Resources/window.html Resources/menu.html Resources/AppIcon.icns "$NEW/Contents/Resources/"
# A certificate that stays the same lets macOS keep your permissions across rebuilds.
# Without one, sign ad hoc.
SIGNER="DotControl Local Signing"
security find-certificate -c "$SIGNER" >/dev/null 2>&1 || SIGNER="-"
if ! codesign --force --sign "$SIGNER" --identifier "$ID" "$NEW" >> "$LOG" 2>&1; then
  finish "The app couldn't be signed. Tell Claude: it can read \"build log.txt\" in this folder." 1
fi

osascript -e "tell application id \"$ID\" to quit" >/dev/null 2>&1
for try in 1 2 3 4 5 6; do pgrep -x DotControl >/dev/null || break; sleep 0.5; done

mkdir -p "$HOME/Applications"
if [[ -d "$APP" ]]; then
  # If macOS will see a different app, clear its old Accessibility entry.
  # This has to run while the old app is still there, or tccutil can't find it.
  requirement() { codesign -d -r- "$1" 2>/dev/null | grep designated; }
  if [[ "$(requirement "$APP")" != "$(requirement "$NEW")" ]]; then
    tccutil reset Accessibility "$ID" >> "$LOG" 2>&1
  fi
  rm -rf "$APP"
fi
if ! ditto "$NEW" "$APP"; then
  finish "The app couldn't be copied to your Applications folder." 1
fi
open "$APP"
finish "Done. DotControl is in your menu bar, at the top right of the screen." 0
