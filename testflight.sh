#!/usr/bin/env bash
# testflight.sh — archive SonosDriver (app + widget extension) and upload it to App Store Connect
# for TestFlight (TODO #4, Dec 13).
#
# Usage:
#   ./testflight.sh                 # pull, archive (Release), upload
#   NO_PULL=1 ./testflight.sh       # skip git pull
#   NO_UPLOAD=1 ./testflight.sh     # archive and export an .ipa into build/testflight, don't upload
#
# Needs, once:
#   - The app record in App Store Connect, bundle ID com.talldean.SonosDriver.
#   - Dean's Apple ID signed in under Xcode > Settings > Accounts (team FWQD9L9N65). With
#     -allowProvisioningUpdates Xcode makes the distribution certificate and profiles itself.
#
# Signing without Xcode's signed-in account (e.g. run through Remote Control, where xcodebuild
# says "No Accounts"): make an App Store Connect API key once (appstoreconnect.apple.com >
# Users and Access > Integrations > App Store Connect API > Team Keys, access "Admin"), save the
# .p8 as ~/.appstoreconnect/private_keys/AuthKey_<KEY ID>.p8, and put two lines in
# ~/.appstoreconnect/sonosdriver.env (never in this repo; it's a secret):
#   ASC_KEY_ID=ABC123DEFG
#   ASC_ISSUER_ID=00000000-0000-0000-0000-000000000000
# The script then signs and uploads with the key. Without that file it uses Xcode's account.
#
# Versions: the version testers see is AppInfo.build's number ("2.94"); the build number is
# YYMMDD.HHMM (no leading zero on HHMM), so each upload is higher than the last (App Store Connect refuses a repeat).
# Both are passed to xcodebuild, so the app and the widget always carry the same values.
# Each build stays in TestFlight for 90 days. Glass sound = uploaded; Basso = failed.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

PROJECT="SonosDriver.xcodeproj"
SCHEME="SonosDriver"
EXPORT_OPTIONS="$ROOT/Config/ExportOptions.plist"
OUT="$ROOT/build/testflight"
LOG="$OUT/xcodebuild.log"

red()   { printf '\033[31m%s\033[0m\n' "$*" >&2; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }
now()   { date '+%H:%M:%S'; }
step()  { printf '\n\033[1m==> [%s] %s\033[0m\n' "$(now)" "$*"; }
die()   { red "Error: $*"; exit 1; }
beep()  { command -v afplay >/dev/null 2>&1 && afplay "/System/Library/Sounds/$1.aiff" >/dev/null 2>&1 || true; }

command -v xcodebuild >/dev/null || die "xcodebuild not found. Install Xcode, then run: sudo xcode-select -s /Applications/Xcode.app"
trap 'rc=$?; if [[ $rc -ne 0 ]]; then beep Basso; fi' EXIT

# ---- 1. Pull ------------------------------------------------------------------
if [[ -z "${NO_PULL:-}" ]]; then
  step "Pulling latest from GitHub"
  git pull --ff-only || die "git pull failed. Commit or stash local edits (git stash), or run with NO_PULL=1."
fi
if ! git diff --quiet; then
  red "Note: local edits that aren't on GitHub will go into this build:"
  git diff --stat >&2
fi

# Version numbers (Dean, Dec 13): the version (3.1) is AppInfo.version and changes only on a
# stable release; the build number is the count of commits, the same number deploy.sh uses.
VERSION="$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' SonosDriver/AppInfo.swift | head -1)"
CHANGE="$(sed -n 's/.*static let change = "\(.*\)".*/\1/p' SonosDriver/AppInfo.swift | head -1)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+$ ]] || die "Couldn't read a version like 3.1 from AppInfo.version."
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD)}"
BUILD_STRING="Version $VERSION (build $BUILD_NUMBER) · $CHANGE"
echo "Build: $BUILD_STRING"
echo "Version $VERSION, build number $BUILD_NUMBER"

ARCHIVE="$OUT/SonosDriver-$VERSION-$BUILD_NUMBER.xcarchive"

# App Store Connect API key, if set up (see the top). Read from outside the repo.
AUTH=()
ASC_ENV="${ASC_ENV:-$HOME/.appstoreconnect/sonosdriver.env}"
if [[ -f "$ASC_ENV" ]]; then
  # shellcheck disable=SC1090
  source "$ASC_ENV"
fi
if [[ -n "${ASC_KEY_ID:-}" ]]; then
  [[ -n "${ASC_ISSUER_ID:-}" ]] || die "ASC_KEY_ID is set but ASC_ISSUER_ID isn't (in $ASC_ENV)."
  ASC_KEY_PATH="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8}"
  [[ -f "$ASC_KEY_PATH" ]] || die "No API key file at $ASC_KEY_PATH."
  AUTH=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  echo "Signing with App Store Connect API key $ASC_KEY_ID"
else
  echo "Signing with the account signed in to Xcode (no API key file at $ASC_ENV)"
fi
source "$ROOT/Config/private-settings.sh"
# Testers use Report a Problem, so an upload without the address is refused.
[[ -n "$REPORT_PROBLEM_ADDRESS" ]] || die "Put REPORT_PROBLEM_ADDRESS=... in $PRIVATE_FILE first (Report a Problem needs it)."
mkdir -p "$OUT"

# ---- 2. Archive ---------------------------------------------------------------
step "Archiving (Release) — log: build/testflight/xcodebuild.log"
if ! xcodebuild \
      -project "$PROJECT" \
      -scheme "$SCHEME" \
      -configuration Release \
      -destination "generic/platform=iOS" \
      -archivePath "$ARCHIVE" \
      -allowProvisioningUpdates ${AUTH[@]+"${AUTH[@]}"} \
      MARKETING_VERSION="$VERSION" \
      CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
      "${PRIVATE_SETTINGS[@]}" \
      archive >"$LOG" 2>&1; then
  if grep -qiE "No Account|No profiles for|requires a development team|provisioning profile|code ?sign" "$LOG"; then
    red "Signing failed. Check Xcode > Settings > Accounts is signed in, then open the project once"
    red "and look at Signing & Capabilities for both the SonosDriver and SonosDriverWidgets targets."
  fi
  red "Archive failed. Last lines of the log:"
  grep -E "error:|ARCHIVE FAILED" "$LOG" | tail -15 >&2 || tail -20 "$LOG" >&2
  exit 1
fi
APP="$ARCHIVE/Products/Applications/SonosDriver.app"
[[ -d "$APP" ]] || die "Archive said it succeeded but $APP is missing."
ls "$APP/PlugIns/"*.appex >/dev/null 2>&1 || die "The widget extension isn't inside the archive ($APP/PlugIns)."
green "Archived, with the widget extension. [$(now)]"

# ---- 3. Export and upload -------------------------------------------------------
OPTIONS="$EXPORT_OPTIONS"
if [[ -n "${NO_UPLOAD:-}" ]]; then
  OPTIONS="$OUT/ExportOptions-local.plist"
  sed 's#<string>upload</string>#<string>export</string>#' "$EXPORT_OPTIONS" >"$OPTIONS"
  step "Exporting an .ipa (no upload)"
else
  step "Uploading to App Store Connect"
fi
# Xcode's export copies with rsync and fails ("Copy failed", "rsync error: unexpected end of
# file") when another rsync, such as Homebrew's, comes first on PATH. Use the system one.
echo "rsync on PATH: $(which -a rsync 2>/dev/null | tr '\n' ' ')"
if ! PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH" xcodebuild \
      -exportArchive \
      -archivePath "$ARCHIVE" \
      -exportOptionsPlist "$OPTIONS" \
      -exportPath "$OUT/export" \
      -allowProvisioningUpdates ${AUTH[@]+"${AUTH[@]}"} >>"$LOG" 2>&1; then
  if grep -qiE "No Accounts|No profiles for" "$LOG" && [[ ${#AUTH[@]} -eq 0 ]]; then
    red "xcodebuild can't see an Apple account here. Either run this in your own Terminal (where"
    red "Xcode > Settings > Accounts is signed in), or set up the API key described at the top."
  elif grep -qiE "rsync error|Copy failed" "$LOG"; then
    red "The copy step failed. Look at the rsync line above; the export already runs with /usr/bin first."
  elif grep -qiE "No suitable application records|app record|Cannot determine the Apple ID" "$LOG"; then
    red "App Store Connect has no app for com.talldean.SonosDriver yet. Create it first:"
    red "appstoreconnect.apple.com > Apps > + > New App."
  elif grep -qiE "bundle version must be higher|has already been used|redundant binary" "$LOG"; then
    red "That build number was used already for this version. Push a change first (the number is the commit count) or set BUILD_NUMBER."
  fi
  red "Export/upload failed. Last lines of the log:"
  grep -iE "error|failed" "$LOG" | tail -15 >&2 || tail -20 "$LOG" >&2
  exit 1
fi
beep Glass

green ""
if [[ -n "${NO_UPLOAD:-}" ]]; then
  green "Done. The .ipa is in build/testflight/export (version $VERSION, build $BUILD_NUMBER)."
else
  green "Uploaded version $VERSION ($BUILD_NUMBER). App Store Connect takes about 5–30 minutes to"
  green "process it; then it shows under TestFlight, ready for testers."
fi
