"""Record a headless Simulator session and publish only completed output."""

import math
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time


def reset_interrupt():
    # A caller launched in the background can pass SIG_IGN through exec.
    signal.signal(signal.SIGINT, signal.SIG_DFL)


def abort(signum, _frame):
    raise SystemExit(128 + signum)


def wait_until_recording(recorder, log_path):
    deadline = time.monotonic() + 5
    with log_path.open("rb") as log:
        while time.monotonic() < deadline:
            if recorder.poll() is not None:
                raise RuntimeError(f"Simulator recorder exited early ({recorder.returncode})")
            log.seek(0)
            if b"Recording started" in log.read():
                return
            time.sleep(0.1)
    raise RuntimeError("Simulator recorder did not start")


def stop_recording(recorder):
    if recorder.poll() is not None:
        raise RuntimeError(f"Simulator recorder exited early ({recorder.returncode})")
    recorder.send_signal(signal.SIGINT)
    try:
        status = recorder.wait(timeout=3)
    except subprocess.TimeoutExpired:
        recorder.kill()
        recorder.wait(timeout=2)
        raise RuntimeError("Simulator recorder did not stop after SIGINT") from None
    if status != 0:
        raise RuntimeError(f"Simulator recorder failed ({status})")


def record(udid, bundle_id, seconds, output, log_path):
    for signum in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
        signal.signal(signum, abort)
    with tempfile.TemporaryDirectory(prefix=".agentpace-recording-", dir=output.parent) as directory:
        staged = Path(directory) / "recording.mp4"
        with log_path.open("wb") as log:
            # Keep the inherited build and device locks if the parent is killed.
            recorder = subprocess.Popen(
                ["xcrun", "simctl", "io", udid, "recordVideo", "--codec=h264",
                 "--mask=ignored", "--force", str(staged)],
                stderr=log, pass_fds=(8, 9), preexec_fn=reset_interrupt,
            )
        try:
            wait_until_recording(recorder, log_path)
            subprocess.run(
                ["xcrun", "simctl", "launch", udid, bundle_id],
                stdout=subprocess.DEVNULL, check=True, pass_fds=(8, 9),
            )
            time.sleep(seconds)
        finally:
            if sys.exc_info()[0] is None or recorder.poll() is None:
                stop_recording(recorder)
        if not staged.is_file() or staged.stat().st_size == 0:
            raise RuntimeError("Simulator recorder produced no video")
        staged.replace(output)


if __name__ == "__main__":
    udid, bundle_id, duration, output_path, log_path = sys.argv[1:]
    try:
        seconds = float(duration)
        if not math.isfinite(seconds) or seconds <= 0:
            raise ValueError("--seconds must be a positive finite number")
        record(udid, bundle_id, seconds, Path(output_path), Path(log_path))
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode if error.returncode > 0 else 1)
    except (OSError, ValueError, RuntimeError, subprocess.TimeoutExpired) as error:
        sys.exit(f"dev-headless: {error}. See {log_path}")
