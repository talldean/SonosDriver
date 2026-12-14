#!/usr/bin/env bash
# test.sh — run SonosDriver's tests in the simulator (Dean, Dec 13: a few every time, the rest now and then).
#
# Usage:
#   ./test.sh                # smoke set + the tests for files changed since the last passing run
#   ./test.sh --all          # the whole suite
#   ./test.sh --since <rev>  # smoke + the tests for files changed since <rev>
#   ./test.sh --list         # only print which test files would run
#   SIM_NAME="iPad Pro 13-inch (M5)" ./test.sh   # another simulator
#
# What runs is set in SonosDriverTests/TestSets.txt (Test owns it). A passing run records its
# commit in build/last-tested, so the next plain run covers everything changed since.
# Run --all at the start of each session, before marking a stable release or a TestFlight upload,
# and whenever a run picks "ALL".

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

PROJECT="SonosDriver.xcodeproj"
SCHEME="SonosDriver"
DERIVED="$ROOT/build/DerivedData"
LOG="$ROOT/build/test.log"
SETS="SonosDriverTests/TestSets.txt"
MARK="$ROOT/build/last-tested"
SIM_NAME="${SIM_NAME:-iPhone 18 Pro}"

red()   { printf '\033[31m%s\033[0m\n' "$*" >&2; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }
die()   { red "Error: $*"; exit 1; }

MODE="changed"; SINCE=""; LIST_ONLY=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --all) MODE="all" ;;
    --since) SINCE="${2:-}"; [[ -n "$SINCE" ]] || die "--since needs a commit"; shift ;;
    --list) LIST_ONLY=1 ;;
    *) die "Unknown option $1 (see the top of test.sh)" ;;
  esac
  shift
done

# The test files to run, one per line.
pick_files() {
  grep -E '^smoke:' "$SETS" | sed 's/^smoke://' | tr ' ' '\n'
  local base="$SINCE"
  if [[ -z "$base" ]]; then
    if [[ -f "$MARK" ]] && git cat-file -e "$(cat "$MARK")^{commit}" 2>/dev/null; then base="$(cat "$MARK")"
    else base="HEAD~1"; fi
  fi
  echo "Changes since $(git rev-parse --short "$base"):" >&2
  local f line prefix tests hit
  while IFS= read -r f; do
    [[ -z "$f" ]] && continue
    hit=""
    case "$f" in SonosDriverTests/*Tests.swift) basename "$f" .swift; hit=1 ;; esac
    while IFS= read -r line; do
      case "$line" in ''|'#'*|smoke:*) continue ;; esac
      prefix="${line%% : *}"; tests="${line#* : }"
      if [[ "$f" == "$prefix"* ]]; then printf '%s\n' $tests; hit=1; fi
    done < "$SETS"
    if [[ -n "$hit" ]]; then echo "  $f" >&2
    else case "$f" in *.swift|*.txt|*.plist|*.entitlements) echo "  $f (not mapped in $SETS)" >&2 ;; esac; fi
  done < <(git diff --name-only "$base" HEAD)
}

if [[ "$MODE" == "all" ]]; then
  FILES="ALL"
else
  FILES="$(pick_files | grep -vE '^(-)?$' | sort -u)"
  if printf '%s\n' "$FILES" | grep -qx ALL; then
    echo "A change touches something every test uses, so this runs the whole suite." >&2
    FILES="ALL"
  fi
fi

ONLY=()
if [[ "$FILES" == "ALL" ]]; then
  echo "Running: the whole suite"
else
  echo "Running: $(printf '%s ' $FILES)"
  for name in $FILES; do
    file="SonosDriverTests/$name.swift"
    [[ -f "$file" ]] || { red "No test file $file (check $SETS)"; continue; }
    # -only-testing names test classes, so list every test class in the file.
    for cls in $(grep -hoE '^(final )?class [A-Za-z0-9_]+: *[A-Za-z0-9_]*TestCase' "$file" | sed -E 's/^(final )?class ([A-Za-z0-9_]+).*/\2/'); do
      ONLY+=("-only-testing:SonosDriverTests/$cls")
    done
  done
  [[ ${#ONLY[@]} -gt 0 ]] || die "No test classes found."
fi
[[ -n "$LIST_ONLY" ]] && exit 0

source "$ROOT/Config/private-settings.sh"
mkdir -p "$ROOT/build"
COMMIT="$(git rev-parse HEAD)"
START=$(date +%s)
if xcodebuild test \
      -project "$PROJECT" -scheme "$SCHEME" \
      -destination "platform=iOS Simulator,name=$SIM_NAME" \
      -derivedDataPath "$DERIVED" "${PRIVATE_SETTINGS[@]}" \
      ${ONLY[@]+"${ONLY[@]}"} >"$LOG" 2>&1; then
  echo "$COMMIT" > "$MARK"
  green "Tests passed on $(git rev-parse --short HEAD) in $(( $(date +%s) - START )) s. $(grep -E 'Executed [0-9]+ tests' "$LOG" | tail -1 | sed 's/^ *//')"
else
  red "Tests failed on $(git rev-parse --short HEAD). Failures:"
  grep -E "error: -\[|: error:|Executed [0-9]+ tests" "$LOG" | tail -30 >&2 || tail -30 "$LOG" >&2
  red "Full log: build/test.log"
  exit 1
fi
