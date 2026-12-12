#!/usr/bin/env bash
set -euo pipefail

# Side-by-side flow engine evaluation helper.
# Usage:
#   ./scripts/eval-flow-engines.sh --bench
#   ./scripts/eval-flow-engines.sh /path/to/book.epub [chapterhost|flowsurface|windoweddom|singlechapter]

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

if [[ "${1:-}" == "--bench" ]]; then
  echo "Running FlowEngineComparisonTests..."
  xcodegen generate
  xcodebuild test \
    -scheme Honeycrisp \
    -destination "platform=macOS" \
    -only-testing:HoneycrispTests/FlowEngineComparisonTests
  echo ""
  echo "Benchmark report written to:"
  echo "  $ROOT_DIR/build/diagnostics/flow-engine-comparison.md"
  if [[ -f "$ROOT_DIR/build/diagnostics/flow-engine-comparison.md" ]]; then
    echo ""
    cat "$ROOT_DIR/build/diagnostics/flow-engine-comparison.md"
  fi
  exit 0
fi

BOOK_PATH="${1:-}"
ENGINE="${2:-}"

if [[ -z "$BOOK_PATH" ]]; then
  echo "Usage:"
  echo "  $0 --bench"
  echo "  $0 /path/to/book.epub [chapterhost|flowsurface|windoweddom|singlechapter]"
  exit 1
fi

APP_PATH="${HONEYCRISP_APP_PATH:-$ROOT_DIR/build/Build/Products/Debug/Honeycrisp.app}"
if [[ ! -d "$APP_PATH" ]]; then
  echo "Built app not found at $APP_PATH."
  echo "Build once with: xcodegen generate && xcodebuild build -scheme Honeycrisp -derivedDataPath build"
  exit 1
fi

if [[ -n "$ENGINE" ]]; then
  echo "Launching Honeycrisp with HONEYCRISP_FLOW_ENGINE=$ENGINE on $BOOK_PATH"
  HONEYCRISP_FLOW_ENGINE="$ENGINE" open -n "$APP_PATH" --args "$BOOK_PATH"
  exit 0
fi

for mode in chapterhost flowsurface windoweddom singlechapter; do
  echo "Launch command for $mode:"
  echo "  HONEYCRISP_FLOW_ENGINE=$mode open -n \"$APP_PATH\" --args \"$BOOK_PATH\""
done
