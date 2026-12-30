#!/bin/bash
set -euo pipefail

CDPATH= cd -- "$(dirname "$0")/.."
source Scripts/build-lock.sh

for suite in "$@"; do
    case "$suite" in
        evidence|forecast|advice|studio|widget|onboarding) ;;
        *)
            printf 'Usage: %s [evidence|forecast|advice|studio|widget|onboarding ...]\n' "$0" >&2
            exit 2
            ;;
    esac
done

build_dir="$(pwd -P)/build/reset-tests"
lock_build_dir "$build_dir" 9
if [[ -L "$build_dir/modules" ]]; then
    printf 'Refusing a symlinked module cache: %s\n' "$build_dir/modules" >&2
    exit 1
fi
temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/agentpace-reset-tests.XXXXXX")"
trap 'rm -rf -- "$temp_dir"' EXIT
mkdir "$temp_dir/bin" "$temp_dir/fixtures"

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

compiler=(xcrun swiftc -j 2 -parse-as-library -enable-bare-slash-regex -module-cache-path "$build_dir/modules")

if [[ $# -eq 0 ]]; then
    set -- evidence forecast advice studio widget onboarding
fi

for suite in "$@"; do
    binary="$temp_dir/bin/test-reset-$suite"
    if [[ "$suite" == onboarding ]]; then
        onboarding_home="$(mktemp -d "$temp_dir/onboarding.XXXXXX")"
        # Match Foundation's spelling for temporary paths under /var and /tmp.
        onboarding_home="$(cd -P -- "$onboarding_home" && pwd -P)"
        if [[ "$onboarding_home" == /private/* && "${onboarding_home#/private}" -ef "$onboarding_home" ]]; then
            onboarding_home="${onboarding_home#/private}"
        fi
        binary="$temp_dir/bin/agentpace-onboarding-tests-${onboarding_home##*.}"
    fi
    if [[ -L "$binary" ]]; then
        printf 'Refusing a symlinked test binary: %s\n' "$binary" >&2
        exit 1
    fi
    case "$suite" in
        evidence|forecast|advice)
            "${compiler[@]}" "${sources[@]}" "Scripts/test-reset-$suite.swift" -o "$binary"
            ;;
        widget)
            "${compiler[@]}" Shared/{SnapshotModel,SnapshotStore,MobileQuotaService,WidgetViews}.swift \
                Scripts/test-widget-reset-plan.swift -o "$binary"
            ;;
        studio|onboarding)
            test_source="Scripts/test-reset-studio.swift"
            if [[ "$suite" == onboarding ]]; then
                test_source="Scripts/test-onboarding.swift"
            fi
            "${compiler[@]}" -D AGENTPACE_STUDIO_TESTS \
                Shared/{SnapshotModel,SnapshotStore,StandaloneFetchers,WidgetViews}.swift \
                App/*.swift "$test_source" -o "$binary"
            ;;
    esac
    if [[ "$suite" == onboarding ]]; then
        TMPDIR="$temp_dir/fixtures" CFFIXED_USER_HOME="$onboarding_home" "$binary"
    else
        TMPDIR="$temp_dir/fixtures" "$binary"
    fi
done
