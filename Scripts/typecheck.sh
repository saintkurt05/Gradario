#!/bin/zsh
# Type-checks Models + Shared + Engine + Data plus the feature folders you name, without a full build.
# Lets each teammate check their own code while other folders are half-written.
#   Scripts/typecheck.sh Home Tasks Personal
# Folders you don't name are replaced by the Lead's contract stubs in Scripts/stubs.
set -e
cd "${0:A:h}/.."
files=(Sources/Models/*.swift Sources/Shared/*.swift Sources/Engine/**/*.swift Sources/Data/**/*.swift)
for f in Home Tasks Personal Schedule Courses Grades TermTransition; do
  if [[ " $* " == *" $f "* ]]; then files+=(Sources/Features/$f/**/*.swift(N)); else files+=(Scripts/stubs/$f/*.swift(N)); fi
done
dev=$(xcode-select -p)
xcrun -sdk iphonesimulator swiftc -typecheck -swift-version 5 -target arm64-apple-ios18.0-simulator \
  -plugin-path "$dev/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins" \
  -plugin-path "$dev/Platforms/iPhoneOS.platform/Developer/usr/lib/swift/host/plugins" \
  $files && echo "typecheck OK"
