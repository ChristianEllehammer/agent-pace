#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cd "$ROOT/platform/core"
node "$ROOT/platform/scripts/parity/gen-ts.ts" "$TMP/ts-snapshot.json"
cd "$ROOT"
xcrun swiftc -O Shared/SnapshotModel.swift Shared/SnapshotStore.swift "$ROOT/platform/scripts/parity/main.swift" -o "$TMP/parity"
"$TMP/parity" decode "$TMP/ts-snapshot.json"
"$TMP/parity" encode "$TMP/swift-snapshot.json"
cd "$ROOT/platform/core"
node "$ROOT/platform/scripts/parity/check-ts.ts" "$TMP/swift-snapshot.json"
echo "SNAPSHOT_PARITY_OK"
