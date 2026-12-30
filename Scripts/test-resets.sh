#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
source Scripts/build-lock.sh

for suite in "$@"; do
    case "$suite" in
        evidence|forecast|advice|studio) ;;
        *)
            printf 'Usage: %s [evidence|forecast|advice|studio ...]\n' "$0" >&2
            exit 2
            ;;
    esac
done

build_dir="$(pwd -P)/build/reset-tests"
lock_build_dir "$build_dir" 9
for path in "$build_dir/bin" "$build_dir/modules"; do
    if [[ -L "$path" ]]; then
        printf 'Refusing a symlinked test output directory: %s\n' "$path" >&2
        exit 1
    fi
done
mkdir -p "$build_dir/bin"
temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/agentpace-reset-tests.XXXXXX")"
trap 'rm -rf -- "$temp_dir"' EXIT

sources=(
    Shared/SnapshotModel.swift
    Shared/SnapshotStore.swift
    Shared/StandaloneFetchers.swift
    App/ResetEvidence.swift
    App/ResetHistoryStore.swift
    App/ResetCodexReader.swift
    App/ResetForecast.swift
    App/ResetForecastHistory.swift
    App/ResetAdvice.swift
)

if [[ $# -eq 0 ]]; then
    set -- evidence forecast advice studio
fi

for suite in "$@"; do
    binary="$build_dir/bin/test-reset-$suite"
    case "$suite" in
        evidence|forecast|advice)
            xcrun swiftc -parse-as-library -enable-bare-slash-regex -module-cache-path "$build_dir/modules" \
                "${sources[@]}" "Scripts/test-reset-$suite.swift" -o "$binary"
            ;;
        studio)
            xcrun swiftc -j 6 -parse-as-library -enable-bare-slash-regex -D AGENTPACE_STUDIO_TESTS \
                -module-cache-path "$build_dir/modules" Shared/{SnapshotModel,SnapshotStore,StandaloneFetchers,WidgetViews}.swift \
                App/*.swift Scripts/test-reset-studio.swift -o "$binary"
            ;;
    esac
    TMPDIR="$temp_dir" "$binary"
done
