#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Record one first attempt in a disposable simulator; never retry XCTest."""
import signal
import subprocess
import sys


def run(device, output, command):
    with subprocess.Popen(["xcrun", "simctl", "io", device, "recordVideo", output]) as recorder:
        try:
            result = subprocess.run(command, timeout=15 * 60)
        finally:
            exited_early = recorder.poll() is not None
            if not exited_early:
                recorder.send_signal(signal.SIGINT)
            try:
                recorder.wait(timeout=30)
            except subprocess.TimeoutExpired:
                recorder.kill()
                recorder.wait()
                raise
    # The independent AVFoundation check verifies duration and video track.
    if exited_early or recorder.returncode not in (0, -signal.SIGINT, 130):
        print("Recording did not complete", file=sys.stderr)
        return result.returncode or 1
    return result.returncode


if __name__ == "__main__":
    raise SystemExit(run(sys.argv[1], sys.argv[2], sys.argv[3:]))
