# Sourced by deploy.sh, test.sh and testflight.sh. Reads Dean's private build settings, which never
# land in this public repo (Dec 14). They live in the private notes repo, cloned next to this one
# (Dec 15, Dean: "hold it in the private repo"), with a file on the Mac as the fallback.
#
# Where it looks, first found wins:
#   1. $SONOSDRIVER_PRIVATE, if set
#   2. ../sonosdriver-notes/private.env (the private notes repo, next to this one)
#   3. ~/.sonosdriver/private.env
# One KEY=value per line:
#   REPORT_PROBLEM_ADDRESS=someone@example.com
# It's read as plain text, never run. Each value is passed to xcodebuild as a build setting, and
# Config/Info.plist carries it into the app (ProblemReport.destination reads it at run time).

PRIVATE_FILE=""
for candidate in "${SONOSDRIVER_PRIVATE:-}" "$ROOT/../sonosdriver-notes/private.env" "$ROOT/../SonosDriver-notes/private.env" "$HOME/.sonosdriver/private.env"; do
  if [[ -n "$candidate" && -f "$candidate" ]]; then PRIVATE_FILE="$candidate"; break; fi
done
[[ -n "$PRIVATE_FILE" ]] || PRIVATE_FILE="$ROOT/../sonosdriver-notes/private.env (or ~/.sonosdriver/private.env)"
REPORT_PROBLEM_ADDRESS="${REPORT_PROBLEM_ADDRESS:-}"
if [[ -z "$REPORT_PROBLEM_ADDRESS" && -f "$PRIVATE_FILE" ]]; then
  REPORT_PROBLEM_ADDRESS="$(sed -n 's/^REPORT_PROBLEM_ADDRESS=[[:space:]]*//p' "$PRIVATE_FILE" | head -1 | tr -d '\r"'"'"' ')"
fi
# Passed to every xcodebuild call: "${PRIVATE_SETTINGS[@]}".
PRIVATE_SETTINGS=("REPORT_PROBLEM_ADDRESS=$REPORT_PROBLEM_ADDRESS")
