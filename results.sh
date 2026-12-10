#!/usr/bin/env bash
# Summarize an Xcode .xcresult test bundle into testresults.txt and stdout.
#
# Usage:
#   ./results.sh [path/to/Test.xcresult] [--out FILE]
#
# If no bundle path is given, uses $HONEYCRISP_RESULT_BUNDLE or the newest
# .xcresult bundle under DerivedData/Tests.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$repo_root"

BUNDLE=""
OUT_FILE="$repo_root/testresults.txt"

while [[ $# -gt 0 ]]; do
  case "$1" in
    -o|--out)
      OUT_FILE="${2:?--out requires a FILE path}"
      shift 2
      ;;
    -h|--help)
      sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      if [[ -z "$BUNDLE" ]]; then
        BUNDLE="$1"
      else
        echo "Unknown argument: $1" >&2
        exit 1
      fi
      shift
      ;;
  esac
done

if [[ -z "$BUNDLE" ]]; then
  if [[ -n "${HONEYCRISP_RESULT_BUNDLE:-}" && -d "$HONEYCRISP_RESULT_BUNDLE" ]]; then
    BUNDLE="$HONEYCRISP_RESULT_BUNDLE"
  elif [[ -d "$repo_root/DerivedData/Tests/Honeycrisp-latest.xcresult" ]]; then
    BUNDLE="$repo_root/DerivedData/Tests/Honeycrisp-latest.xcresult"
  else
    BUNDLE="$(find "$repo_root/DerivedData/Tests" -maxdepth 4 -name "*.xcresult" -print 2>/dev/null | xargs -r ls -td 2>/dev/null | head -n 1 || true)"
  fi
fi

if [[ -z "$BUNDLE" || ! -d "$BUNDLE" ]]; then
  echo "No .xcresult bundle found. Run ./test.sh first or pass a bundle path." >&2
  exit 1
fi

echo "==> Reading test results from $BUNDLE"
xcrun xcresulttool get test-results summary --path "$BUNDLE" | tee "$OUT_FILE"
echo "==> Wrote summary to $OUT_FILE"
