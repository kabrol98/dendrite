#!/bin/sh
# How long the main thread works after one answer with years of data, and to open the app and Today after 90 days, in a release build on the
# simulator. An iPad takes longer.
# `DEBUG` only lets the tests use the demo provider. The code is optimized as in the app.
cd "$(dirname "$0")" || exit 1
mkdir -p DerivedData
TEST_RUNNER_MEASURE=1 xcodebuild test -project Dendrite.xcodeproj -scheme Dendrite -configuration Release -destination "platform=iOS Simulator,name=${1:-iPad Pro 11-inch (M5)}" \
    -derivedDataPath DerivedData/Measure ENABLE_TESTABILITY=YES SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG -only-testing:DendriteTests/MainThreadTests -only-testing:DendriteTests/LongHistoryTests > DerivedData/measure.log 2>&1
status=$?
grep -aE 'MEASURED|error:|✘' DerivedData/measure.log | cut -c1-300
exit $status
