"""What the runner, the analysis and the tests share: the requests file, the turn's dates, the scratch calendar.

What it is for: the scratch calendar must be written the same way before every turn and the checks must read the
same dates the turn saw, so both live here once. Why no library: it is a JSON file and some date arithmetic.
"""

from __future__ import annotations

import datetime as dt
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
WEEKDAYS = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]


def requests(name: str = "requests.json") -> dict:
    return json.loads((HERE / name).read_text())


def minutes(hhmm: str) -> int:
    h, m = hhmm.split(":")
    return int(h) * 60 + int(m)


def next_weekday(day: dt.date, short: str) -> dt.date:
    """The first such weekday strictly after `day`."""
    ahead = (WEEKDAYS.index(short) - day.weekday() - 1) % 7 + 1
    return day + dt.timedelta(days=ahead)


def placeholder(name: str, day: dt.date) -> str:
    """{D}, {D+1}, {next:fri}: a date as YYYY-MM-DD, relative to the turn's day."""
    if name == "D":
        return day.isoformat()
    if name.startswith("D+"):
        return (day + dt.timedelta(days=int(name[2:]))).isoformat()
    if name.startswith("next:"):
        return next_weekday(day, name[5:]).isoformat()
    raise KeyError(name)


def fixture(day: dt.date, spec: dict | None = None) -> dict:
    """The scratch calendar in brindle-cal's file format (calendar.json), dated relative to `day`."""
    spec = spec or requests()["fixture"]
    events = []
    for e in spec["events"]:
        out = {"id": e["id"], "title": e["title"], "start": e["start"],
               "duration": minutes(e["end"]) - minutes(e["start"])}
        if "date" in e:
            out["date"] = placeholder(e["date"].strip("{}"), day)
        if "days" in e:
            out["days"] = e["days"]
        events.append(out)
    return {"next_id": spec["next_id"], "events": events}


def write_fixture(path: Path, day: dt.date) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(fixture(day), indent=1))
