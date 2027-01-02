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
#   Scripts/dev-headless.sh verify
#   Scripts/dev-headless.sh verify-installed
#   Scripts/dev-headless.sh snapshot <surface> <output.png> [options]
#   Scripts/dev-headless.sh surfaces
#   Scripts/dev-headless.sh showcase <output.png> [--demo] [--dark] [--icon-only]
#   Scripts/dev-headless.sh video <output.mp4> [options] <surface> [surface...]
#   Scripts/dev-headless.sh build-ios
#   Scripts/dev-headless.sh ios-screenshot <output.png>
#   Scripts/dev-headless.sh ios-video <output.mp4> [--seconds N]
set -euo pipefail

ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd -P)"
source "$ROOT/Scripts/build-lock.sh"
DERIVED="$ROOT/build/headless"
APP="$DERIVED/Build/Products/Release/AgentPace Headless.app"
EXE="$APP/Contents/MacOS/AgentPace Headless"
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

can_reuse_build() {
  local config="$ROOT/Config/Local.xcconfig"
  [[ -z "${XCODE_XCCONFIG_FILE+x}" && ! -L "$config" && ! -e "$config" ]]
}

build_fingerprint() {
  python3 - "$ROOT" "$@" <<'PY'
import hashlib
import os
from pathlib import Path
import stat
import sys

root, version, *inputs = sys.argv[1:]
root = Path(root)
digest = hashlib.sha256()
for value in (version, os.environ.get("DEVELOPER_DIR", ""), os.environ.get("SDKROOT", "")):
    digest.update(os.fsencode(value) + b"\0")


def add(path):
    if path.name in (".DS_Store", "xcuserdata") or path == root / "Config/Local.xcconfig":
        return
    mode = path.lstat().st_mode
    if stat.S_ISDIR(mode):
        for item in sorted(path.iterdir()):
            add(item)
    elif stat.S_ISREG(mode):
        contents = hashlib.sha256()
        with path.open("rb") as source:
            for chunk in iter(lambda: source.read(1024 * 1024), b""):
                contents.update(chunk)
        digest.update(os.fsencode(path.relative_to(root)) + b"\0" + contents.digest())
    else:
        sys.exit(f"dev-headless: unsupported build input: {path}")


for item in ("Scripts/dev-headless.sh", "Shared", "Widget", "Resources",
             "Config", "AgentPace.xcodeproj", *inputs):
    add(root / item)
print(digest.hexdigest())
PY
}

cmd_build() {
  local dev_version fingerprint="" build_num
  dev_version="$(resolve_version)"
  [[ -n "$dev_version" ]] || die "could not resolve developer build version"
  if can_reuse_build; then
    fingerprint="$(build_fingerprint "$dev_version" App Scripts/release_version.py)"
  fi
  if [[ "${1:-}" == "if-needed" && -x "$EXE" ]] && build_is_current "$DERIVED" "$fingerprint"; then
    return
  fi
  build_num="$(date -u +%Y%m%d%H%M)"
  echo "Building AgentPace $dev_version into build/headless/ (host app untouched)..."
  invalidate_build "$DERIVED" "$fingerprint"
  touch "$DERIVED/.metadata_never_index"
  local log="$DERIVED/logs/xcodebuild.log"
  if ! xcodebuild \
    -project "$ROOT/AgentPace.xcodeproj" \
    -scheme AgentPace \
    -configuration Release \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$DERIVED" \
    ONLY_ACTIVE_ARCH=YES \
    COMPILER_INDEX_STORE_ENABLE=NO \
    AGENTPACE_VARIANT=headless \
    AGENTPACE_BUNDLE_SUFFIX=.headless \
    AGENTPACE_NAME_SUFFIX=' Headless' \
    AGENTPACE_PRODUCT_SUFFIX=' Headless' \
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
  [[ -x "$EXE" ]] || die "build finished but $EXE is missing"
  finish_build "$DERIVED" "$fingerprint"
  echo "Built $APP"
}

build_is_current() {
  local stamp="$1/.build-ready"
  [[ -n "$2" && -f "$stamp" && ! -L "$stamp" && "$(< "$stamp")" == "$2" ]]
}

invalidate_build() {
  local dir="$1" fingerprint="$2"
  mkdir -p "$dir/logs"
  # Override builds can replace the product without creating a reusable stamp.
  rm -f "$dir/.build-ready"
  if [[ -n "$fingerprint" ]]; then
    [[ ! -L "$dir/.build-started" ]] || die "refusing a symlinked build stamp"
    printf '%s\n' "$fingerprint" > "$dir/.build-started"
  fi
}

finish_build() {
  if [[ -n "$2" ]] && can_reuse_build; then
    mv -f "$1/.build-started" "$1/.build-ready"
  fi
}

cmd_snapshot() {
  local surface="${1:-}"
  local output="${2:-}"
  [[ -n "$surface" && -n "$output" ]] || die "usage: dev-headless.sh snapshot <surface> <output.png> [options]"
  shift 2
  cmd_build if-needed
  local out
  out="$(absolute_path "$output")"
  mkdir -p "$(dirname "$out")"
  "$EXE" --export-snapshot "$surface" "$out" "$@"
}

cmd_showcase() {
  local output="${1:-}"
  [[ -n "$output" ]] || die "usage: dev-headless.sh showcase <output.png> [--demo] [--dark] [--icon-only]"
  shift
  cmd_build if-needed
  local out
  out="$(absolute_path "$output")"
  mkdir -p "$(dirname "$out")"
  "$EXE" --export-showcase "$out" "$@"
  echo "Exported showcase: $output"
}

cmd_surfaces() {
  cmd_build if-needed
  "$EXE" --list-snapshots
}

cmd_verify() {
  [[ $# -eq 0 ]] || die "verification takes no arguments"
  cmd_build if-needed
  "$EXE" --verify-ui
}

cmd_verify_installed() {
  [[ $# -eq 0 ]] || die "verification takes no arguments"
  local installed="/Applications/AgentPace.app"
  local installed_exe="$installed/Contents/MacOS/AgentPace"
  [[ -x "$installed_exe" ]] || die "installed app not found at $installed"
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :AgentPaceSupportsUIVerification' "$installed/Contents/Info.plist" 2>/dev/null)" == true ]] ||
    die "installed app lacks safe offscreen verification support"
  local version
  version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$installed/Contents/Info.plist" 2>/dev/null || echo unknown)"
  echo "Installed app: $installed ($version)"
  codesign --verify --deep --strict "$installed"
  echo "PASS [codesign] $installed signature valid"
  if pluginkit -m -v -i com.christian.agentpace.widget 2>/dev/null | grep -q "com.christian.agentpace.widget"; then
    echo "PASS [widgetkit] com.christian.agentpace.widget registered"
  else
    die "com.christian.agentpace.widget not registered in pluginkit"
  fi
  local uid_num
  uid_num="$(id -u)"
  if launchctl print "gui/$uid_num/com.christian.agentpace.sync" >/dev/null 2>&1; then
    echo "PASS [launchagent] com.christian.agentpace.sync loaded"
  else
    die "com.christian.agentpace.sync LaunchAgent not loaded"
  fi
  "$installed_exe" --verify-ui
}

cmd_video() {
  local output="${1:-}"
  [[ -n "$output" ]] || die "usage: dev-headless.sh video <output.mp4> [--light|--dark] [--seconds N] [--fade N] [--scenario NAME] <surface> [surface...]"
  shift
  local seconds="1.5" fade="0.4" dark=false scenario="realistic" scale="1"
  local surfaces=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --light) dark=false ;;
      --dark) dark=true ;;
      --seconds) shift; seconds="${1:?--seconds needs a value}" ;;
      --fade) shift; fade="${1:?--fade needs a value}" ;;
      --scenario) shift; scenario="${1:?--scenario needs a value}" ;;
      --scale) shift; scale="${1:?--scale needs a value}" ;;
      --*) die "unknown video option: $1" ;;
      *) surfaces+=("$1") ;;
    esac
    shift
  done
  [[ ${#surfaces[@]} -gt 0 ]] || die "video needs at least one surface"
  command -v ffmpeg >/dev/null 2>&1 || die "ffmpeg is required for video export"
  python3 - "$seconds" "$fade" <<'PY' || die "--seconds must be greater than --fade (both > 0)"
import sys
s, f = float(sys.argv[1]), float(sys.argv[2])
sys.exit(0 if s > f > 0 else 1)
PY
  cmd_build if-needed
  local out frames
  out="$(absolute_path "$output")"
  mkdir -p "$(dirname "$out")"
  frames="$(mktemp -d "${TMPDIR:-/tmp}/agentpace-video.XXXXXX")"
  local color_args=(--light)
  [[ "$dark" == true ]] && color_args=(--dark)

  local frame_inputs=() filter=""
  local index=0 surface frame
  for surface in "${surfaces[@]}"; do
    frame="$frames/frame-$(printf '%03d' "$index").png"
    "$EXE" --export-snapshot "$surface" "$frame" "${color_args[@]}" --scenario "$scenario" --scale "$scale" >/dev/null
    frame_inputs+=(-loop 1 -t "$seconds" -i "$frame")
    filter+="[${index}:v]fps=30,format=yuv420p[v${index}];"
    index=$((index + 1))
  done

  local count=${#surfaces[@]}
  local map_label="[v0]"
  if [[ $count -gt 1 ]]; then
    local chain="[v0]"
    index=1
    while [[ $index -lt $count ]]; do
      local offset
      offset="$(python3 -c "import sys; k=float(sys.argv[1]); s=float(sys.argv[2]); f=float(sys.argv[3]); print(f'{k*(s-f):.3f}')" "$index" "$seconds" "$fade")"
      filter+="${chain}[v${index}]xfade=transition=fade:duration=${fade}:offset=${offset}[x${index}];"
      chain="[x${index}]"
      map_label="[x${index}]"
      index=$((index + 1))
    done
  fi
  filter="${filter%;}"
  ffmpeg -hide_banner -loglevel error -y "${frame_inputs[@]}" -filter_complex "$filter" -map "$map_label" \
    -c:v libx264 -pix_fmt yuv420p -movflags +faststart -r 30 "$out"
  rm -rf "$frames"
  echo "Saved video: $output ($count surface(s), ${seconds}s each)"
}

cmd_build_ios() {
  local fingerprint=""
  if can_reuse_build; then
    fingerprint="$(build_fingerprint "" iOSApp iOSWidget)"
  fi
  if [[ "${1:-}" == "if-needed" && -f "$IOS_APP/Info.plist" ]] && build_is_current "$IOS_DERIVED" "$fingerprint"; then
    return
  fi
  echo "Building AgentPaceiOS for Simulator into build/headless-ios/..."
  invalidate_build "$IOS_DERIVED" "$fingerprint"
  touch "$IOS_DERIVED/.metadata_never_index"
  local log="$IOS_DERIVED/logs/xcodebuild.log"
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
  [[ -f "$IOS_APP/Info.plist" ]] || die "build finished but $IOS_APP/Info.plist is missing"
  finish_build "$IOS_DERIVED" "$fingerprint"
  echo "Built $IOS_APP"
}

headless_ios_device() {
  python3 - "$@" <<'PY'
import json, subprocess, sys

def simctl(*args):
    return subprocess.check_output(["xcrun", "simctl", *args], text=True, pass_fds=(8, 9))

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

lock_ios_device() {
  local device_lock_root
  device_lock_root="$(getconf DARWIN_USER_TEMP_DIR)"
  [[ "$device_lock_root" == /* ]] || die "could not locate the macOS user temporary directory"
  lock_build_dir "${device_lock_root%/}/agentpace-headless-simulator" 8
}

cmd_ios_screenshot() {
  local output="${1:-}"
  [[ -n "$output" ]] || die "usage: dev-headless.sh ios-screenshot <output.png>"
  lock_ios_device
  cmd_build_ios if-needed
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

cmd_ios_video() {
  local output="${1:-}"
  [[ -n "$output" ]] || die "usage: dev-headless.sh ios-video <output.mp4> [--seconds N]"
  shift
  local seconds="5"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --seconds) shift; seconds="${1:?--seconds needs a value}" ;;
      *) die "unknown ios-video option: $1" ;;
    esac
    shift
  done
  lock_ios_device
  cmd_build_ios if-needed
  local udid out log
  udid="$(headless_ios_device)"
  out="$(absolute_path "$output")"
  mkdir -p "$(dirname "$out")"
  mkdir -p "$IOS_DERIVED/logs"
  log="$IOS_DERIVED/logs/record-video.log"
  xcrun simctl boot "$udid" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$udid" -b >/dev/null
  xcrun simctl install "$udid" "$IOS_APP"
  xcrun simctl terminate "$udid" "$IOS_BUNDLE_ID" >/dev/null 2>&1 || true
  python3 "$ROOT/Scripts/record-ios-video.py" "$udid" "$IOS_BUNDLE_ID" "$seconds" "$out" "$log"
  echo "Saved headless Simulator video: $output (device $udid, ${seconds}s)"
}

usage() {
  sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
}

command="${1:-}"
shift || true
case "$command" in
  build|verify|snapshot|showcase|surfaces|video) lock_build_dir "$DERIVED" 9 ;;
  build-ios|ios-screenshot|ios-video) lock_build_dir "$IOS_DERIVED" 9 ;;
esac
case "$command" in
  build) cmd_build ;;
  verify) cmd_verify "$@" ;;
  verify-installed) cmd_verify_installed "$@" ;;
  snapshot) cmd_snapshot "$@" ;;
  showcase) cmd_showcase "$@" ;;
  surfaces) cmd_surfaces ;;
  video) cmd_video "$@" ;;
  build-ios) cmd_build_ios ;;
  ios-screenshot) cmd_ios_screenshot "$@" ;;
  ios-video) cmd_ios_video "$@" ;;
  ""|-h|--help|help) usage ;;
  *) die "unknown command: $command (run Scripts/dev-headless.sh --help)" ;;
esac
