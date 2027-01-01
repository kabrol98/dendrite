#!/bin/sh
# Builds once, then runs the package and app tests side by side. Pass a simulator name to use another iPad,
# and `app` after it to leave out the package tests, which GitHub runs as a job of their own.
cd "$(dirname "$0")" || exit 1
to="platform=iOS Simulator,name=${1:-iPad Pro 11-inch (M5)}"
app() { xcodebuild "$@" -project Dendrite.xcodeproj -scheme Dendrite -destination "$to" -derivedDataPath DerivedData 2>&1; }
mkdir -p DerivedData
# Most app tests need the main thread. Started all at once, some wait minutes for it on a slow machine and time out.
export TEST_RUNNER_SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=8
# Stop here if the build fails. Otherwise the last build's tests would run and pass.
app build-for-testing -quiet > DerivedData/build.log; built=$?
grep -E 'error:|warning:|FAILED' DerivedData/build.log | sort -u
[ $built = 0 ] || exit 1
result=DerivedData/tests.xcresult
rm -rf "$result"
if [ "$2" = app ]; then true & else ../Packages/DendriteCore/test.sh > DerivedData/core.log 2>&1 & fi; core=$!
app test-without-building -resultBundlePath "$result" > DerivedData/app.log; appstatus=$?
wait $core; corestatus=$?
[ "$2" = app ] || grep -E '✘|error:|Test run with' DerivedData/core.log
grep -E '✘|↳|Fields without their names' DerivedData/app.log
xcrun xcresulttool get test-results summary --path "$result" | grep -E '"(result|passedTests|failedTests|skippedTests)"'
[ $appstatus = 0 ] && [ $corestatus = 0 ]
