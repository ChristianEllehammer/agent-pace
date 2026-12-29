"""Exercise the built AgentPace CLI with isolated, synthetic snapshots."""

import json
import pathlib
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time
import uuid


def window(remaining, reset, minutes):
    return dict(leftPercent=remaining, resetsAtEpoch=reset, windowMinutes=minutes)


def account(account_id, observed, session, weekly):
    return dict(provider="codex", accountId=account_id, updatedAtEpoch=observed,
                session=session, weekly=weekly)


def test(source):
    slug = "quota-test-" + uuid.uuid4().hex
    support = pathlib.Path.home() / "Library/Application Support" / ("AgentPace Dev-" + slug)
    support.mkdir(mode=0o700)
    container = pathlib.Path.home() / "Library/Containers" / f"com.christian.agentpace.{slug}.widget"
    container.mkdir(mode=0o700)
    try:
        with tempfile.TemporaryDirectory() as temporary:
            contents = pathlib.Path(temporary) / "QuotaTest.app/Contents"
            binary = contents / "MacOS/AgentPace"
            binary.parent.mkdir(parents=True)
            shutil.copy2(source, binary)
            with (contents / "Info.plist").open("wb") as file:
                plistlib.dump({
                    "CFBundleIdentifier": "test.agentpace." + slug,
                    "CFBundleExecutable": "AgentPace",
                    "AgentPaceVariant": "dev",
                    "AgentPaceProfileSlug": slug,
                    "AgentPaceBundleSuffix": "." + slug,
                }, file)

            def read(account_id):
                return json.loads(subprocess.check_output(
                    [binary, "quota", "--json", "--account", account_id], timeout=10,
                ))

            assert read("codex") == {"status": "unavailable"}
            now = time.time()
            session = window(60, now + 1800, 300)
            weekly = window(10, now + 86400, 10080)
            missing = window(0, None, 300)
            expired = window(0, now - 60, 300)
            snapshot = support / "agentpace-snapshot.json"
            snapshot.write_text(json.dumps(dict(schemaVersion=1, generatedAtEpoch=now, providers=[
                account("codex", now - 5, session, window(10.01, now + 86400, 10080)),
                account("codex-second", now - 5, session, weekly),
                account("codex-stale", now - 901, session, weekly),
                account("codex-future", now + 600, session, weekly),
                account("codex-partial", now - 5, missing, weekly),
                account("codex-no-active-window", now - 5, expired, missing),
            ])))
            snapshot.chmod(0o600)

            primary = read("codex")
            secondary = read("codex-second")
            for report in (primary, secondary):
                assert set(report) == {"status", "provider", "observedAt", "session", "weekly"}
                assert report["status"] == "ok" and report["provider"] == "codex"
                assert report["session"]["remainingPercent"] == 60
            assert primary["weekly"]["remainingPercent"] == 10.01
            assert secondary["weekly"]["remainingPercent"] == 10
            assert not any(primary[key]["remainingPercent"] <= 10 for key in ("session", "weekly"))
            assert any(secondary[key]["remainingPercent"] <= 10 for key in ("session", "weekly"))
            assert read("codex-typo") == {"status": "unmatched"}

            for account_id in ("codex-stale", "codex-future"):
                report = read(account_id)
                assert report["status"] == "stale"
                assert "session" not in report and "weekly" not in report
            report = read("codex-partial")
            assert report["status"] == "ok" and report["weekly"]["remainingPercent"] == 10
            assert "session" not in report
            report = read("codex-no-active-window")
            assert report["status"] == "unavailable"
            assert "session" not in report and "weekly" not in report
            valid = account("codex", now - 5, session, weekly)
            conflicting = {**valid, "provider": "claude"}
            missing_id = {key: value for key, value in valid.items() if key != "accountId"}
            missing_stamp = {key: value for key, value in valid.items() if key != "updatedAtEpoch"}
            long_id = "a" * 64
            for key, entries in [
                ("codex", [conflicting, valid]),
                ("codex", [valid, conflicting]),
                ("codex", [conflicting]),
                ("codex-second", [{**conflicting, "accountId": "codex-second"}]),
                ("codex", [missing_id]),
                ("codex", [valid, missing_id]),
                ("codex", [{**valid, "accountId": " codex "}]),
                ("codex", [valid, {**valid, "accountId": " codex "}]),
                ("codex", [missing_stamp]),
                ("codex", [{**valid, "updatedAtEpoch": 0}]),
                ("codex", [{**valid, "weekly": window(101, now + 86400, 10080)}]),
                ("codex", [{**valid, "session": window(-1, now + 1800, 300)}]),
                ("codex", [{**valid, "session": window(5, now + 1800, 0)}]),
                (long_id, [{**valid, "accountId": long_id + "x"}]),
            ]:
                snapshot.write_text(json.dumps(dict(schemaVersion=1, generatedAtEpoch=now,
                                                    providers=entries)))
                assert read(key) == {"status": "unavailable"}, entries

            widget = container / "Data/Library/Application Support" / support.name / snapshot.name
            widget.parent.mkdir(parents=True)
            widget.write_text(json.dumps(dict(schemaVersion=1, generatedAtEpoch=now, providers=[valid])))
            widget.chmod(0o600)
            aged = {**valid, "updatedAtEpoch": now - 901}
            snapshot.write_text(json.dumps(dict(schemaVersion=1, generatedAtEpoch=now, providers=[aged])))
            assert read("codex")["status"] == "ok"
            snapshot.write_text(json.dumps(dict(schemaVersion=1, generatedAtEpoch=now, providers=[conflicting])))
            assert read("codex") == {"status": "unavailable"}

            assert subprocess.run([binary, "quota", "--json"], capture_output=True,
                                  timeout=10).returncode == 2
    finally:
        shutil.rmtree(support)
        shutil.rmtree(container)
    print("Quota pilot passed: exact account selection, freshness, missing and expired windows, 10% boundary, and malformed or ambiguous readings.")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: python3 Scripts/test-quota-pilot.py <built AgentPace binary>")
    test(pathlib.Path(sys.argv[1]))
