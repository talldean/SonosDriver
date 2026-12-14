# Sourced by deploy.sh, test.sh and testflight.sh. Reads Dean's private build settings from a file
# kept outside the repo, so they never land in git (Dec 14, before the repo goes public).
#
# The file is ~/.sonosdriver/private.env (or $SONOSDRIVER_PRIVATE), one KEY=value per line:
#   REPORT_PROBLEM_ADDRESS=someone@example.com
# It's read as plain text, never run. Each value is passed to xcodebuild as a build setting, and
# Config/Info.plist carries it into the app (ProblemReport.destination reads it at run time).

PRIVATE_FILE="${SONOSDRIVER_PRIVATE:-$HOME/.sonosdriver/private.env}"
REPORT_PROBLEM_ADDRESS="${REPORT_PROBLEM_ADDRESS:-}"
if [[ -z "$REPORT_PROBLEM_ADDRESS" && -f "$PRIVATE_FILE" ]]; then
  REPORT_PROBLEM_ADDRESS="$(sed -n 's/^REPORT_PROBLEM_ADDRESS=[[:space:]]*//p' "$PRIVATE_FILE" | head -1 | tr -d '\r"'"'"' ')"
fi
# Passed to every xcodebuild call: "${PRIVATE_SETTINGS[@]}".
PRIVATE_SETTINGS=("REPORT_PROBLEM_ADDRESS=$REPORT_PROBLEM_ADDRESS")
