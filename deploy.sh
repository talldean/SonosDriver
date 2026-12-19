#!/usr/bin/env bash
# deploy.sh — pull the latest SonosDriver, build it, and put it on your iPhone.
#
# Usage:
#   ./deploy.sh                 # auto-pick the connected (USB or Wi-Fi) iPhone
#   ./deploy.sh "Dean's iPhone" # pick a device by name, UDID or identifier
#   ./deploy.sh --sim           # build and run in the iPhone 18 Pro simulator (nothing to unlock)
#   ./deploy.sh --sim "iPad Pro 13-inch (M5)"   # or in another simulator, by name
#   ./deploy.sh --list          # show the devices Xcode can see
#   NO_PULL=1 ./deploy.sh       # skip git pull (deploy local edits)
#
# Needs Xcode 15+ (for `xcrun devicectl`), the iPhone paired with this Mac,
# Developer Mode on, and the phone unlocked when the app launches. If it's locked, it
# plays the Hero ding once and tries again every 30 seconds, silently, for 10 minutes
# (WAIT_LIMIT=seconds to change that). Sounds (Dean, Dec 14): Hero once on the first lock,
# Glass once the app is running, Basso once if it failed or gave up. Nothing else.
#   NO_DING=1 ./deploy.sh --sim   # no Glass at the end, for a run that another deploy follows

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

PROJECT="SonosDriver.xcodeproj"
SCHEME="SonosDriver"
CONFIG="Debug"
BUNDLE_ID="com.talldean.SonosDriver"
DERIVED="$ROOT/build/DerivedData"
APP="$DERIVED/Build/Products/${CONFIG}-iphoneos/SonosDriver.app"
LOG="$ROOT/build/xcodebuild.log"

red()   { printf '\033[31m%s\033[0m\n' "$*" >&2; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }
now()   { date '+%H:%M:%S'; }
# Each step is stamped with the time, to show where a slow deploy spends it.
step()  { printf '\n\033[1m==> [%s] %s\033[0m\n' "$(now)" "$*"; }
die()   { red "Error: $*"; exit 1; }
# Plays a macOS system sound. Never fails the script.
ding()  { [[ -n "${NO_DING:-}" ]] || beep Glass; }
beep()  { command -v afplay >/dev/null 2>&1 && afplay "/System/Library/Sounds/$1.aiff" >/dev/null 2>&1 || true; }

command -v xcodebuild >/dev/null || die "xcodebuild not found. Install Xcode, then run: sudo xcode-select -s /Applications/Xcode.app"
xcrun --find devicectl >/dev/null 2>&1 || die "xcrun devicectl not found. It needs Xcode 15 or later."
command -v python3 >/dev/null || die "python3 not found. Run: xcode-select --install"

# ---- Find devices -----------------------------------------------------------
# Prints one line per iPhone/iPad: udid<TAB>identifier<TAB>name<TAB>state
list_devices() {
  local json; json="$(mktemp)"
  xcrun devicectl list devices --json-output "$json" >/dev/null 2>&1 || { rm -f "$json"; return 1; }
  python3 - "$json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
for d in data.get("result", {}).get("devices", []):
    hw = d.get("hardwareProperties", {})
    if hw.get("platform") != "iOS":
        continue
    udid = hw.get("udid") or ""
    ident = d.get("identifier") or ""
    name = d.get("deviceProperties", {}).get("name") or hw.get("marketingName") or "?"
    state = d.get("connectionProperties", {}).get("tunnelState") or "unknown"
    print(f"{udid}\t{ident}\t{name}\t{state}")
PY
  rm -f "$json"
}

if [[ "${1:-}" == "--list" ]]; then
  list_devices | awk -F'\t' '{printf "%-30s %-12s %s\n", $3, $4, $1}'
  exit 0
fi

# From here on: Basso once if anything fails, Glass once the app is running (ding).
trap 'rc=$?; if [[ $rc -ne 0 ]]; then beep Basso; fi' EXIT

# ---- 1. Pull ------------------------------------------------------------------
if [[ -z "${NO_PULL:-}" ]]; then
  step "Pulling latest from GitHub"
  if ! git pull --ff-only; then
    die "git pull failed. If you have local edits, commit or stash them (git stash), or run with NO_PULL=1."
  fi
  # The private notes repo next to this one holds the private settings (Dec 15); keep it current too.
  for notes in "$ROOT/../sonosdriver-notes" "$ROOT/../SonosDriver-notes"; do
    if [[ -d "$notes/.git" ]]; then
      git -C "$notes" pull --ff-only -q || red "Couldn't update $notes (carrying on with what's there)."
      break
    fi
  done
fi

# Version numbers (Dean, Dec 13): the version (3.1) changes only on a stable release and lives in
# AppInfo.version; the build number is the count of commits, so every change goes up by one.
VERSION="$(sed -n 's/.*static let version = "\(.*\)".*/\1/p' SonosDriver/AppInfo.swift | head -1)"
CHANGE="$(sed -n 's/.*static let change = "\(.*\)".*/\1/p' SonosDriver/AppInfo.swift | head -1)"
BUILD_NUMBER="$(git rev-list --count HEAD)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+$ ]] || die "Couldn't read a version like 3.1 from AppInfo.version."
BUILD_STRING="Version $VERSION (build $BUILD_NUMBER) · $CHANGE"
echo "Build: $BUILD_STRING"
source "$ROOT/Config/private-settings.sh"
if [[ -z "$REPORT_PROBLEM_ADDRESS" ]]; then
  red "Note: no REPORT_PROBLEM_ADDRESS in $PRIVATE_FILE, so Report a Problem will have no To address."
fi

# ---- Simulator ---------------------------------------------------------------
# The everyday target (Dean, Dec 13): it never locks, so nothing waits. It can't find real
# speakers, run Live Activities reliably or sync iCloud across devices; those need a device.
if [[ "${1:-}" == "--sim" ]]; then
  SIM_NAME="${2:-${SIM_NAME:-iPhone 18 Pro}}"
  SIM_APP="$DERIVED/Build/Products/${CONFIG}-iphonesimulator/SonosDriver.app"
  step "Building $SCHEME for the $SIM_NAME simulator (log: build/xcodebuild.log)"
  mkdir -p "$ROOT/build"
  if ! xcodebuild \
        -project "$PROJECT" \
        -scheme "$SCHEME" \
        -configuration "$CONFIG" \
        -destination "platform=iOS Simulator,name=$SIM_NAME" \
        -derivedDataPath "$DERIVED" \
        MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" "${PRIVATE_SETTINGS[@]}" \
        build >"$LOG" 2>&1; then
    if grep -qiE "Unable to find a destination" "$LOG"; then
      red "No simulator named \"$SIM_NAME\". The ones this Mac has:"
      xcrun simctl list devices available | grep -E "iPhone|iPad" >&2 || true
    fi
    red "Build failed. Last lines of the log:"
    grep -E "error:|BUILD FAILED" "$LOG" | tail -15 >&2 || tail -20 "$LOG" >&2
    exit 1
  fi
  [[ -d "$SIM_APP" ]] || die "Build said it succeeded but $SIM_APP is missing."
  green "Built. [$(now)]"
  step "Installing and launching in the $SIM_NAME simulator"
  xcrun simctl boot "$SIM_NAME" >/dev/null 2>&1 || true   # already booted is fine
  xcrun simctl bootstatus "$SIM_NAME" >/dev/null 2>&1 || true
  open -a Simulator >/dev/null 2>&1 || true
  xcrun simctl install "$SIM_NAME" "$SIM_APP" || die "Couldn't install in the $SIM_NAME simulator."
  xcrun simctl terminate "$SIM_NAME" "$BUNDLE_ID" >/dev/null 2>&1 || true
  xcrun simctl launch "$SIM_NAME" "$BUNDLE_ID" >/dev/null || die "Couldn't launch in the $SIM_NAME simulator."
  ding
  green ""
  green "Done. The $SIM_NAME simulator is running SonosDriver build: ${BUILD_STRING:-unknown}"
  exit 0
fi

# ---- 2. Pick device ----------------------------------------------------------
step "Finding your iPhone"
DEVICES="$(list_devices || true)"
[[ -n "$DEVICES" ]] || die "No iPhone found. Plug it in with a cable (or have it on the same Wi-Fi after pairing once in Xcode > Window > Devices and Simulators), unlock it, and tap Trust."

WANT="${1:-}"
if [[ -n "$WANT" ]]; then
  # Curly and straight apostrophes count as the same ("Dean’s iPad" is curly on the device).
  norm() { local q="'" t; t="${1//’/$q}"; printf '%s' "${t//‘/$q}"; }
  WANT_N="$(norm "$WANT")"
  MATCH="$(printf '%s\n' "$DEVICES" | while IFS= read -r line; do
      printf '%s\t%s\n' "$line" "$(norm "$(cut -f3 <<<"$line")")"
    done | awk -F'\t' -v w="$WANT_N" '$1==w || $2==w || tolower($5)==tolower(w)' | cut -f1-4 | head -1)"
  [[ -n "$MATCH" ]] || { red "No device matching \"$WANT\". Devices I can see:"; printf '%s\n' "$DEVICES" | awk -F'\t' '{print "  " $3 " (" $4 ")"}' >&2; exit 1; }
else
  # Prefer a device that is connected right now; otherwise take the first one.
  MATCH="$(printf '%s\n' "$DEVICES" | awk -F'\t' '$4=="connected"' | head -1)"
  [[ -n "$MATCH" ]] || MATCH="$(printf '%s\n' "$DEVICES" | head -1)"
fi

UDID="$(cut -f1 <<<"$MATCH")"
DEVICE_ID="$(cut -f2 <<<"$MATCH")"
NAME="$(cut -f3 <<<"$MATCH")"
STATE="$(cut -f4 <<<"$MATCH")"
[[ -n "$UDID" ]] || die "Couldn't read a UDID for \"$NAME\". Open Xcode > Window > Devices and Simulators once so it finishes preparing the phone."
echo "Using: $NAME ($STATE)"
if [[ "$STATE" != "connected" ]]; then
  echo "Note: $NAME isn't connected right now. Unlock it and keep it on the same Wi-Fi (or plug it in)."
fi

# ---- 3. Build ------------------------------------------------------------------
step "Building $SCHEME for $NAME (log: build/xcodebuild.log)"
mkdir -p "$ROOT/build"
if ! xcodebuild \
      -project "$PROJECT" \
      -scheme "$SCHEME" \
      -configuration "$CONFIG" \
      -destination "id=$UDID" \
      -derivedDataPath "$DERIVED" \
      -allowProvisioningUpdates \
      MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" "${PRIVATE_SETTINGS[@]}" \
      build >"$LOG" 2>&1; then
  if grep -qiE "No Account|requires a development team|No profiles for|Signing for .* requires|provisioning profile|code ?sign" "$LOG"; then
    red "Signing isn't set up for this Mac yet."
    red "Fix once: open $PROJECT in Xcode, select the SonosDriver target > Signing & Capabilities,"
    red "check 'Automatically manage signing', pick your Team, and sign in under Xcode > Settings > Accounts."
  elif grep -qiE "Developer Mode|is not available|Unable to find a destination|device is locked" "$LOG"; then
    red "Xcode can't use $NAME. Unlock it, and check Settings > Privacy & Security > Developer Mode is on."
  fi
  red "Build failed. Last lines of the log:"
  grep -E "error:|BUILD FAILED" "$LOG" | tail -15 >&2 || tail -20 "$LOG" >&2
  exit 1
fi
[[ -d "$APP" ]] || die "Build said it succeeded but $APP is missing."
green "Built. [$(now)]"

# ---- 4. Install & launch -------------------------------------------------------
# A locked phone is the usual reason these fail. Rather than give up, wait and try again for
# up to WAIT_LIMIT seconds (Dean, Dec 12). Hero plays on the first failed try only, so Dean
# knows to unlock the phone; every later retry is silent (Dean, Dec 14).
NAGGED=""
nag_once() { [[ -n "$NAGGED" ]] || { beep Hero; NAGGED=1; }; }
WAIT_LIMIT="${WAIT_LIMIT:-600}"
RETRY_EVERY=30
# Runs one step until it works. $1 = what it's called, $2 = seconds to wait between tries.
# Each step is retried on its own: once the install is in, only the launch is tried again.
STARTED=$SECONDS
keep_trying() {
  local what="$1" pause="$2" try=1; shift 2
  echo "[$(now)] $what"
  until "$@"; do
    local waited=$((SECONDS - STARTED))
    if (( waited + pause > WAIT_LIMIT )); then
      die "Couldn't finish \"$what\" on $NAME after $((waited / 60)) min. Unlock the phone and run this again. If it says the developer isn't trusted: Settings > General > VPN & Device Management > trust your developer profile."
    fi
    red "[$(now)] $what: try $try failed. Unlock $NAME. Trying again in ${pause}s (giving up at $((WAIT_LIMIT / 60)) min)."
    nag_once
    sleep "$pause"
    try=$((try + 1))
  done
  echo "[$(now)] $what: done"
}

step "Installing and launching on $NAME"
keep_trying "install" "$RETRY_EVERY" \
  xcrun devicectl device install app --device "$DEVICE_ID" --timeout 120 "$APP"
# A locked phone makes the launch hang until its timeout, so that's kept short (15s).
keep_trying "launch" 15 \
  xcrun devicectl device process launch --device "$DEVICE_ID" --timeout 15 --terminate-existing "$BUNDLE_ID"
ding

green ""
green "Done. $NAME is running SonosDriver build: ${BUILD_STRING:-unknown}"
green "(Check Settings > Diagnostics in the app to confirm.)"
