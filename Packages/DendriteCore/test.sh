#!/bin/sh
# Runs the tests. Command Line Tools ship Swift Testing outside the default search paths,
# so point at it there. With full Xcode selected this is plain `swift test`.
set -e
cd "$(dirname "$0")"
dev=$(xcode-select -p)
case "$dev" in
*/CommandLineTools)
    frameworks="$dev/Library/Developer/Frameworks"
    exec swift test \
        -Xswiftc -F -Xswiftc "$frameworks" -Xlinker -F -Xlinker "$frameworks" \
        -Xlinker -rpath -Xlinker "$frameworks" \
        -Xlinker -rpath -Xlinker "$dev/Library/Developer/usr/lib" "$@" ;;
*) exec swift test "$@" ;;
esac
