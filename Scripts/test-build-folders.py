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
GIT_LOCAL_ENV_VARS = subprocess.check_output(
    ["git", "rev-parse", "--local-env-vars"], text=True,
).split()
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


def hold(name, announce_parent=False):
    gate = os.environ.get(name)
    if gate:
        gate = Path(gate)
        marker = gate.with_suffix(".started")
        if announce_parent:
            ready = gate.with_suffix(".ready")
            ready.write_text(str(os.getppid()))
            ready.replace(marker)
        else:
            marker.touch()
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

if tool == "xcrun" and args[0] == "simctl":
    for descriptor in (8, 9):
        os.fstat(descriptor)

if tool == "AgentPace Headless":
    hold("MOCK_RENDER_GATE")
    print("synthetic-surface")
elif tool.startswith("test-reset-"):
    print(os.environ["TMPDIR"])
    if "MOCK_LINK_BINARY" in os.environ:
        binary = Path(sys.argv[0])
        binary.unlink()
        binary.symlink_to(os.environ["MOCK_LINK_BINARY"])
elif tool.startswith("agentpace-onboarding-tests-"):
    configured_home = os.environ["CFFIXED_USER_HOME"]
    home = Path(configured_home).resolve()
    fixtures = Path(os.environ["TMPDIR"]).resolve()
    expected_home = str(home)
    if expected_home.startswith(("/private/var/", "/private/tmp/")):
        expected_home = expected_home.removeprefix("/private")
    if configured_home != expected_home:
        sys.exit("onboarding home is not a normalized path")
    if not home.is_dir() or home.parent != fixtures.parent or home == fixtures or any(home.iterdir()):
        sys.exit("onboarding home is not a fresh sibling of the fixtures folder")
    (home / "preferences").touch()
    print(f"{tool} {home}")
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
    devices = [] if "MOCK_CREATE_GATE" in os.environ else [
        {"isAvailable": True, "name": "AgentPace Headless", "udid": "fixture-device"}
    ]
    print(json.dumps({"devices": {"fixture": devices}}))
elif tool == "xcrun" and args[:3] == ["simctl", "list", "runtimes"]:
    print(json.dumps({"runtimes": [{"identifier": "fixture-runtime", "supportedDeviceTypes": [
        {"productFamily": "iPhone", "identifier": "fixture-type"}
    ]}]}))
elif tool == "xcrun" and args[:2] == ["simctl", "create"]:
    hold("MOCK_CREATE_GATE", announce_parent=True)
    print("fixture-device")
elif tool == "xcrun" and args[:3] == ["simctl", "io", "fixture-device"]:
    output = Path(args[-1])
    if args[3] == "recordVideo":
        if signal.getsignal(signal.SIGINT) == signal.SIG_IGN:
            sys.exit("recorder inherited ignored SIGINT")
        behavior = os.environ.get("MOCK_RECORD_BEHAVIOR", "success")

        def finish(_number, _frame):
            if behavior != "missing":
                output.write_text("finished")
            sys.exit(7 if behavior == "failure" else 0)

        signal.signal(signal.SIGINT, signal.SIG_IGN if behavior == "hang" else finish)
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
            # Scratch checkouts can live under the real repository when TMPDIR is local.
            "GIT_CEILING_DIRECTORIES": str(self.root.resolve()),
        }
        for name in GIT_LOCAL_ENV_VARS:
            self.env.pop(name, None)
        self.env.pop("XCODE_XCCONFIG_FILE", None)
        self.worktree = self.fixture("review checkout")

    def fixture(self, name):
        repo = self.root / name
        scripts = repo / "Scripts"
        scripts.mkdir(parents=True)
        for script in ("build-lock.sh", "dev-headless.sh", "record-ios-video.py",
                       "release_version.py", "test-resets.sh"):
            shutil.copy2(SCRIPTS / script, scripts)
        for directory in ("App", "iOSApp", "Shared", "Widget", "iOSWidget",
                          "Resources", "Config", "AgentPace.xcodeproj"):
            (repo / directory).mkdir()
        return repo

    def command(self, *args, cwd=None):
        repo = cwd or self.worktree
        return [str(repo / "Scripts" / args[0]), *args[1:]]

    def run_helper(self, *args, cwd=None, expect=0, ignore_interrupt=False, **env):
        def ignore_sigint():
            signal.signal(signal.SIGINT, signal.SIG_IGN)

        result = subprocess.run(
            self.command(*args, cwd=cwd), cwd=cwd or self.worktree,
            env={**self.env, **env}, text=True, capture_output=True, timeout=10,
            preexec_fn=ignore_sigint if ignore_interrupt else None,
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

    def test_relative_helpers_ignore_cdpath(self):
        shadow = self.fixture("shadow checkout")
        for scenario, cdpath in (("dot", "."), ("shadow", str(shadow))):
            for script, action, call_log in (
                ("dev-headless.sh", "surfaces", "headless/calls"),
                ("test-resets.sh", "evidence", "reset-tests/modules/calls"),
            ):
                with self.subTest(script=script, scenario=scenario):
                    checkout = self.fixture(f"{scenario} {script}")
                    result = subprocess.run(
                        [f"Scripts/{script}", action], cwd=checkout,
                        env={**self.env, "CDPATH": cdpath}, text=True,
                        capture_output=True, timeout=10,
                    )
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    self.assertFalse((shadow / "build").exists(), "helper built in the shadow checkout")
                    lines = result.stdout.splitlines()
                    if script == "dev-headless.sh":
                        self.assertEqual(len(lines), 3, result.stdout)
                        self.assertTrue(lines[0].startswith("Building AgentPace "), result.stdout)
                        self.assertTrue(lines[1].startswith("Built "), result.stdout)
                        self.assertEqual(lines[2], "synthetic-surface")
                        expected_call = "build\n"
                    else:
                        self.assertEqual(len(lines), 1, result.stdout)
                        fixtures = Path(lines[0])
                        self.assertEqual(fixtures.name, "fixtures")
                        self.assertEqual(fixtures.parent.parent, Path(self.env["TMPDIR"]))
                        expected_call = "compile\n"
                    self.assertEqual((checkout / "build" / call_log).read_text(), expected_call)

    def test_verifier_rejects_mixed_modes_and_unmarked_apps(self):
        for command in ("verify", "verify-installed"):
            result = self.run_helper("dev-headless.sh", command, "--sync-once", expect=1)
            self.assertIn("verification takes no arguments", result.stderr)

        # Redirect only the disposable script copy. Never probe the real installation.
        script = self.worktree / "Scripts/dev-headless.sh"
        app = self.worktree / "Old.app"
        binary = app / "Contents/MacOS/AgentPace"
        binary.parent.mkdir(parents=True)
        binary.write_text("#!/bin/sh\ntouch unexpected-launch\n")
        binary.chmod(0o755)
        (app / "Contents/Info.plist").write_text('<plist version="1.0"><dict/></plist>')
        original = script.read_text()
        self.assertIn('local installed="/Applications/AgentPace.app"', original)
        script.write_text(original.replace("/Applications/AgentPace.app", str(app)))
        result = self.run_helper("dev-headless.sh", "verify-installed", expect=1)
        self.assertIn("lacks safe offscreen verification support", result.stderr)
        self.assertFalse((self.worktree / "unexpected-launch").exists())

    def test_repeat_and_refresh(self):
        tree = self.worktree / "build"
        source = self.worktree / "App/Example.swift"
        source.write_text("let value = 1\n")
        self.run_helper("dev-headless.sh", "surfaces")
        self.run_helper("dev-headless.sh", "surfaces")
        calls = tree / "headless/calls"
        self.assertEqual(calls.read_text().splitlines(), ["build"])
        stamp = tree / "headless/.build-ready"
        old = source.stat()
        source.write_text("let value = 2\n")
        os.utime(source, ns=(old.st_atime_ns, old.st_mtime_ns))
        self.run_helper("dev-headless.sh", "surfaces")
        self.assertEqual(calls.read_text().splitlines(), ["build", "build"])
        self.assertTrue((tree / "headless/logs/xcodebuild.log").is_file())
        self.run_helper("dev-headless.sh", "build", expect=1, MOCK_BUILD_RESULT="3")
        self.assertFalse(stamp.exists())
        self.run_helper("dev-headless.sh", "surfaces")
        self.assertEqual(calls.read_text().splitlines(), ["build"] * 4)

    def test_build_records_inputs_before_compilation(self):
        process, gate = self.start_held(
            "dev-headless.sh", "build", gate_var="MOCK_BUILD_GATE", gate_name="build",
        )
        (self.worktree / "App/Late.swift").write_text("let late = true\n")
        gate.touch()
        self.assertEqual(process.wait(timeout=5), 0)
        self.run_helper("dev-headless.sh", "surfaces")
        self.assertEqual((self.worktree / "build/headless/calls").read_text(), "build\nbuild\n")

    def test_mac_version_change_rebuilds(self):
        (self.worktree / ".gitignore").write_text("build/\n")
        (self.worktree / "AgentPace.xcodeproj/project.pbxproj").write_text(
            "MARKETING_VERSION = 1.2.3;\n"
        )
        commands = (
            ["init", "-q"],
            ["add", "."],
            ["-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
             "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", "commit", "-qm", "base"],
        )
        for args in commands:
            subprocess.run(["git", *args], cwd=self.worktree, check=True, env=self.env)
        self.run_helper("dev-headless.sh", "surfaces")
        subprocess.run(["git", "tag", "v2.0.0"], cwd=self.worktree, check=True, env=self.env)
        self.run_helper("dev-headless.sh", "surfaces")
        self.assertEqual((self.worktree / "build/headless/calls").read_text(), "build\nbuild\n")

    def test_external_config_builds_do_not_reuse_or_publish_stamps(self):
        override = self.root / "external.xcconfig"
        for folder, args in (
            ("headless", ("surfaces",)),
            ("headless-ios", ("ios-screenshot", "fixture.png")),
        ):
            with self.subTest(platform=folder):
                build_dir = self.worktree / "build" / folder
                stamp = build_dir / ".build-ready"
                self.run_helper("dev-headless.sh", *args)
                self.assertTrue(stamp.is_file())
                for value in (1, 2):
                    override.write_text(f"EXAMPLE_SETTING = {value}\n")
                    self.run_helper("dev-headless.sh", *args, XCODE_XCCONFIG_FILE=str(override))
                    self.assertFalse(stamp.exists())
                    self.assertFalse((build_dir / ".build-started").exists())
                self.run_helper("dev-headless.sh", *args)
                self.assertTrue(stamp.is_file())
                self.assertEqual((build_dir / "calls").read_text(), "build\n" * 4)

    def test_local_config_builds_bypass_stamps_for_files_and_symlinks(self):
        config = self.worktree / "Config/Local.xcconfig"
        for folder, args in (
            ("headless", ("surfaces",)),
            ("headless-ios", ("ios-screenshot", "fixture.png")),
        ):
            with self.subTest(platform=folder):
                build_dir = self.worktree / "build" / folder
                stamp = build_dir / ".build-ready"
                self.run_helper("dev-headless.sh", *args)
                self.assertTrue(stamp.is_file())
                config.write_text("EXAMPLE_SETTING = 1\n")
                self.run_helper("dev-headless.sh", *args)
                self.assertFalse(stamp.exists())
                config.unlink()
                config.symlink_to(self.root / "missing.xcconfig")
                self.run_helper("dev-headless.sh", *args)
                self.assertFalse(stamp.exists())
                self.assertFalse((build_dir / ".build-started").exists())
                self.assertEqual((build_dir / "calls").read_text(), "build\n" * 3)
                config.unlink()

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

    def test_simulator_create_keeps_both_locks_after_supervisor_dies(self):
        process, gate = self.start_held(
            "dev-headless.sh", "ios-screenshot", "first.png",
            gate_var="MOCK_CREATE_GATE", gate_name="create",
        )
        supervisor = int(gate.with_suffix(".started").read_text())
        os.kill(supervisor, signal.SIGKILL)
        self.assertNotEqual(process.wait(timeout=5), 0)
        self.assert_busy("dev-headless.sh", "build-ios")
        baseline = self.fixture("baseline")
        self.assert_busy("dev-headless.sh", "ios-screenshot", "second.png", cwd=baseline)
        gate.touch()
        deadline = time.monotonic() + 5
        while True:
            result = subprocess.run(
                self.command("dev-headless.sh", "ios-screenshot", "second.png", cwd=baseline),
                env=self.env, text=True, capture_output=True, timeout=5,
            )
            if result.returncode == 0:
                break
            self.assertIn("Build folder is busy", result.stderr)
            self.assertLess(time.monotonic(), deadline)
            time.sleep(0.02)
        self.assertTrue((baseline / "second.png").is_file())

    def test_video_stops_recording_when_launch_fails(self):
        self.run_helper("dev-headless.sh", "ios-video", "fixture.mp4",
                        expect=3, MOCK_LAUNCH_RESULT="3")
        self.assertFalse((self.worktree / "fixture.mp4").exists())
        self.run_helper("dev-headless.sh", "build-ios")

    def test_video_resets_interrupt_and_publishes_success(self):
        self.run_helper("dev-headless.sh", "ios-video", "fixture.mp4", "--seconds", "0.01",
                        ignore_interrupt=True)
        self.assertEqual((self.worktree / "fixture.mp4").read_text(), "finished")

    def test_video_rejects_missing_failed_or_stuck_recording(self):
        output = self.worktree / "fixture.mp4"
        output.write_text("previous")
        for behavior, detail in (("missing", "produced no video"),
                                 ("failure", "failed (7)"),
                                 ("hang", "did not stop after SIGINT")):
            with self.subTest(behavior=behavior):
                result = self.run_helper(
                    "dev-headless.sh", "ios-video", output.name, "--seconds", "0.01",
                    expect=1, MOCK_RECORD_BEHAVIOR=behavior,
                )
                self.assertIn(detail, result.stderr)
                self.assertNotIn("Saved headless Simulator video", result.stdout)
                self.assertEqual(output.read_text(), "previous")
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
        self.assertEqual(Path(first).parent.parent, Path(self.env["TMPDIR"]))
        self.assertEqual(Path(second).parent.parent, Path(self.env["TMPDIR"]))
        self.assertFalse(Path(first).exists())
        self.assertFalse(Path(second).exists())
        reset = self.worktree / "build/reset-tests"
        self.assertEqual((reset / "modules/calls").read_text().splitlines(), ["compile"] * 3)
        self.assertFalse((reset / "bin").exists())
        self.assertFalse(Path(first).parent.exists())
        self.assertFalse(Path(second).parent.exists())

    def test_rejects_symlinked_build_folder(self):
        other = self.root / "other"
        other.mkdir()
        (self.worktree / "build").symlink_to(other)
        result = self.run_helper("dev-headless.sh", "build", expect=1)
        self.assertIn("Refusing a symlinked build directory", result.stderr)
        self.assertEqual(list(other.iterdir()), [])

    def test_reset_tests_include_widget_and_onboarding_with_fresh_homes(self):
        run = self.run_helper("test-resets.sh", TMPDIR=f"{self.env['TMPDIR']}/").stdout.splitlines()
        self.assertEqual(len(run), 6)
        self.assertTrue(run[-1].startswith("agentpace-onboarding-tests-"))
        widget = self.run_helper("test-resets.sh", "widget").stdout.splitlines()
        self.assertEqual(len(widget), 1)
        self.assertEqual(Path(widget[0]).name, "fixtures")
        repeated = self.run_helper("test-resets.sh", "onboarding", "onboarding").stdout.splitlines()
        self.assertEqual(len(repeated), 2)
        names, homes = zip(*(line.split(" ", 1) for line in repeated))
        self.assertNotEqual(*names)
        self.assertNotEqual(*homes)
        for home in homes:
            self.assertFalse(Path(home).exists())

    def test_reset_tests_refuse_to_write_through_binary_symlink(self):
        target = self.root / "other-binary"
        target.write_text("original")
        result = self.run_helper("test-resets.sh", "evidence", "evidence", expect=1,
                                 MOCK_LINK_BINARY=str(target))
        self.assertIn("Refusing a symlinked test binary", result.stderr)
        self.assertEqual(target.read_text(), "original")


if __name__ == "__main__":
    unittest.main()
