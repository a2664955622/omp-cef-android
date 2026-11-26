#!/usr/bin/env bash
# Copy this layer into an existing samp-mobile checkout.
#
#   ./scripts/install-into-samp-mobile.sh /path/to/samp-mobile [--force]
#
# Refuses to overwrite an existing Cef/ directory unless --force is given, so a
# second run cannot silently clobber local edits.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOST="${1:-}"
FORCE="${2:-}"

if [ -z "$HOST" ]; then
    echo "usage: $0 <path-to-samp-mobile> [--force]" >&2
    exit 1
fi

if [ ! -d "$HOST/app/src/main/cpp/SAMPMOBILE" ] || [ ! -d "$HOST/app/src/main/java/com/sampmobile" ]; then
    echo "error: $HOST does not look like a samp-mobile checkout" >&2
    echo "       (missing app/src/main/cpp/SAMPMOBILE or app/src/main/java/com/sampmobile)" >&2
    exit 1
fi

CEF_DST="$HOST/app/src/main/cpp/SAMPMOBILE/Cef"
JAVA_DST="$HOST/app/src/main/java/com/sampmobile/game/ui/cef"
TEST_DST="$HOST/tests/cef"

if [ -e "$CEF_DST" ] && [ "$FORCE" != "--force" ]; then
    echo "error: $CEF_DST already exists; re-run with --force to overwrite" >&2
    exit 1
fi

mkdir -p "$CEF_DST" "$JAVA_DST" "$TEST_DST"
rm -rf "${CEF_DST:?}"/* "${JAVA_DST:?}"/*
cp -a "$HERE/native/Cef/." "$CEF_DST/"
cp -a "$HERE/android/ui/cef/." "$JAVA_DST/"
cp -a "$HERE/tests/cef/." "$TEST_DST/"

echo "native  -> $CEF_DST"
echo "java    -> $JAVA_DST"
echo "tests   -> $TEST_DST"

# The host must glob the new sources, otherwise CefBrowser/CefSession are simply
# not compiled and the Java side fails at System.loadLibrary time with
# UnsatisfiedLinkError on the first native call.
CMAKE="$HOST/app/src/main/cpp/SAMPMOBILE/CMakeLists.txt"
if [ -f "$CMAKE" ] && ! grep -q 'Cef/\*\.cpp' "$CMAKE"; then
    echo
    echo "WARNING: $CMAKE does not glob Cef/*.cpp."
    echo "         Add the snippet from docs/INTEGRATION.md section 2, or the"
    echo "         native library will link without the CEF layer."
fi

cat <<'EOF'

Next steps:
  1. add ${CEF_SOURCES} to add_library(...) in SAMPMOBILE/CMakeLists.txt
     and the six hook calls from docs/INTEGRATION.md section 3
  2. wire CefManager into your activity (section 4)
  3. ./gradlew :app:assembleDebug
EOF
