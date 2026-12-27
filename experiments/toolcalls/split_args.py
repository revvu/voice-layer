#!/usr/bin/env python3
"""Arm C: splits a single spaced argument the way a shell would, then runs the real command.

What it is for: measuring whether splitting in the runner would fix the commonest wrong call, the whole command as
one argument (["list --date 2026-12-02"]), and which right calls it breaks (date's "+%A %H:%M"). Why no library:
Python's own shlex.split is the splitting; the rest is an exec. Frozen by test_wrappers.py.

SPLIT_TARGET names the real command. Given exactly one argument that contains a space, it runs the target with
shlex.split of it; any other call passes to the target unchanged. A split it cannot do (an unclosed quote) passes
the argument unchanged.
"""

import os
import shlex
import sys


def split(args: list[str]) -> list[str]:
    if len(args) == 1 and " " in args[0]:
        try:
            return shlex.split(args[0])
        except ValueError:
            return args
    return args


def main() -> None:
    target = os.environ.get("SPLIT_TARGET", "")
    if not target or not os.access(target, os.X_OK):
        print("split wrapper: SPLIT_TARGET does not name an executable", file=sys.stderr)
        sys.exit(2)
    os.execv(target, [target, *split(sys.argv[1:])])


if __name__ == "__main__":
    main()
