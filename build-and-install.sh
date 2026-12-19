#!/bin/bash
set -euo pipefail
umask 022

ROOT="$(cd "$(dirname "$0")" && pwd)"
DERIVED="$ROOT/build"
APP_SRC="$DERIVED/Build/Products/Release/AgentPace.app"
APP_DST="/Applications/AgentPace.app"

# Auto-detect local Apple Development signing identity (or fall back cleanly to ad-hoc signing)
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

echo "Building AgentPace (Release, Hardened Runtime)..."
xcodebuild \
  -project "$ROOT/AgentPace.xcodeproj" \
  -scheme AgentPace \
  -configuration Release \
  -derivedDataPath "$DERIVED" \
  CODE_SIGN_IDENTITY="$SIGN_IDENTITY" \
  DEVELOPMENT_TEAM="$DEV_TEAM" \
  build

echo "Installing to $APP_DST..."
pkill -x AgentPace 2>/dev/null || true
pluginkit -r "$APP_SRC/Contents/PlugIns/AgentPaceWidget.appex" 2>/dev/null || true
rm -rf "$APP_DST"
cp -R "$APP_SRC" "$APP_DST"
rm -rf "$APP_SRC"

echo "Verifying code signature..."
codesign --verify --deep --strict --verbose=2 "$APP_DST"

echo "Registering WidgetKit extension..."
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DST"
pluginkit -a "$APP_DST/Contents/PlugIns/AgentPaceWidget.appex" || true
pluginkit -e use -i com.christian.agentpace.widget || true

echo "Installing user LaunchAgent (every 3 min, standalone)..."
AGENT_DST="$HOME/Library/LaunchAgents/com.christian.agentpace.sync.plist"
mkdir -p -m 700 "$HOME/Library/LaunchAgents"
cat > "$AGENT_DST.tmp" <<PLIST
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
</dict>
</plist>
PLIST
chmod 600 "$AGENT_DST.tmp"
plutil -lint "$AGENT_DST.tmp" >/dev/null
mv -f "$AGENT_DST.tmp" "$AGENT_DST"

UID_NUM="$(id -u)"
launchctl bootout "gui/$UID_NUM/com.christian.agentpace.sync" 2>/dev/null || true
launchctl bootstrap "gui/$UID_NUM" "$AGENT_DST"

echo "Running initial standalone sync..."
"$APP_DST/Contents/MacOS/AgentPace" --sync-once --force || true

echo "Done! Installed $APP_DST."
