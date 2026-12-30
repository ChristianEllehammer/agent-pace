#!/usr/bin/env python3
"""Exercise developer build helpers with tiny local tools and no Xcode or Simulator."""

import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
import time
import unittest


SCRIPTS = Path(__file__).resolve().parent
MOCK_TOOL = """#!/usr/bin/env python3
import json
import os
from pathlib import Path
import shutil
import signal
import sys
import time

tool = Path(sys.argv[0]).name
args = sys.argv[1:]


def hold(name):
    gate = os.environ.get(name)
    if gate:
        gate = Path(gate)
        gate.with_suffix(".started").touch()
        deadline = time.monotonic() + 15
        while not gate.exists():
            if time.monotonic() > deadline:
                sys.exit("timed out waiting for fixture")
            time.sleep(0.02)


if tool == "xcodebuild":
    derived = Path(args[args.index("-derivedDataPath") + 1])
    log = derived / "calls"
    with log.open("a") as out:
        print("build", file=out)
    if "AgentPaceiOS" in args:
        product = derived / "Build/Products/Debug-iphonesimulator/AgentPaceiOS.app/Info.plist"
    else:
        product = derived / "Build/Products/Release/AgentPace Headless.app/Contents/MacOS/AgentPace Headless"
    product.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(__file__, product)
    product.chmod(0o755)
    hold("MOCK_BUILD_GATE")
    sys.exit(int(os.environ.get("MOCK_BUILD_RESULT", "0")))

if tool == "AgentPace Headless":
    hold("MOCK_RENDER_GATE")
    print("synthetic-surface")
elif tool.startswith("test-reset-"):
    print(os.environ["TMPDIR"])
elif tool == "getconf" and args == ["DARWIN_USER_TEMP_DIR"]:
    print(os.environ["MOCK_USER_TEMP"])
elif tool == "xcrun" and args[0] == "swiftc":
    modules = Path(args[args.index("-module-cache-path") + 1])
    modules.mkdir(exist_ok=True)
    with (modules / "calls").open("a") as out:
        print("compile", file=out)
    binary = Path(args[args.index("-o") + 1])
    shutil.copyfile(__file__, binary)
    binary.chmod(0o755)
    hold("MOCK_BUILD_GATE")
elif tool == "xcrun" and args[:3] == ["simctl", "list", "devices"]:
    print(json.dumps({"devices": {"fixture": [
        {"isAvailable": True, "name": "AgentPace Headless", "udid": "fixture-device"}
    ]}}))
elif tool == "xcrun" and args[:3] == ["simctl", "io", "fixture-device"]:
    output = Path(args[-1])
    if args[3] == "recordVideo":
        def finish(_number, _frame):
            output.write_text("finished")
            sys.exit(0)

        signal.signal(signal.SIGINT, finish)
        print("Recording started", file=sys.stderr, flush=True)
        time.sleep(8)
        sys.exit("recording was left running")
    output.touch()
elif tool == "xcrun" and args[:2] == ["simctl", "install"]:
    hold("MOCK_DEVICE_GATE")
elif tool == "xcrun" and args[:2] == ["simctl", "launch"]:
    sys.exit(int(os.environ.get("MOCK_LAUNCH_RESULT", "0")))
elif tool != "xcrun" or args[:2] not in (
    ["simctl", "boot"], ["simctl", "bootstatus"], ["simctl", "terminate"]
):
    sys.exit(f"unexpected synthetic tool call: {tool} {args}")
"""


class BuildFolders(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="agentpace-build-folders-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        mock_bin = self.root / "tools"
        mock_bin.mkdir()
        mock = mock_bin / "mock"
        mock.write_text(MOCK_TOOL)
        mock.chmod(0o755)
        for tool in ("xcodebuild", "xcrun", "getconf"):
            (mock_bin / tool).symlink_to(mock)
        (self.root / "tmp").mkdir()
        self.env = {
            **os.environ,
            "PATH": f"{mock_bin}:{os.environ['PATH']}",
            "TMPDIR": str(self.root / "tmp"),
            "MOCK_USER_TEMP": str(self.root / "tmp"),
        }
        self.worktree = self.fixture("review checkout")

    def fixture(self, name):
        repo = self.root / name
        scripts = repo / "Scripts"
        scripts.mkdir(parents=True)
        for script in ("build-lock.sh", "dev-headless.sh", "test-resets.sh"):
            shutil.copy2(SCRIPTS / script, scripts)
        for directory in ("App", "iOSApp", "Shared", "Widget", "iOSWidget",
                          "Resources", "Config", "AgentPace.xcodeproj"):
            (repo / directory).mkdir()
        return repo

    def command(self, *args, cwd=None):
        repo = cwd or self.worktree
        return [str(repo / "Scripts" / args[0]), *args[1:]]

    def run_helper(self, *args, cwd=None, expect=0, **env):
        result = subprocess.run(
            self.command(*args, cwd=cwd), cwd=cwd or self.worktree,
            env={**self.env, **env}, text=True, capture_output=True, timeout=10,
        )
        self.assertEqual(result.returncode, expect, result.stdout + result.stderr)
        return result

    def start_held(self, *args, gate_var, gate_name, cwd=None):
        gate = self.root / gate_name
        process = subprocess.Popen(
            self.command(*args, cwd=cwd), cwd=cwd or self.worktree,
            env={**self.env, gate_var: str(gate)}, start_new_session=True,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )

        def finish():
            gate.touch()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait(timeout=5)

        self.addCleanup(finish)
        deadline = time.monotonic() + 5
        while not gate.with_suffix(".started").exists():
            self.assertIsNone(process.poll(), "helper exited before its tool started")
            self.assertLess(time.monotonic(), deadline, "helper did not reach its tool")
            time.sleep(0.02)
        return process, gate

    def assert_busy(self, *args, cwd=None):
        result = self.run_helper(*args, cwd=cwd, expect=1)
        self.assertIn("Build folder is busy", result.stderr)

    def test_repeat_and_refresh(self):
        tree = self.worktree / "build"
        self.run_helper("dev-headless.sh", "surfaces")
        self.run_helper("dev-headless.sh", "surfaces")
        calls = tree / "headless/calls"
        self.assertEqual(calls.read_text().splitlines(), ["build"])
        stamp = tree / "headless/.build-ready"
        old = stamp.stat().st_mtime - 5
        os.utime(stamp, (old, old))
        self.run_helper("dev-headless.sh", "surfaces")
        self.assertEqual(calls.read_text().splitlines(), ["build", "build"])
        self.assertTrue((tree / "headless/logs/xcodebuild.log").is_file())
        self.run_helper("dev-headless.sh", "build", expect=1, MOCK_BUILD_RESULT="3")
        self.assertFalse(stamp.exists())
        self.run_helper("dev-headless.sh", "surfaces")
        self.assertEqual(calls.read_text().splitlines(), ["build"] * 4)

    def test_interruption_keeps_lock_until_writer_exits(self):
        process, gate = self.start_held(
            "dev-headless.sh", "build", gate_var="MOCK_BUILD_GATE", gate_name="build",
        )
        self.assert_busy("dev-headless.sh", "surfaces")
        self.run_helper("dev-headless.sh", "build-ios")
        baseline = self.fixture("baseline")
        self.run_helper("dev-headless.sh", "surfaces", cwd=baseline)
        process.kill()
        self.assertEqual(process.wait(timeout=5), -signal.SIGKILL)
        self.assert_busy("dev-headless.sh", "surfaces")
        gate.touch()
        deadline = time.monotonic() + 5
        while True:
            result = subprocess.run(
                self.command("dev-headless.sh", "surfaces"), env=self.env,
                text=True, capture_output=True, timeout=5,
            )
            if result.returncode == 0:
                break
            self.assertIn("Build folder is busy", result.stderr)
            self.assertLess(time.monotonic(), deadline)
            time.sleep(0.02)
        calls = self.worktree / "build/headless/calls"
        self.assertEqual(calls.read_text().splitlines(), ["build", "build"])

    def test_capture_blocks_rebuild(self):
        process, gate = self.start_held(
            "dev-headless.sh", "surfaces", gate_var="MOCK_RENDER_GATE", gate_name="render",
        )
        self.assert_busy("dev-headless.sh", "build")
        gate.touch()
        self.assertEqual(process.wait(timeout=5), 0)

    def test_simulator_capture_excludes_other_worktrees(self):
        process, gate = self.start_held(
            "dev-headless.sh", "ios-screenshot", "first.png",
            gate_var="MOCK_DEVICE_GATE", gate_name="simulator",
        )
        baseline = self.fixture("baseline")
        self.run_helper("dev-headless.sh", "build-ios", cwd=baseline)
        self.assert_busy("dev-headless.sh", "ios-screenshot", "second.png", cwd=baseline)
        gate.touch()
        self.assertEqual(process.wait(timeout=5), 0)
        self.assertTrue((self.worktree / "first.png").is_file())
        self.run_helper("dev-headless.sh", "ios-screenshot", "second.png", cwd=baseline)
        self.assertEqual((baseline / "build/headless-ios/calls").read_text(), "build\n")

    def test_video_stops_recording_when_launch_fails(self):
        self.run_helper("dev-headless.sh", "ios-video", "fixture.mp4",
                        expect=3, MOCK_LAUNCH_RESULT="3")
        self.assertEqual((self.worktree / "fixture.mp4").read_text(), "finished")
        self.run_helper("dev-headless.sh", "build-ios")

    def test_reset_tests_reuse_cache_and_isolate_fixtures(self):
        process, gate = self.start_held(
            "test-resets.sh", "evidence", gate_var="MOCK_BUILD_GATE", gate_name="swift",
        )
        self.assert_busy("test-resets.sh", "forecast")
        self.run_helper("dev-headless.sh", "surfaces")
        gate.touch()
        self.assertEqual(process.wait(timeout=5), 0)

        first = self.run_helper("test-resets.sh", "evidence").stdout.strip()
        second = self.run_helper("test-resets.sh", "forecast").stdout.strip()
        self.assertNotEqual(first, second)
        self.assertEqual(Path(first).parent, Path(self.env["TMPDIR"]))
        self.assertEqual(Path(second).parent, Path(self.env["TMPDIR"]))
        self.assertFalse(Path(first).exists())
        self.assertFalse(Path(second).exists())
        reset = self.worktree / "build/reset-tests"
        self.assertEqual((reset / "modules/calls").read_text().splitlines(), ["compile"] * 3)
        self.assertTrue((reset / "bin/test-reset-evidence").is_file())
        self.assertTrue((reset / "bin/test-reset-forecast").is_file())

    def test_rejects_symlinked_build_folder(self):
        other = self.root / "other"
        other.mkdir()
        (self.worktree / "build").symlink_to(other)
        result = self.run_helper("dev-headless.sh", "build", expect=1)
        self.assertIn("Refusing a symlinked build directory", result.stderr)
        self.assertEqual(list(other.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
