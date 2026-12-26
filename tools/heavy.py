#!/usr/bin/env python3
"""Run one heavy command at a time on this computer.

    python3 tools/heavy.py xcodebuild test -project apple/Council.xcodeproj ...
    python3 tools/heavy.py flutter build apk --debug
    python3 tools/heavy.py .venv/bin/python tools/build_embeddings.py --write

Several agents often work on one computer, each in its own worktree, and none
can see what the others have started. Two Xcode builds, a test suite and an
emulator at once don't finish sooner than one after another: they finish later,
and tests that wait on the clock fail for no fault of the code. A command run
through this waits its turn, whichever worktree or agent it comes from.

The turn is a lock on a file in the home folder. The system frees it when this
process ends, however it ends, so nothing is left to clean up. A command inside
another that already has the turn runs straight away.

    --wait MINUTES   give up after this long, with status 75 (default: 120)

Stdlib only.
"""

import argparse
import os
import shlex
import signal
import subprocess
import sys
import time
from pathlib import Path

LOCK_PATH = Path(os.environ.get("COUNCIL_HEAVY_LOCK") or
                 Path.home() / ".cache" / "council" / "heavy.lock")
INSIDE = "COUNCIL_HEAVY_INSIDE"
GAVE_UP = 75  # EX_TEMPFAIL: nothing is wrong, try later

if os.name == "nt":
    import msvcrt

    def take(handle):
        # A byte past anything written, so the note stays readable by others.
        handle.seek(1 << 20)
        msvcrt.locking(handle.fileno(), msvcrt.LK_NBLCK, 1)
else:
    import fcntl

    def take(handle):
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)


def wait_for_turn(handle, minutes):
    """True once the turn is ours, False if it didn't come in time."""
    started = time.monotonic()
    told = None
    while True:
        try:
            take(handle)
            return True
        except OSError:
            pass
        handle.seek(0)
        holder = handle.read(500).strip() or "another command"
        if holder != told:
            print(f"heavy.py: waiting for {holder}", file=sys.stderr, flush=True)
            told = holder
        if time.monotonic() - started >= minutes * 60:
            return False
        time.sleep(1)


def run(command):
    # The lock's file isn't passed on, so a daemon the command leaves behind
    # (Gradle's, say) doesn't keep the turn.
    child = subprocess.Popen(command, env=dict(os.environ, **{INSIDE: "1"}))
    # Whoever stops this means the command. Ctrl-C reaches both by itself.
    signal.signal(signal.SIGTERM, lambda *_: child.terminate())
    while True:
        try:
            status = child.wait()
            return status if status >= 0 else 128 - status
        except KeyboardInterrupt:
            continue


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--wait", type=float, default=120, metavar="MINUTES")
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        parser.error("no command given")
    if os.environ.get(INSIDE):
        return run(command)

    LOCK_PATH.parent.mkdir(parents=True, exist_ok=True)
    with open(LOCK_PATH, "a+", encoding="utf-8") as handle:
        if not wait_for_turn(handle, args.wait):
            print("heavy.py: gave up waiting, and ran nothing", file=sys.stderr)
            return GAVE_UP
        handle.seek(0)
        handle.truncate()
        handle.write(f"{shlex.join(command)[:300]} "
                     f"(in {Path.cwd()}, since {time.strftime('%H:%M')})\n")
        handle.flush()
        return run(command)


if __name__ == "__main__":
    sys.exit(main())
