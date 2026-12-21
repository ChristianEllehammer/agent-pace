#!/bin/bash
# Build and run labelled AgentPace profiles beside the installed /Applications/AgentPace.app.
# Each profile has its own app name, bundle id, storage and Keychain service, shows demo data
# only, and never touches the installed app or another profile.
#
# From a checkout:
#   Scripts/dev-app.sh [build] [profile]   build (profile defaults to the folder name)
#   Scripts/dev-app.sh run [profile]       build, then open it
#   Scripts/dev-app.sh list                show installed and local builds, and which are running
#
# Installed as ~/.local/bin/agentpace-build (same script, checkout-folder argument):
#   agentpace-build [checkout-folder] [profile-name]   build and open
#   agentpace-build list                               show builds and which are running
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT=""
if [[ -f "$SCRIPT_DIR/../AgentPace.xcodeproj/project.pbxproj" && -f "$SCRIPT_DIR/../App/Info.plist" ]]; then
  REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
fi
PROFILES_ROOT="${AGENTPACE_PROFILES_ROOT:-$HOME/Library/Application Support/AgentPace builds}"
INSTALLED_APP="${AGENTPACE_INSTALLED_APP:-/Applications/AgentPace.app}"
PROG="$(basename "$0")"

die() { echo "$PROG: $*" >&2; exit 1; }

usage() {
  cat <<EOF
usage: agentpace-build [checkout-folder] [profile-name]   build and open a profile
       agentpace-build list                               show builds and which are running

In a checkout:
  Scripts/dev-app.sh [build] [profile]   build only (profile defaults to the folder name)
  Scripts/dev-app.sh run [profile]       build and open
  Scripts/dev-app.sh list                show builds and which are running
EOF
}

plist_value() {
  /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null || true
}

slug_for() {
  local slug
  slug="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//')"
  if [[ -z "$slug" ]]; then slug="profile"; fi
  printf '%s' "$slug"
}

default_profile() {
  basename "$1"
}

# Same six colours, picked the same way, as gui-build.
color_for() {
  local colors=('#c2410c' '#7c3aed' '#0f766e' '#be185d' '#1d4ed8' '#4d7c0f')
  printf '%s' "${colors[$(( $(printf '%s' "$1" | cksum | cut -d' ' -f1) % 6 ))]}"
}

build_label() {
  local checkout="$1" profile="$2" branch commit
  branch="$(git -C "$checkout" branch --show-current 2>/dev/null || true)"
  commit="$(git -C "$checkout" rev-parse --short HEAD 2>/dev/null || echo '?')"
  [[ -z "$(git -C "$checkout" status --porcelain 2>/dev/null || true)" ]] || commit="$commit + edits"
  printf 'DEV  %s  |  %s %s' "$profile" "${branch:-detached}" "$commit"
}

app_executable() {
  local app="$1" exe
  exe="$(plist_value "$app" CFBundleExecutable)"
  [[ -n "$exe" ]] || exe="AgentPace"
  printf '%s/Contents/MacOS/%s\n' "$app" "$exe"
}

running_pid() {
  local app="$1" exe
  [[ -d "$app" ]] || return 0
  exe="$(app_executable "$app")"
  ps -axww -o pid=,command= | AGENTPACE_EXE="$exe" awk '
    BEGIN { exe = ENVIRON["AGENTPACE_EXE"] }
    {
      line = $0
      sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "", line)
      if (line != exe && substr(line, 1, length(exe) + 1) != exe " ") next
      args = substr(line, length(exe) + 1)
      if (args ~ / --(sync-once|export-snapshot|export-showcase|list-snapshots)( |$)/) next
      if (found == "") found = $1
    }
    END { if (found != "") print found }
  '
}

refuse_if_running() {
  local profile="$1" profile_dir="$2" app pid
  for app in "$profile_dir"/*.app; do
    pid="$(running_pid "$app")"
    if [[ -n "$pid" ]]; then
      die "The '$profile' build is already open (pid $pid). Quit it first, or pass another profile name."
    fi
  done
}

# Write beside the target and rename over it, so a link is never written through.
write_metadata() {
  local target="$1" tmp
  [[ ! -L "$target" ]] || die "$target is a symlink; not writing it"
  tmp="$(mktemp "$target.XXXXXX")"
  printf '%s\n' "$2" > "$tmp"
  mv -f "$tmp" "$target"
}

resolve_version() {
  local checkout="$1" sha args=() version
  version="0.0.0-alpha.local"
  if git -C "$checkout" rev-parse --git-dir >/dev/null 2>&1 && [[ -f "$checkout/Scripts/release_version.py" ]]; then
    sha="$(git -C "$checkout" rev-parse --short=7 HEAD)"
    args=(--channel dev --sha "$sha")
    if [[ -n "$(git -C "$checkout" status --porcelain 2>/dev/null || true)" ]]; then
      args+=(--dirty)
    fi
    version="$(python3 "$checkout/Scripts/release_version.py" resolve "${args[@]}" | awk -F= '$1=="version" {print $2}')"
  fi
  [[ -n "$version" ]] || die "could not resolve developer build version"
  printf '%s' "$version"
}

build_profile() {
  local checkout="$1" profile="$2" should_run="$3"
  [[ -n "$profile" ]] || die "profile name cannot be empty"
  if printf '%s' "$profile" | grep -Eq '[:<>"&/\\]'; then
    die "profile name cannot contain slashes, colons, quotes, ampersands, or angle brackets"
  fi
  local checkout_abs
  checkout_abs="$(cd "$checkout" && pwd)" || die "checkout folder not found: $checkout"
  [[ -f "$checkout_abs/AgentPace.xcodeproj/project.pbxproj" ]] || die "$checkout_abs is not an AgentPace checkout"
  if ! grep -q 'AGENTPACE_BUNDLE_SUFFIX' "$checkout_abs/AgentPace.xcodeproj/project.pbxproj"; then
    die "this checkout does not support labelled local builds yet; update it to main first"
  fi

  [[ -f "$checkout_abs/Scripts/dev-icon.swift" ]] || die "this checkout cannot mark its builds yet; update it to main first"
  grep -q '<key>AgentPaceDemoIsolation</key>' "$checkout_abs/App/Info.plist" \
    || die "this checkout's dev builds could reach real accounts; update it to main first"
  local color
  color="$(color_for "$profile")"

  local slug profile_dir app_name app_dest app_src derived log version build_num pid
  slug="$(slug_for "$profile")"
  profile_dir="$PROFILES_ROOT/$slug"
  app_name="AgentPace DEV $profile.app"
  app_dest="$profile_dir/$app_name"
  local bundle_id="com.christian.agentpace.dev.$slug"
  mkdir -p "$PROFILES_ROOT"
  LOCK_DIR="$PROFILES_ROOT/.lock-$slug"
  mkdir "$LOCK_DIR" 2>/dev/null || die "another build of '$slug' is in progress (if not, remove $LOCK_DIR)"
  trap 'rmdir "$LOCK_DIR" 2>/dev/null || true' EXIT
  # Ownership is checked under the lock, so two similar names cannot both pass.
  local path
  for path in "$PROFILES_ROOT" "$profile_dir" "$profile_dir/source" "$profile_dir/profile" "$app_dest"; do
    [[ ! -L "$path" ]] || die "$path is a symlink; not building into it"
  done
  if [[ -f "$profile_dir/profile" && "$(cat "$profile_dir/profile")" != "$profile" ]]; then
    die "'$profile' would share an identity with the existing '$(cat "$profile_dir/profile")' build; pick another name"
  fi
  # Finish an interrupted replacement before anything can overwrite the backup.
  local backup="$profile_dir/.old-$app_name"
  if [[ -d "$backup" && ! -e "$app_dest" ]]; then
    mv "$backup" "$app_dest" || die "could not restore the previous build; it is at $backup"
    echo "Restored the previous '$profile' build."
  fi
  refuse_if_running "$profile" "$profile_dir"

  version="$(resolve_version "$checkout_abs")"
  build_num="$(date -u +%Y%m%d%H%M)"
  derived="$checkout_abs/build/dev-app/$slug"
  log="$derived/xcodebuild.log"
  app_src="$derived/Build/Products/Release/AgentPace-Dev-$slug.app"
  echo "Building AgentPace DEV $profile $version from $checkout_abs..."
  mkdir -p "$derived"
  touch "$derived/.metadata_never_index"
  if ! xcodebuild \
    -project "$checkout_abs/AgentPace.xcodeproj" \
    -scheme AgentPace \
    -configuration Release \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$derived" \
    ONLY_ACTIVE_ARCH=YES \
    COMPILER_INDEX_STORE_ENABLE=NO \
    AGENTPACE_VARIANT=dev \
    AGENTPACE_PROFILE="$profile" \
    AGENTPACE_PROFILE_SLUG="$slug" \
    AGENTPACE_BUNDLE_SUFFIX=".dev.$slug" \
    AGENTPACE_NAME_SUFFIX=" DEV $profile" \
    AGENTPACE_PRODUCT_SUFFIX="-Dev-$slug" \
    AGENTPACE_BUILD_COLOR="$color" \
    AGENTPACE_BUILD_LABEL="$(build_label "$checkout_abs" "$profile")" \
    MARKETING_VERSION="$version" \
    CURRENT_PROJECT_VERSION="$build_num" \
    CODE_SIGN_IDENTITY='-' \
    DEVELOPMENT_TEAM='' \
    CODE_SIGNING_REQUIRED=NO \
    build >"$log" 2>&1; then
    echo "Build failed. Last lines of $log:" >&2
    tail -n 80 "$log" >&2
    exit 1
  fi
  [[ -d "$app_src" ]] || die "build finished but $app_src is missing"

  local built_id
  built_id="$(plist_value "$app_src" CFBundleIdentifier)"
  if [[ "$built_id" != "$bundle_id" ]]; then
    die "unexpected bundle id '$built_id' (expected $bundle_id)"
  fi
  [[ "$(plist_value "$app_src" AgentPaceDemoIsolation)" == 2 ]] \
    || die "the built app does not declare demo isolation; not installing it"

  mkdir -p "$profile_dir"
  local stage_dir
  stage_dir="$(mktemp -d "$profile_dir/.new.XXXXXX")"
  local staged="$stage_dir/$app_name"
  ditto "$app_src" "$staged"
  # A Dock icon in the build's colour with its name, then re-seal the outer app.
  local icon_tmp size
  icon_tmp="$(mktemp -d "${TMPDIR:-/tmp}/agentpace-icon.XXXXXX")"
  swift "$checkout_abs/Scripts/dev-icon.swift" "$icon_tmp/icon.png" "$color" "$profile"
  mkdir "$icon_tmp/i.iconset"
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$icon_tmp/icon.png" --out "$icon_tmp/i.iconset/icon_${size}x$size.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) "$icon_tmp/icon.png" --out "$icon_tmp/i.iconset/icon_${size}x$size@2x.png" >/dev/null
  done
  iconutil -c icns "$icon_tmp/i.iconset" -o "$staged/Contents/Resources/AppIcon.icns"
  rm -rf "$icon_tmp"
  codesign --force --sign - --preserve-metadata=entitlements,identifier,flags "$staged" 2>/dev/null \
    || die "could not re-sign the staged app"
  if ! codesign --verify --deep --strict "$staged" >/dev/null 2>&1; then
    rm -rf "$stage_dir"
    die "staged app failed signature verification"
  fi
  # It may have been opened while this was building.
  refuse_if_running "$profile" "$profile_dir"
  # Replace only a bundle this script built for this profile, and keep it until
  # the new one is in place.
  if [[ -e "$app_dest" || -L "$app_dest" ]]; then
    if [[ -L "$app_dest" || "$(plist_value "$app_dest" CFBundleIdentifier)" != "$bundle_id" ]]; then
      rm -rf "$stage_dir"
      die "$app_dest is not this profile's build; not replacing it"
    fi
    rm -rf "$backup"
    mv "$app_dest" "$backup"
  fi
  if ! mv "$staged" "$app_dest"; then
    if [[ -d "$backup" ]]; then
      mv "$backup" "$app_dest" || die "could not place the new build; the previous one is at $backup"
    fi
    die "could not put the new build in place"
  fi
  rm -rf "$backup" "$stage_dir"
  write_metadata "$profile_dir/source" "$checkout_abs"
  write_metadata "$profile_dir/profile" "$profile"

  echo "Built $app_dest ($version)"
  if [[ "$should_run" == "1" ]]; then
    open -n "$app_dest"
    echo "Opened '$profile' — $(plist_value "$app_dest" CFBundleDisplayName) from $checkout_abs"
  fi
}

print_build_row() {
  local label="$1" app="$2" source="$3"
  if [[ ! -d "$app" ]]; then
    printf '%-20s %-30s %-28s %-16s %s\n' "$label" "-" "-" "not installed" "-"
    return
  fi
  local name version pid state built
  name="$(plist_value "$app" CFBundleDisplayName)"
  version="$(plist_value "$app" CFBundleShortVersionString)"
  pid="$(running_pid "$app")"
  state="not running"
  if [[ -n "$pid" ]]; then state="running ($pid)"; fi
  built="$(plist_value "$app" AgentPaceBuildLabel)"
  if [[ -n "$built" ]]; then source="$source (${built##*|  })"; fi
  printf '%-20s %-30s %-28s %-16s %s\n' "$label" "$name" "$version" "$state" "$source"
}

list_builds() {
  printf '%-20s %-30s %-28s %-16s %s\n' "PROFILE" "APP" "VERSION" "STATE" "SOURCE"
  print_build_row "installed" "$INSTALLED_APP" ""
  [[ -d "$PROFILES_ROOT" ]] || return 0
  local rows dir app slug
  rows="$(mktemp "${TMPDIR:-/tmp}/agentpace-builds.XXXXXX")"
  for dir in "$PROFILES_ROOT"/*; do
    [[ -d "$dir" ]] || continue
    slug="$(basename "$dir")"
    app=""
    for candidate in "$dir"/*.app; do
      if [[ "$(plist_value "$candidate" CFBundleIdentifier)" == "com.christian.agentpace.dev.$slug" ]]; then
        app="$candidate"; break
      fi
    done
    [[ -n "$app" ]] || continue
    print_build_row "$slug" "$app" "$(cat "$dir/source" 2>/dev/null || true)" >> "$rows"
  done
  sort "$rows"
  rm -f "$rows"
}

if [[ -n "$REPO_ROOT" ]]; then
  case "${1:-build}" in
    -h|--help|help) usage ;;
    list|status)
      [[ $# -le 1 ]] || die "usage: dev-app.sh list"
      list_builds
      ;;
    build)
      [[ $# -le 2 ]] || die "usage: dev-app.sh build [profile]"
      build_profile "$REPO_ROOT" "${2:-$(default_profile "$REPO_ROOT")}" 0
      ;;
    run)
      [[ $# -le 2 ]] || die "usage: dev-app.sh run [profile]"
      build_profile "$REPO_ROOT" "${2:-$(default_profile "$REPO_ROOT")}" 1
      ;;
    *) die "unknown command: $1 (try --help)" ;;
  esac
else
  case "${1:-}" in
    -h|--help|help) usage; exit 0 ;;
    list|status)
      [[ $# -le 1 ]] || die "usage: agentpace-build list"
      list_builds
      ;;
    *)
      checkout="${1:-$(pwd)}"
      if [[ ! -d "$checkout" ]]; then die "checkout folder not found: $checkout"; fi
      checkout_abs="$(cd "$checkout" && pwd)"
      profile="${2:-$(default_profile "$checkout_abs")}"
      build_profile "$checkout_abs" "$profile" 1
      ;;
  esac
fi
