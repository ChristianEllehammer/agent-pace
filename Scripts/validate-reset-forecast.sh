#!/bin/bash
set -euo pipefail

CDPATH= cd "$(dirname "$0")/.."
temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/agentpace-forecast-validation.XXXXXX")"
trap 'rm -rf -- "$temp_dir"' EXIT
xcrun swiftc -parse-as-library App/ResetForecast.swift Scripts/validate-reset-forecast.swift -o "$temp_dir/validate"
"$temp_dir/validate"
