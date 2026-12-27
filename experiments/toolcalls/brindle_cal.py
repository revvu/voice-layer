#!/usr/bin/env python3
"""Runs the real brindle-cal on a scratch calendar, never the real one.

What it is for: the tool-call runs give the model Brindle's real calendar command, so a turn reads and changes a
calendar exactly as it would for the author; this wrapper keeps every run on the scratch file the runner resets before
each turn. Why no library: it only checks two environment variables and execs, which nothing needs a library for.
Frozen by test_wrappers.py.

BRINDLE_STORE must name the scratch calendar file and BRINDLE_CAL an adapter for the calendar command that reads and
writes only that file. The unpublished command reads a variable of its own name, so run directly it would ignore
BRINDLE_STORE and open the real calendar: a program that never mentions BRINDLE_STORE is refused unrun. With either
variable missing, or a store in an app's own data folder, it also prints a refusal in brindle-cal's error shape and
exits 1.
"""

import json
import os
import sys
from pathlib import Path

# Where apps keep their real data. The runs' own scratch files may sit under it when the repository does.
APP_DATA = Path.home() / "Library/Application Support"
HERE = Path(__file__).resolve().parent


def refuse(message: str) -> None:
    print(json.dumps({"ok": False, "error": message}))
    sys.exit(1)


def main() -> None:
    store = os.environ.get("BRINDLE_STORE", "")
    cal = os.environ.get("BRINDLE_CAL", "")
    if not store:
        refuse("wrapper: BRINDLE_STORE is not set; refusing to touch the real calendar")
    path = Path(store).expanduser().resolve()
    if path.is_relative_to(APP_DATA.resolve()) and not path.is_relative_to(HERE):
        refuse("wrapper: BRINDLE_STORE is in an app's own data folder; refusing")
    try:
        adapter = os.path.isfile(cal) and os.access(cal, os.X_OK) and b"BRINDLE_STORE" in Path(cal).read_bytes()
    except OSError:
        adapter = False
    if not adapter:
        refuse("wrapper: BRINDLE_CAL does not name an adapter that takes BRINDLE_STORE; refusing")
    os.execv(cal, [cal, *sys.argv[1:]])


if __name__ == "__main__":
    main()
