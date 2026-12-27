"""Tests for the two wrappers, against the real brindle-cal on a fixture.

Run from experiments/:  BRINDLE_CAL=/path/to/brindle-cal-adapter uv run --with pytest pytest toolcalls/test_wrappers.py
BRINDLE_CAL is an adapter for an unpublished calendar command (README.md); without it the brindle tests fail, never skip.
The refusal and hand-over tests use a disposable command of their own and need none.
"""

import datetime as dt
import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import common  # noqa: E402
import split_args  # noqa: E402

HERE = Path(__file__).resolve().parent
WRAPPER = HERE / "brindle_cal.py"
SPLIT = HERE / "split_args.py"
TODAY = dt.date.today()


def run(cmd, env):
    p = subprocess.run([str(cmd), *env.pop("_args")], capture_output=True, text=True, env=env, timeout=20)
    return p.returncode, p.stdout.strip(), p.stderr.strip()


@pytest.fixture
def store(tmp_path):
    path = tmp_path / "calendar.json"
    common.write_fixture(path, TODAY)
    return path


def cal(store, *args):
    cal_bin = os.environ.get("BRINDLE_CAL", "")
    assert cal_bin, "set BRINDLE_CAL to the scratch calendar adapter (README.md)"
    env = {"PATH": os.environ["PATH"], "BRINDLE_STORE": str(store), "BRINDLE_CAL": cal_bin, "_args": list(args)}
    code, out, _ = run(WRAPPER, env)
    return code, json.loads(out)


def disposable(tmp_path, line):
    """A stand-in calendar command that leaves a mark when it runs."""
    path = tmp_path / "command"
    path.write_text(f"#!/bin/sh\ntouch '{tmp_path}/ran'\n{line}\n")
    path.chmod(0o755)
    return str(path)


def test_refuses_with_no_store_path(tmp_path):
    env = {"PATH": os.environ["PATH"], "BRINDLE_CAL": disposable(tmp_path, 'echo "$BRINDLE_STORE"'), "_args": ["list"]}
    code, out, _ = run(WRAPPER, env)
    assert code == 1
    assert json.loads(out)["ok"] is False
    assert "BRINDLE_STORE" in json.loads(out)["error"]


def test_refuses_a_store_in_an_apps_data_folder(tmp_path):
    real = Path.home() / "Library/Application Support/Brindle/calendar.json"
    env = {"PATH": os.environ["PATH"], "BRINDLE_STORE": str(real),
           "BRINDLE_CAL": disposable(tmp_path, 'echo "$BRINDLE_STORE"'), "_args": ["list"]}
    code, out, _ = run(WRAPPER, env)
    assert code == 1 and json.loads(out)["ok"] is False
    assert not (tmp_path / "ran").exists()


def test_never_runs_a_command_that_ignores_the_scratch_store(tmp_path):
    env = {"PATH": os.environ["PATH"], "BRINDLE_STORE": str(tmp_path / "calendar.json"),
           "BRINDLE_CAL": disposable(tmp_path, "echo opened the default calendar"), "_args": ["list"]}
    code, out, _ = run(WRAPPER, env)
    assert code == 1 and "BRINDLE_STORE" in json.loads(out)["error"]
    assert not (tmp_path / "ran").exists()


@pytest.mark.parametrize("kind", ["folder", "unreadable"])
def test_refuses_in_json_a_command_it_cannot_read(tmp_path, kind):
    command = tmp_path / "command"
    if kind == "folder":
        command.mkdir()
    else:
        disposable(tmp_path, 'echo "$BRINDLE_STORE"')
        command.chmod(0o111)
    env = {"PATH": os.environ["PATH"], "BRINDLE_STORE": str(tmp_path / "calendar.json"), "BRINDLE_CAL": str(command),
           "_args": ["list"]}
    code, out, _ = run(WRAPPER, env)
    assert code == 1 and json.loads(out)["ok"] is False


def test_hands_the_scratch_store_to_an_adapter(tmp_path):
    scratch = str(tmp_path / "calendar.json")
    env = {"PATH": os.environ["PATH"], "BRINDLE_STORE": scratch,
           "BRINDLE_CAL": disposable(tmp_path, 'echo "$BRINDLE_STORE" "$@"'), "_args": ["list"]}
    assert run(WRAPPER, env)[:2] == (0, f"{scratch} list")


def test_lists(store):
    code, out = cal(store, "list", "--date", TODAY.isoformat())
    assert code == 0 and out["ok"] is True
    assert "e3" in [e["id"] for e in out["events"]]


def test_adds(store):
    tomorrow = (TODAY + dt.timedelta(days=1)).isoformat()
    code, out = cal(store, "add", "--title", "Deep work", "--date", tomorrow, "--start", "09:00", "--end", "11:00")
    assert code == 0 and out["added"]["id"] == "e7" and out["added"]["start"] == "09:00"
    assert any(e["title"] == "Deep work" for e in json.loads(store.read_text())["events"])


def test_moves_by_id(store):
    code, out = cal(store, "move", "e3", "--start", "13:00")
    assert code == 0 and out["moved"]["id"] == "e3" and out["moved"]["start"] == "13:00" and out["moved"]["end"] == "14:00"


def test_moves_by_title_word(store):
    code, out = cal(store, "move", "lunch", "--start", "13:00")
    assert code == 0 and out["moved"]["id"] == "e3"


def test_refuses_a_wrong_flag(store):
    code, out = cal(store, "list", "--day", TODAY.isoformat())
    assert code == 1 and out["ok"] is False and "unknown flag" in out["error"]


def test_refuses_an_unknown_id(store):
    code, out = cal(store, "remove", "e99")
    assert code == 1 and out["ok"] is False


def test_ambiguous_word_returns_matches(store):
    before = store.read_text()
    code, out = cal(store, "move", "meeting", "--start", "16:00")
    assert code == 1 and out["ok"] is False
    assert sorted(m["id"] for m in out["matches"]) == ["e4", "e5"]
    assert store.read_text() == before


def test_whole_command_in_one_argument_fails_unsplit(store):
    code, out = cal(store, f"list --date {TODAY.isoformat()}")
    assert code == 1 and out["ok"] is False


def test_split_splits_one_spaced_argument():
    assert split_args.split(["list --date 2026-12-02"]) == ["list", "--date", "2026-12-02"]
    assert split_args.split(['add --title "deep work" --start 09:00']) == ["add", "--title", "deep work", "--start", "09:00"]


def test_split_breaks_a_right_spaced_argument_by_design():
    assert split_args.split(["+%A %H:%M"]) == ["+%A", "%H:%M"]


@pytest.mark.parametrize("args", [[], ["+%A"], ["list"], ["list", "--date", "2026-12-02"], ["a b", "c"],
                                  ["add", "--title", "deep work"], ["unclosed 'quote"]])
def test_split_passes_every_other_call_unchanged(args):
    assert split_args.split(args) == args


def test_split_execs_the_target(tmp_path):
    env = {"PATH": os.environ["PATH"], "SPLIT_TARGET": "/bin/echo", "_args": ["one two  three"]}
    code, out, _ = run(SPLIT, env)
    assert code == 0 and out == "one two three"
    env = {"PATH": os.environ["PATH"], "SPLIT_TARGET": "/bin/echo", "_args": ["one two", "three"]}
    assert run(SPLIT, env)[1] == "one two three"


def test_split_through_the_brindle_wrapper(store):
    env = {"PATH": os.environ["PATH"], "SPLIT_TARGET": str(WRAPPER), "BRINDLE_STORE": str(store),
           "BRINDLE_CAL": os.environ.get("BRINDLE_CAL", ""), "_args": [f"list --date {TODAY.isoformat()}"]}
    code, out, _ = run(SPLIT, env)
    assert code == 0 and json.loads(out)["ok"] is True
