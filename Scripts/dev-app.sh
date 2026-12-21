#!/bin/bash
# Builds "AgentPace Dev" into build/dev-app/: its own bundle id and storage, demo data only.
# It runs beside the installed AgentPace and never touches it.
#
#   Scripts/dev-app.sh            build
#   Scripts/dev-app.sh run        build, then start it
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="$ROOT/build/dev-app"
APP="$DERIVED/Build/Products/Release/AgentPace.app"
mkdir -p "$DERIVED"
touch "$DERIVED/.metadata_never_index"
if ! xcodebuild -project "$ROOT/AgentPace.xcodeproj" -scheme AgentPace -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DERIVED" \
  ONLY_ACTIVE_ARCH=YES COMPILER_INDEX_STORE_ENABLE=NO \
  AGENTPACE_BUNDLE_SUFFIX=.dev AGENTPACE_NAME_SUFFIX=' Dev' \
  CODE_SIGN_IDENTITY='-' DEVELOPMENT_TEAM='' CODE_SIGNING_REQUIRED=NO \
  build >"$DERIVED/xcodebuild.log" 2>&1; then
  tail -n 60 "$DERIVED/xcodebuild.log" >&2
  exit 1
fi
id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")"
# Never start a build that would pass for the installed app.
[[ "$id" == com.christian.agentpace.dev ]] || { echo "dev-app: unexpected bundle id $id" >&2; exit 1; }
echo "Built $APP"
[[ "${1:-}" == run ]] && open -n -g "$APP"
exit 0
