#!/bin/zsh
# Runs the unit tests against Models + Shared + Engine + Data only, in a temporary copy, so UI folders
# that are still being written can't break the build. Optional argument: simulator name.
set -e
root="${0:A:h}/.."
tmp="${TMPDIR:-/tmp}/kt-engine"; mkdir -p "$tmp/p"
rsync -a --delete --exclude Sources/Features --exclude Sources/App --exclude .claude --exclude "Phone Backups" "$root/" "$tmp/p/"
mkdir -p "$tmp/p/Sources/App"
cat > "$tmp/p/Sources/App/HostApp.swift" <<'S'
import SwiftUI
@main struct HostApp: App { var body: some Scene { WindowGroup { Color.clear } } }
S
xcodebuild test -quiet -project "$tmp/p/KurtsTracker.xcodeproj" -scheme KurtsTracker \
  -destination "platform=iOS Simulator,name=${1:-iPhone 17}" -derivedDataPath "$tmp/dd" CODE_SIGNING_ALLOWED=NO && echo "engine tests OK"
