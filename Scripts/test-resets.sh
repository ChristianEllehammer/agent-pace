#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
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

for suite in evidence forecast advice; do
    binary="$temp_dir/test-reset-$suite"
    xcrun swiftc -parse-as-library -enable-bare-slash-regex -module-cache-path "$temp_dir/modules" \
        "${sources[@]}" "Scripts/test-reset-$suite.swift" -o "$binary"
    TMPDIR="$temp_dir" "$binary"
done
