#!/bin/bash
# Headless AgentPace build + screenshot helper for agents and contributors.
#
# - Builds into build/headless/ (never touches /Applications, widgets, or your
#   running host AgentPace).
# - Renders Studio, Settings, onboarding, popover, and widget snapshots
#   offscreen with demo data (seconds per image, no visible windows).
# - Runs the iOS Simulator headlessly through simctl (never opens Simulator.app).
#
# Usage:
#   Scripts/dev-headless.sh build
#   Scripts/dev-headless.sh snapshot <surface> <output.png> [options]
#   Scripts/dev-headless.sh surfaces
#   Scripts/dev-headless.sh showcase <output.png> [--demo] [--dark] [--icon-only]
#   Scripts/dev-headless.sh build-ios
#   Scripts/dev-headless.sh ios-screenshot <output.png>
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="$ROOT/build/headless"
APP="$DERIVED/Build/Products/Release/AgentPace.app"
EXE="$APP/Contents/MacOS/AgentPace"
IOS_DERIVED="$ROOT/build/headless-ios"
IOS_APP="$IOS_DERIVED/Build/Products/Debug-iphonesimulator/AgentPaceiOS.app"
IOS_BUNDLE_ID="com.christian.agentpace.ios"

die() { echo "dev-headless: $*" >&2; exit 1; }

resolve_version() {
  if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    local sha args
    sha="$(git -C "$ROOT" rev-parse --short=7 HEAD)"
    args=(--channel dev --sha "$sha")
    if [[ -n "$(git -C "$ROOT" status --porcelain 2>/dev/null || true)" ]]; then
      args+=(--dirty)
    fi
    python3 "$ROOT/Scripts/release_version.py" resolve "${args[@]}" | awk -F= '$1=="version" {print $2}'
  else
    echo "0.0.0-alpha.local"
  fi
}

absolute_path() {
  local path="$1"
  case "$path" in
    /*) printf '%s\n' "$path" ;;
    *) printf '%s\n' "$ROOT/$path" ;;
  esac
}

mac_needs_build() {
  [[ ! -x "$EXE" ]] && return 0
  local newer
  newer="$(find \
    "$ROOT/App" \
    "$ROOT/Shared" \
    "$ROOT/Widget" \
    "$ROOT/Resources" \
    "$ROOT/Config" \
    "$ROOT/AgentPace.xcodeproj" \
    \( -name '.DS_Store' -o -name 'xcuserdata' -o -path "$ROOT/Config/Local.xcconfig" \) -prune -o \
    -newer "$EXE" -print -quit 2>/dev/null || true)"
  [[ -n "$newer" ]]
}

cmd_build() {
  local dev_version build_num
  dev_version="$(resolve_version)"
  [[ -n "$dev_version" ]] || die "could not resolve developer build version"
  build_num="$(date -u +%Y%m%d%H%M)"
  echo "Building AgentPace $dev_version into build/headless/ (host app untouched)..."
  mkdir -p "$DERIVED"
  touch "$DERIVED/.metadata_never_index"
  local log="$DERIVED/xcodebuild.log"
  if ! xcodebuild \
    -project "$ROOT/AgentPace.xcodeproj" \
    -scheme AgentPace \
    -configuration Release \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$DERIVED" \
    ONLY_ACTIVE_ARCH=YES \
    COMPILER_INDEX_STORE_ENABLE=NO \
    MARKETING_VERSION="$dev_version" \
    CURRENT_PROJECT_VERSION="$build_num" \
    CODE_SIGN_IDENTITY='-' \
    DEVELOPMENT_TEAM='' \
    CODE_SIGNING_REQUIRED=NO \
    build >"$log" 2>&1; then
    echo "Build failed. Last lines of $log:" >&2
    tail -n 80 "$log" >&2
    exit 1
  fi
  echo "Built $APP"
}

ensure_fresh_build() {
  if mac_needs_build; then
    cmd_build
  fi
}

cmd_snapshot() {
  local surface="${1:-}"
  local output="${2:-}"
  [[ -n "$surface" && -n "$output" ]] || die "usage: dev-headless.sh snapshot <surface> <output.png> [options]"
  shift 2
  ensure_fresh_build
  local out
  out="$(absolute_path "$output")"
  mkdir -p "$(dirname "$out")"
  "$EXE" --export-snapshot "$surface" "$out" "$@"
}

cmd_showcase() {
  local output="${1:-}"
  [[ -n "$output" ]] || die "usage: dev-headless.sh showcase <output.png> [--demo] [--dark] [--icon-only]"
  shift
  ensure_fresh_build
  local out
  out="$(absolute_path "$output")"
  mkdir -p "$(dirname "$out")"
  "$EXE" --export-showcase "$out" "$@"
  echo "Exported showcase: $output"
}

cmd_surfaces() {
  ensure_fresh_build
  "$EXE" --list-snapshots
}

ios_needs_build() {
  [[ ! -d "$IOS_APP" ]] && return 0
  local stamp="$IOS_APP/Info.plist"
  local newer
  newer="$(find \
    "$ROOT/iOSApp" \
    "$ROOT/Shared" \
    "$ROOT/Widget" \
    "$ROOT/iOSWidget" \
    "$ROOT/Resources" \
    "$ROOT/Config" \
    "$ROOT/AgentPace.xcodeproj" \
    \( -name '.DS_Store' -o -name 'xcuserdata' -o -path "$ROOT/Config/Local.xcconfig" \) -prune -o \
    -newer "$stamp" -print -quit 2>/dev/null || true)"
  [[ -n "$newer" ]]
}

cmd_build_ios() {
  echo "Building AgentPaceiOS for Simulator into build/headless-ios/..."
  mkdir -p "$IOS_DERIVED"
  touch "$IOS_DERIVED/.metadata_never_index"
  local log="$IOS_DERIVED/xcodebuild.log"
  if ! xcodebuild \
    -project "$ROOT/AgentPace.xcodeproj" \
    -scheme AgentPaceiOS \
    -configuration Debug \
    -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$IOS_DERIVED" \
    COMPILER_INDEX_STORE_ENABLE=NO \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    build >"$log" 2>&1; then
    echo "iOS build failed. Last lines of $log:" >&2
    tail -n 80 "$log" >&2
    exit 1
  fi
  echo "Built $IOS_APP"
}

ensure_fresh_ios_build() {
  if ios_needs_build; then
    cmd_build_ios
  fi
}

headless_ios_device() {
  python3 - "$@" <<'PY'
import json, subprocess, sys

def simctl(*args):
    return subprocess.check_output(["xcrun", "simctl", *args], text=True)

devices = json.loads(simctl("list", "devices", "available", "-j")).get("devices", {})
for _runtime, items in devices.items():
    for device in items:
        if device.get("isAvailable") and device.get("name") == "AgentPace Headless":
            print(device["udid"])
            sys.exit(0)

runtimes = [r for r in json.loads(simctl("list", "runtimes", "-j")).get("runtimes", [])
            if r.get("isAvailable", True)]
if not runtimes:
    sys.exit("dev-headless: no iOS Simulator runtime installed")
runtime = runtimes[0]

device_type = None
for candidate in runtime.get("supportedDeviceTypes", []):
    if candidate.get("productFamily") == "iPhone":
        device_type = candidate["identifier"]
        break
if device_type is None:
    for candidate in json.loads(simctl("list", "devicetypes", "-j")).get("devicetypes", []):
        if candidate.get("productFamily") == "iPhone":
            device_type = candidate["identifier"]
            break
if device_type is None:
    sys.exit("dev-headless: no iPhone Simulator device type available")

udid = simctl("create", "AgentPace Headless", device_type, runtime["identifier"]).strip()
print(udid)
PY
}

cmd_ios_screenshot() {
  local output="${1:-}"
  [[ -n "$output" ]] || die "usage: dev-headless.sh ios-screenshot <output.png>"
  ensure_fresh_ios_build
  local udid out
  udid="$(headless_ios_device)"
  out="$(absolute_path "$output")"
  mkdir -p "$(dirname "$out")"
  xcrun simctl boot "$udid" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$udid" -b >/dev/null
  xcrun simctl install "$udid" "$IOS_APP"
  xcrun simctl terminate "$udid" "$IOS_BUNDLE_ID" >/dev/null 2>&1 || true
  xcrun simctl launch "$udid" "$IOS_BUNDLE_ID" >/dev/null
  sleep 2
  xcrun simctl io "$udid" screenshot "$out" >/dev/null
  echo "Saved headless Simulator screenshot: $output (device $udid)"
}

usage() {
  sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
}

command="${1:-}"
shift || true
case "$command" in
  build) cmd_build ;;
  snapshot) cmd_snapshot "$@" ;;
  showcase) cmd_showcase "$@" ;;
  surfaces) cmd_surfaces ;;
  build-ios) cmd_build_ios ;;
  ios-screenshot) cmd_ios_screenshot "$@" ;;
  ""|-h|--help|help) usage ;;
  *) die "unknown command: $command (run Scripts/dev-headless.sh --help)" ;;
esac
