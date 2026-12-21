#!/usr/bin/env bash
# Runs the unit tests on an iPhone simulator with the newest iOS runtime.
# Used by both workflows; DEVELOPER_DIR (set there) picks the Xcode.
set -euo pipefail

xcodebuild -version
UDID=$("$(dirname "$0")/newest-iphone-simulator.sh")
xcodebuild test \
  -project runboard/runboard.xcodeproj \
  -scheme runboard \
  -destination "platform=iOS Simulator,id=$UDID" \
  -only-testing:runboardTests \
  -quiet \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO
