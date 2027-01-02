#!/bin/sh
# Builds once, then runs the package and app tests side by side. Pass a simulator name to use another iPad,
# and `app` after it to leave out the package tests, which GitHub runs as a job of their own.
cd "$(dirname "$0")" || exit 1
to="platform=iOS Simulator,name=${1:-iPad Pro 11-inch (M5)}"

# Limit concurrent local xcodebuild invocations across worktrees to avoid CPU/RAM/swap thrashing.
max_slots="${DENDRITE_MAX_XCODE_BUILDS:-2}"
case "$max_slots" in
''|*[!0-9]*|0) max_slots=2 ;;
esac
slot_root="${TMPDIR:-/tmp}"
slot_root="${slot_root%/}/dendrite-xcodebuild-slots"
mkdir -p "$slot_root"

held_slot=""
release_slot() {
    if [ -n "$held_slot" ]; then
        rm -rf "$held_slot"
        held_slot=""
    fi
}
trap release_slot EXIT
trap 'release_slot; exit 129' HUP
trap 'release_slot; exit 130' INT
trap 'release_slot; exit 143' TERM

acquire_slot() {
    announced=0
    while :; do
        i=1
        while [ "$i" -le "$max_slots" ]; do
            candidate="$slot_root/slot-$i"
            if mkdir "$candidate" 2>/dev/null; then
                printf '%s\n' "$$" > "$candidate/pid"
                held_slot="$candidate"
                return 0
            fi
            # Reap stale slots whose owning PID is no longer running.
            if [ -f "$candidate/pid" ]; then
                owner=$(cat "$candidate/pid" 2>/dev/null)
                case "$owner" in
                ''|*[!0-9]*)
                    ;;
                *)
                    if ! kill -0 "$owner" 2>/dev/null && ! ps -p "$owner" >/dev/null 2>&1; then
                        stale="$slot_root/.reap-$$-$i"
                        if mv "$candidate" "$stale" 2>/dev/null; then
                            recheck=$(cat "$stale/pid" 2>/dev/null)
                            if [ "$recheck" = "$owner" ]; then
                                rm -rf "$stale"
                            else
                                mv "$stale" "$candidate" 2>/dev/null || rm -rf "$stale"
                            fi
                            continue
                        fi
                    fi
                    ;;
                esac
            elif find "$candidate" -maxdepth 0 -mmin +1 2>/dev/null | grep -q .; then
                stale="$slot_root/.reap-$$-$i"
                if mv "$candidate" "$stale" 2>/dev/null; then
                    if [ ! -f "$stale/pid" ]; then
                        rm -rf "$stale"
                    else
                        mv "$stale" "$candidate" 2>/dev/null || rm -rf "$stale"
                    fi
                    continue
                fi
            fi
            i=$((i + 1))
        done
        if [ "$announced" = 0 ]; then
            echo "Waiting for xcodebuild slot (max $max_slots in $slot_root)..." >&2
            announced=1
        fi
        sleep 1
    done
}

acquire_slot

# Share SwiftPM checkouts across worktrees so each worktree does not re-clone GRDB.
spm_cache="${DENDRITE_SPM_CACHE:-$HOME/Library/Caches/Dendrite/SourcePackages}"
mkdir -p "$spm_cache"

app() {
    xcodebuild "$@" -project Dendrite.xcodeproj -scheme Dendrite -destination "$to" \
        -derivedDataPath DerivedData -clonedSourcePackagesDirPath "$spm_cache" 2>&1
}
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
