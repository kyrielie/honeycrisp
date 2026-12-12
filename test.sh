#!/usr/bin/env bash
# Run Honeycrisp's lint and test suite locally, aligned with CI and Ambrosia's runner.
#
# Usage:
#   ./test.sh                     Run SwiftLint + XcodeGen + full test suite
#   ./test.sh --no-lint           Skip SwiftLint, run tests only
#   ./test.sh --lint-only         Run SwiftLint only, skip tests
#   ./test.sh --no-gen            Skip xcodegen generate
#   ./test.sh --filter PATTERN    Run only tests matching PATTERN
#                                 (xcodebuild -only-testing:PATTERN, e.g.
#                                 HoneycrispTests/ChapterHostNavigationTests)
#   ./test.sh -q | --quiet        Suppress xcodebuild output; print summary only
#   ./test.sh -h | --help         Show this message
#
# Environment overrides:
#   HONEYCRISP_TEST_DESTINATION   Default: platform=macOS,arch=arm64
#   HONEYCRISP_DERIVED_DATA       Default: DerivedData/Tests
#   HONEYCRISP_RESULT_BUNDLE      Default: DerivedData/Tests/Honeycrisp-latest.xcresult

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$repo_root"

RUN_LINT=1
RUN_TESTS=1
RUN_GEN=1
QUIET=0
FILTER=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-lint)
      RUN_LINT=0
      shift
      ;;
    --lint-only)
      RUN_TESTS=0
      shift
      ;;
    --no-gen)
      RUN_GEN=0
      shift
      ;;
    --filter)
      FILTER="${2:?--filter requires a PATTERN argument}"
      shift 2
      ;;
    -q|--quiet)
      QUIET=1
      shift
      ;;
    -h|--help)
      sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      echo "Run './test.sh --help' for usage." >&2
      exit 1
      ;;
  esac
done

status=0
results_file="$repo_root/testresults.txt"
{
  echo "Honeycrisp test run: $(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  echo "Command: $0 $*"
  echo ""
} > "$results_file"

if [[ "$RUN_LINT" -eq 1 ]]; then
  if command -v swiftlint >/dev/null 2>&1; then
    echo "==> Running SwiftLint"
    echo "=== SwiftLint ===" >> "$results_file"
    set +e
    swiftlint lint >> "$results_file"
    lint_status=$?
    set -e
    if [[ "$lint_status" -ne 0 ]]; then
      echo "==> SwiftLint failed" >&2
      status=1
    else
      echo "SwiftLint passed" >> "$results_file"
    fi
    echo "" >> "$results_file"
  else
    echo "==> SwiftLint not installed, skipping (install with: brew install swiftlint)" >&2
    echo "    or re-run with --no-lint to silence this notice." >&2
  fi
fi

if [[ "$RUN_TESTS" -eq 1 ]]; then
  if ! command -v xcodebuild >/dev/null 2>&1; then
    echo "xcodebuild is required. Install Xcode and its command line tools." >&2
    exit 1
  fi

  if [[ "$RUN_GEN" -eq 1 ]]; then
    if ! command -v xcodegen >/dev/null 2>&1; then
      echo "xcodegen is required. Install it with: brew install xcodegen" >&2
      exit 1
    fi
    echo "==> Generating Honeycrisp.xcodeproj"
    xcodegen generate >/dev/null
  fi

  # Tests report numbers to files, not to stdout: build/diagnostics/ (gitignored) is cleared here
  # and filled by TestDiagnostics during the run. environment.txt records the toolchain used.
  diagnostics_dir="$repo_root/build/diagnostics"
  rm -rf "$diagnostics_dir"
  mkdir -p "$diagnostics_dir"
  {
    date -u +"%Y-%m-%dT%H:%M:%SZ"
    sw_vers
    xcodebuild -version
    uname -m
  } > "$diagnostics_dir/environment.txt"

  test_destination="${HONEYCRISP_TEST_DESTINATION:-platform=macOS,arch=arm64}"
  derived_data_path="${HONEYCRISP_DERIVED_DATA:-$repo_root/DerivedData/Tests}"
  result_bundle="${HONEYCRISP_RESULT_BUNDLE:-$derived_data_path/Honeycrisp-latest.xcresult}"
  log_file="$derived_data_path/Honeycrisp-test-output.log"

  mkdir -p "$derived_data_path"
  rm -rf "$result_bundle"

  xcodebuild_args=(
    -project Honeycrisp.xcodeproj
    -scheme Honeycrisp
    -destination "$test_destination"
    -derivedDataPath "$derived_data_path"
    -resultBundlePath "$result_bundle"
    CODE_SIGNING_ALLOWED=NO
    CODE_SIGNING_REQUIRED=NO
    CODE_SIGN_IDENTITY=""
    test
  )

  if [[ -n "$FILTER" ]]; then
    xcodebuild_args=(-only-testing:"$FILTER" "${xcodebuild_args[@]}")
  fi

  echo "==> Running tests (xcodebuild test -scheme Honeycrisp)"
  test_status=0
  set +e
  if [[ "$QUIET" -eq 1 ]]; then
    xcodebuild "${xcodebuild_args[@]}" >"$log_file" 2>&1
    test_status=$?
  elif command -v xcbeautify >/dev/null 2>&1; then
    xcodebuild "${xcodebuild_args[@]}" 2>&1 | tee "$log_file" | xcbeautify
    test_status=${PIPESTATUS[0]}
  else
    xcodebuild "${xcodebuild_args[@]}" 2>&1 | tee "$log_file"
    test_status=${PIPESTATUS[0]}
  fi
  set -e

  if [[ "$test_status" -ne 0 ]]; then
    status=1
    echo "==> Honeycrisp tests failed (exit $test_status)" >&2
    if [[ "$QUIET" -eq 1 ]]; then
      grep -E "error:|Test Case .* failed" "$log_file" | head -n 40 >&2 || true
      echo "    Full output:   $log_file" >&2
    fi
    echo "    Result bundle: $result_bundle" >&2
  else
    echo "==> Honeycrisp tests passed"
    echo "    Result bundle: $result_bundle"
  fi

  {
    echo "=== Xcode Tests (Honeycrisp) ==="
    if [[ "$test_status" -ne 0 ]]; then
      grep -E "error:|Test Case .* failed" "$log_file" | head -n 80 || true
    fi
    if [[ -d "$result_bundle" ]]; then
      xcrun xcresulttool get test-results summary --path "$result_bundle" 2>&1 || true
    fi
    echo ""
  } >> "$results_file"

  echo "Diagnostics written to $diagnostics_dir:"
  ls -1 "$diagnostics_dir"
fi

echo "==> Results written to $results_file"

if [[ "$status" -eq 0 ]]; then
  echo "==> All checks passed"
else
  echo "==> One or more checks failed" >&2
fi

exit "$status"
