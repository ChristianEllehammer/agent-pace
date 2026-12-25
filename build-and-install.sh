#!/bin/bash
set -euo pipefail
umask 022

ROOT="$(cd "$(dirname "$0")" && pwd)"
DERIVED="$ROOT/build"
APP_SRC="$DERIVED/Build/Products/Release/AgentPace.app"
APP_DST="/Applications/AgentPace.app"
APP_EXE="$APP_DST/Contents/MacOS/AgentPace"

if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  DEV_SHA="$(git -C "$ROOT" rev-parse --short=7 HEAD)"
  DEV_ARGS=(--channel dev --sha "$DEV_SHA")
  if [[ -n "$(git -C "$ROOT" status --porcelain 2>/dev/null || true)" ]]; then
    DEV_ARGS+=(--dirty)
  fi
  DEV_VERSION="$(python3 "$ROOT/Scripts/release_version.py" resolve "${DEV_ARGS[@]}" | awk -F= '$1=="version" {print $2}')"
else
  DEV_VERSION="0.0.0-alpha.local"
fi
if [[ -z "$DEV_VERSION" ]]; then
  echo "Could not resolve developer build version." >&2
  exit 1
fi
DEV_BUILD="$(date -u +%Y%m%d%H%M)"
INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_DST/Contents/Info.plist" 2>/dev/null || true)"

NEEDS_BUILD=1
if [[ -x "$APP_EXE" ]] \
  && [[ "$INSTALLED_VERSION" == "$DEV_VERSION" ]] \
  && [[ -d "$ROOT/App" ]] \
  && [[ -d "$ROOT/Shared" ]] \
  && [[ -d "$ROOT/Widget" ]] \
  && [[ -d "$ROOT/Resources" ]] \
  && [[ -d "$ROOT/AgentPace.xcodeproj" ]]; then
  if NEWER_INPUT="$(find \
    "$ROOT/App" \
    "$ROOT/Shared" \
    "$ROOT/Widget" \
    "$ROOT/Resources" \
    "$ROOT/AgentPace.xcodeproj" \
    \( -name '.DS_Store' -o -name 'xcuserdata' \) -prune -o \
    -newer "$APP_EXE" -print -quit 2>/dev/null)"; then
    if [[ -z "$NEWER_INPUT" ]]; then
      NEEDS_BUILD=0
    fi
  fi
fi

if [[ "$NEEDS_BUILD" -eq 0 ]]; then
  echo "Installed app is up to date; skipping build and reinstall."
else
  # Auto-detect local Apple Development signing identity (or fall back to ad-hoc signing)
  SIGN_IDENTITY="-"
  DEV_TEAM=""
  DETECTED_CERT="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/ {print $2; exit}' || true)"
  if [[ -n "$DETECTED_CERT" ]]; then
    SIGN_IDENTITY="$DETECTED_CERT"
    DEV_TEAM="$(security find-certificate -c "$DETECTED_CERT" -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null | sed -n 's/.*OU=\([A-Z0-9]*\).*/\1/p' || true)"
    echo "Signing with: $SIGN_IDENTITY (Team: ${DEV_TEAM:-auto})"
  else
    echo "No Apple Development cert found; using ad-hoc signing."
  fi

  echo "Building AgentPace $DEV_VERSION (Developer build, Release, Hardened Runtime)..."
  mkdir -p "$DERIVED"
  touch "$DERIVED/.metadata_never_index"
  xcodebuild \
    -project "$ROOT/AgentPace.xcodeproj" \
    -scheme AgentPace \
    -configuration Release \
    -derivedDataPath "$DERIVED" \
    ONLY_ACTIVE_ARCH=YES \
    COMPILER_INDEX_STORE_ENABLE=NO \
    MARKETING_VERSION="$DEV_VERSION" \
    CURRENT_PROJECT_VERSION="$DEV_BUILD" \
    CODE_SIGN_IDENTITY="$SIGN_IDENTITY" \
    DEVELOPMENT_TEAM="$DEV_TEAM" \
    -quiet \
    build

  echo "Verifying built app signature before install..."
  codesign --verify --deep --strict --verbose=2 "$APP_SRC"

  echo "Installing to $APP_DST..."
  pkill -x AgentPace 2>/dev/null || true
  pluginkit -r "$APP_SRC/Contents/PlugIns/AgentPaceWidget.appex" 2>/dev/null || true
  rm -rf "$APP_DST"
  cp -R "$APP_SRC" "$APP_DST"
  rm -rf "$APP_SRC"

  echo "Verifying installed code signature..."
  codesign --verify --deep --strict --verbose=2 "$APP_DST"

  echo "Registering WidgetKit extension..."
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DST"
  pluginkit -a "$APP_DST/Contents/PlugIns/AgentPaceWidget.appex" || true
  pluginkit -e use -i com.christian.agentpace.widget || true
  # macOS keeps the old widget process alive after its bundle is replaced, then
  # rejects everything it draws ("Bundle version did not match"), which freezes the
  # widget. Stop only the installed copy; macOS relaunches it from the new bundle.
  pkill -f "^$APP_DST/Contents/PlugIns/AgentPaceWidget\.appex/Contents/MacOS/AgentPaceWidget" 2>/dev/null || true
fi

echo "Installing user LaunchAgent (every 3 min, standalone)..."
AGENT_DST="$HOME/Library/LaunchAgents/com.christian.agentpace.sync.plist"
mkdir -p -m 700 "$HOME/Library/LaunchAgents"
AGENT_TMP="$(mktemp "$HOME/Library/LaunchAgents/.agentpace-sync.XXXXXX")"
trap 'rm -f "$AGENT_TMP"' EXIT
chmod 600 "$AGENT_TMP"
cat > "$AGENT_TMP" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>com.christian.agentpace.sync</string>
	<key>ProgramArguments</key>
	<array>
		<string>/Applications/AgentPace.app/Contents/MacOS/AgentPace</string>
		<string>--sync-once</string>
	</array>
	<key>StartInterval</key>
	<integer>180</integer>
	<key>RunAtLoad</key>
	<true/>
	<key>ThrottleInterval</key>
	<integer>10</integer>
	<key>ProcessType</key>
	<string>Background</string>
	<key>LowPriorityIO</key>
	<true/>
	<key>Umask</key>
	<integer>63</integer>
</dict>
</plist>
PLIST
plutil -lint "$AGENT_TMP" >/dev/null

UID_NUM="$(id -u)"
if [[ -f "$AGENT_DST" && ! -L "$AGENT_DST" ]] \
  && cmp -s "$AGENT_TMP" "$AGENT_DST" \
  && [[ "$(stat -f '%Lp' "$AGENT_DST" 2>/dev/null || true)" == "600" ]] \
  && launchctl print "gui/$UID_NUM/com.christian.agentpace.sync" >/dev/null 2>&1; then
  rm -f "$AGENT_TMP"
  echo "LaunchAgent is already up to date and loaded."
else
  mv -f "$AGENT_TMP" "$AGENT_DST"
  trap - EXIT
  launchctl bootout "gui/$UID_NUM/com.christian.agentpace.sync" 2>/dev/null || true
  launchctl bootstrap "gui/$UID_NUM" "$AGENT_DST"
fi

if [[ "$NEEDS_BUILD" -eq 1 ]]; then
  echo "Running initial standalone sync..."
  "$APP_EXE" --sync-once --force || true
fi

echo "Done! Installed $APP_DST ($DEV_VERSION)."
