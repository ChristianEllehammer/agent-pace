#!/bin/bash
# Optional zero-credential Claude Code statusLine hook for AgentPace.
# Extracts ONLY the rate_limits block (utilization + resets_at) from Claude Code's
# statusLine JSON stdin and writes it atomically with mode 0600 to:
#   ~/.config/agentpace/claude-usage.json
#
# Configure in ~/.claude/settings.json under "statusLine" if you want AgentPace
# to track Claude quotas without granting macOS Keychain access.

set -euo pipefail
umask 077

DEST_DIR="$HOME/.config/agentpace"
DEST="$DEST_DIR/claude-usage.json"
mkdir -p -m 700 "$DEST_DIR"
chmod 700 "$DEST_DIR" 2>/dev/null || true

python3 -c '
import json, os, sys, tempfile
raw = sys.stdin.read(262144)
if not raw.strip():
    sys.exit(0)
data = json.loads(raw)
rl = data.get("rate_limits") or {}
out = {}
for k in ("five_hour", "seven_day"):
    if isinstance(rl.get(k), dict):
        out[k] = {
            "utilization": rl[k].get("used_percentage", rl[k].get("utilization", 0)),
            "resets_at": rl[k].get("resets_at")
        }
if not out:
    sys.exit(0)
dest_dir = os.path.expanduser("~/.config/agentpace")
os.makedirs(dest_dir, mode=0o700, exist_ok=True)
try:
    os.chmod(dest_dir, 0o700)
except OSError:
    pass
fd, tmp = tempfile.mkstemp(prefix=".claude-usage-", dir=dest_dir)
try:
    os.chmod(tmp, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(out, f)
    os.replace(tmp, os.path.join(dest_dir, "claude-usage.json"))
except Exception:
    if os.path.exists(tmp):
        os.unlink(tmp)
    raise
'
