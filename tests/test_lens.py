"""The lens summary the compactlab-lens mod reads: small, per group, impact numbers equal to the result's."""

import json

import pytest

from compactlab.cli import main
from compactlab.lens import summarize
from test_cli import sim


def test_summary_matches_result_and_stays_small(tmp_path, claude_root, codex_root):
    res = json.loads(sim(tmp_path, claude_root, codex_root).read_text())
    lens = summarize(res)
    assert lens["schema"] == 1 and len(lens["groups"]) == len(res["groups"])
    for g, lg in zip(res["groups"], lens["groups"], strict=True):
        assert lg["default_threshold"] == g["default"]["threshold"]
        for n in ("cost", "balanced", "time"):
            im = g["comparison"][n]["vs_default"]["impact"]
            assert lg["profiles"][n]["threshold"] == g["profiles"][n]["threshold"]
            assert lg["profiles"][n]["vs_default"]["usd_per_day"] == im["usd"]["per_day"]
            assert lg["profiles"][n]["vs_default"]["wait_min_per_day"] == im["wait_minutes"]["per_day"]
            c = g["comparison"][n]["vs_default"]
            if g["default"]["combined_cost"]:
                assert lg["profiles"][n]["vs_default"]["cost_pct"] == c["d_cost_pct"]  # the engine's own percent
    text = json.dumps(lens)
    assert len(text) < 64_000
    assert not any(s["id"] in text for s in res["sessions"])  # no session ids


def test_simulate_writes_lens_file(tmp_path, claude_root, codex_root):
    out, lens = tmp_path / "r.json", tmp_path / "lens.json"
    args = ["simulate", "--claude-root", str(claude_root), "--codex-root", str(codex_root), "--since-days", "0",
            "--grid", "100k:600k:50k", "--out", str(out), "--lens-out", str(lens)]  # fmt: skip
    assert main(args) == 0
    assert json.loads(lens.read_text())["groups"]
    assert main([*args[:-2], "--lens-out", ""]) == 0  # '' skips it


def test_lens_percents_match_the_engine_and_guard_a_zero_reference():
    from compactlab.lens import _pct

    c = {"d_cost": -12.0, "d_cost_pct": -0.61, "d_time_s": 30.0, "d_time_pct": 0.004}
    assert _pct(c, "d_cost") == -0.61 and _pct(c, "d_time_s", "d_time_pct") == 0.004
    assert _pct({"d_cost": 5.0, "d_cost_pct": 0.0}, "d_cost") is None  # nonzero change over a zero reference
    assert _pct({"d_cost": 0.0, "d_cost_pct": 0.0}, "d_cost") == 0.0
    assert _pct({}, "d_cost") is None and _pct(None, "d_cost") is None


def test_daily_series_adds_up_to_the_setting_in_force(tmp_path, claude_root, codex_root):
    settings = tmp_path / "settings.json"
    settings.write_text(json.dumps({"modelSettings": {"claude-opus-5-5": {"autoCompactWindow": 300_000}}}))
    out = tmp_path / "r.json"
    args = ["simulate", "--claude-root", str(claude_root), "--codex-root", str(codex_root), "--since-days", "0",
            "--grid", "100k:600k:50k", "--claude-settings", str(settings),
            "--out", str(out), "--lens-out", ""]  # fmt: skip
    assert main(args) == 0
    res = json.loads(out.read_text())
    lens = summarize(res)
    set_ = [(g, lg) for g, lg in zip(res["groups"], lens["groups"], strict=True) if g.get("current")]
    assert set_, "the settings file should put a threshold in force"
    for g, lg in zip(res["groups"], lens["groups"], strict=True):
        days = lg["daily"]
        assert days and [d["date"] for d in days] == sorted(d["date"] for d in days)
        # every logged threshold and idle compaction lands on exactly one date
        assert sum(d["observed"] for d in days) == g["observed_compactions"]
        assert sum(d["observed_idle"] for d in days) == g["observed_idle_compactions"]
        cur, ref = g.get("current") or g["default"], g["default"]
        # the replayed difference is spread over dates, never lost or invented
        assert sum(d["usd"] for d in days) == pytest.approx(cur["combined_cost"] - ref["combined_cost"], abs=1e-3)
        auto = {k: p["compactions"] - p["manual_compactions"] for k, p in (("cur", cur), ("ref", ref))}
        assert sum(d["compactions"] for d in days) == pytest.approx(auto["cur"], abs=0.05)
        assert sum(d["ref_compactions"] for d in days) == pytest.approx(auto["ref"], abs=0.05)
        if g.get("current"):
            im = g["current_vs_default"]["impact"]
            assert lg["current_vs_default"]["usd_per_day"] == im["usd"]["per_day"]
            assert im["usd"]["per_day"] == pytest.approx((cur["combined_cost"] - ref["combined_cost"]) / g["days"])
        else:  # the default is in force: nothing to compare, and every day shows no difference
            assert lg["current_vs_default"] is None and all(d["usd"] == 0 for d in days)
