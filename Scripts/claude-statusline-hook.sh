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
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"

PYTHON_BIN="/usr/bin/python3"
if [[ ! -x "$PYTHON_BIN" ]]; then
  exit 0
fi

"$PYTHON_BIN" -c '
import datetime
import json
import math
import os
import stat
import sys

def fail():
    sys.exit(0)

raw = sys.stdin.read(262145)
if len(raw) > 262144 or not raw.strip():
    fail()
try:
    data = json.loads(raw)
except Exception:
    fail()
if not isinstance(data, dict):
    fail()

rl = data.get("rate_limits")
if not isinstance(rl, dict):
    fail()

out = {}
for key in ("five_hour", "seven_day"):
    bucket = rl.get(key)
    if not isinstance(bucket, dict):
        continue
    utilization = bucket.get("used_percentage", bucket.get("utilization", 0))
    if isinstance(utilization, bool) or not isinstance(utilization, (int, float)):
        continue
    utilization = float(utilization)
    if not math.isfinite(utilization):
        continue
    utilization = max(0.0, min(100.0, utilization))
    resets_at = bucket.get("resets_at")
    # Claude Code sends Unix seconds; AgentPace reads ISO 8601 text.
    if isinstance(resets_at, (int, float)) and not isinstance(resets_at, bool):
        try:
            resets_at = datetime.datetime.fromtimestamp(resets_at, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        except (OverflowError, OSError, ValueError):
            continue
    if resets_at is not None:
        if not isinstance(resets_at, str) or not (1 <= len(resets_at) <= 64):
            continue
    out[key] = {"utilization": utilization, "resets_at": resets_at}

if not out:
    fail()

dest_dir = os.path.expanduser("~/.config/agentpace")
try:
    st = os.lstat(dest_dir)
    if not stat.S_ISDIR(st.st_mode):
        fail()
except FileNotFoundError:
    os.makedirs(dest_dir, mode=0o700, exist_ok=True)
    st = os.lstat(dest_dir)
except OSError:
    fail()

if st.st_uid != os.getuid():
    fail()
try:
    os.chmod(dest_dir, 0o700)
except OSError:
    pass
st = os.lstat(dest_dir)
if not stat.S_ISDIR(st.st_mode) or (st.st_mode & 0o077) != 0:
    fail()

import tempfile

fd, tmp = tempfile.mkstemp(prefix=".claude-usage-", dir=dest_dir)
try:
    os.fchmod(fd, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(out, f)
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp, os.path.join(dest_dir, "claude-usage.json"))
except Exception:
    try:
        os.unlink(tmp)
    except OSError:
        pass
    raise
'
