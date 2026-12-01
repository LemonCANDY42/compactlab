"""A small per-group summary for the compactlab-lens mod (mods/compactlab-lens).

The mod reads files of at most 4 MiB and only needs thresholds and per-day impact per model and role, so `simulate`
writes this alongside the full result. No session ids, paths or transcript text are included.
"""

from __future__ import annotations

from typing import Any

from .publish import harness_info
from .sim.select import PROFILE_NAMES

LENS_SCHEMA = 1


def _impact(c: dict[str, Any] | None) -> dict[str, Any] | None:
    im = (c or {}).get("impact")
    if not im:
        return None
    return {
        "usd_per_day": im["usd"]["per_day"],
        "usd_per_active_day": im["usd"]["per_active_day"],
        "min_per_day": im["minutes"]["per_day"],
        "wait_min_per_day": im["wait_minutes"]["per_day"],
        "turn_gain_min_per_day": im["turn_gain_minutes"]["per_day"],
        "compactions_per_day": im["compactions"]["per_day"],
        "ref_compactions_per_day": im["ref_compactions"]["per_day"],
        # share of the reference's window cost / total wall-clock (None when the reference is zero)
        "cost_pct": _pct(c, "d_cost"),
        "time_pct": _pct(c, "d_time_s", "d_time_pct"),
    }


def _day(d: dict[str, Any]) -> dict[str, Any]:
    """One local date: the setting in force against the default in the replay (negative = cheaper / faster), the
    compactions it and the default would make there, and the threshold and idle compactions the logs show."""
    return {
        "date": d["date"],
        "usd": round(d["d_cost"], 4),
        "min": round(d["d_time_s"] / 60, 3),
        "compactions": round(d["compactions"], 2),
        "ref_compactions": round(d["ref_compactions"], 2),
        "observed": int(d["observed"]),
        "observed_idle": int(d["observed_idle"]),
    }


def _pct(c: dict[str, Any] | None, delta: str, key: str = "d_cost_pct") -> float | None:
    c = c or {}
    if key not in c:
        return None
    # compare() writes 0.0 when the reference is zero; a nonzero change over a zero reference has no percent
    return None if c[key] == 0 and c.get(delta) else float(c[key])


def summarize(result: dict[str, Any]) -> dict[str, Any]:
    groups = []
    for g in result["groups"]:
        cur = g.get("current")
        groups.append(
            {
                "harness": g["harness"],
                "model": g["model"],
                "role": g["role"],
                "selected": g.get("profile"),
                "default_threshold": g["default"]["threshold"],
                "current_threshold": cur.get("configured", cur["threshold"]) if cur else None,
                "effective_max": g.get("effective_max"),
                "max_window": g.get("max_window"),
                "days": g["days"],
                "active_days": g.get("active_days"),
                "no_action_needed": g["no_action_needed"],
                # the setting in force against the harness default; None while the default is in force
                "current_vs_default": _impact(g.get("current_vs_default")),
                "daily": [_day(d) for d in g["daily"]] if "daily" in g else None,  # None: stored before 0.2.1
                "profiles": {
                    n: {
                        "threshold": g["profiles"][n]["threshold"],
                        "action": g["comparison"][n]["action"],
                        "flags": list(g["profiles"][n]["flags"]),
                        "vs_default": _impact(g["comparison"][n]["vs_default"]),
                        "vs_current": _impact(g["comparison"][n].get("vs_current")),
                    }
                    for n in PROFILE_NAMES
                },
            }
        )
    return {
        "schema": LENS_SCHEMA,
        "mode": result.get("mode"),
        "data_through": result.get("data_through"),
        "demo": bool(result.get("demo")),
        "groups": groups,
        # per harness: mode, newest turn, calibration; the file keeps every harness's latest run (publish.py)
        "harnesses": {h: {k: v for k, v in i.items() if k != "options"} for h, i in harness_info(result).items()},
    }
