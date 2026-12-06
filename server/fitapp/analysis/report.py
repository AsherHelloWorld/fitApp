"""Everything the analysis knows, as a JSON-friendly dict (for the dashboard / LLM) or plain text."""
from __future__ import annotations

import math
import sqlite3

import pandas as pd

from . import correlate, frames, knee, load

MAX_SHOWN = 15
LABELS = {
    "sleep_hours": "sleep hours", "sleep_quality": "sleep quality", "study_minutes": "study minutes",
    "climb_rating": "climb rating", "knee_pain_run": "knee pain (runs)", "knee_pain_lift": "knee pain (lifts)",
    "knee_pain_climb": "knee pain (climbs)", "prev_minutes_lift": "lifting minutes the day before",
    "prev_minutes_run": "running minutes the day before", "prev_minutes_climb": "climbing minutes the day before",
    "prev_run_km": "run km the day before", "prev_day_strain": "Whoop strain the day before",
    "recovery_score": "Whoop recovery", "hrv_rmssd_milli": "HRV", "sleep_performance": "Whoop sleep performance", "prev_lift_volume_kg": "lift volume the day before",
}


def label(name: str) -> str:
    if name in LABELS:
        return LABELS[name]
    if name.startswith("factor_"):
        return name.removeprefix("factor_").replace("_", " ")
    return name.replace("_", " ")


def _records(df: pd.DataFrame) -> list[dict]:
    def clean(v):
        if isinstance(v, float) and math.isnan(v):
            return None
        if hasattr(v, "item"):
            v = v.item()
            return None if isinstance(v, float) and math.isnan(v) else v
        return v
    return [{k: clean(v) for k, v in row.items()} for row in df.to_dict(orient="records")]


def build_report(conn: sqlite3.Connection, q_threshold: float = 0.05) -> dict:
    sessions = frames.sessions(conn)
    sets = frames.lift_sets(conn)
    daily = frames.daily(conn)
    corr = correlate.correlations(daily)
    findings = corr[corr["q_value"] <= q_threshold] if not corr.empty else corr
    return {
        "period": None if daily.empty else {"first_day": str(daily.index.min().date()),
                                             "last_day": str(daily.index.max().date()), "days": len(daily)},
        "sessions_by_type": {} if sessions.empty else sessions["type"].value_counts().sort_index().to_dict(),
        "load": load.load_status(load.rolling_load(daily)) if not daily.empty else [],
        "lift_progress": _records(load.lift_progress(sets)),
        "knee_trends": _records(knee.knee_trends(sessions)),
        "knee_after_heavy_legs": _records(knee.after_heavy_legs(sessions, sets)),
        "findings": _records(findings),
        "tested_pairs": len(corr),
    }


def _fmt(v, digits=1):
    if v is None:
        return "n/a"
    return f"{v + 0.0:.{digits}f}".replace("-0." + "0" * digits, "0." + "0" * digits) if digits else f"{v:.0f}"


def describe_finding(f: dict) -> str:
    pred, out = label(f["predictor"]), label(f["outcome"])
    if f["kind"] == "diff":
        direction = "higher" if f["effect"] > 0 else "lower"
        return (f"{out} is {abs(f['effect']):.1f} points {direction} on days with {pred} "
                f"({f['mean_with']:.1f} vs {f['mean_without']:.1f}, n={f['n']}, q={f['q_value']:.3f})")
    direction = "rises" if f["effect"] > 0 else "falls"
    return f"{out} {direction} with {pred} (rho={f['effect']:+.2f}, n={f['n']}, q={f['q_value']:.3f})"


def format_text(r: dict) -> str:
    if not r["period"]:
        return "No data yet. Import a phone export first (fitapp import FILE)."
    p = r["period"]
    lines = [f"fitApp report: {p['first_day']} to {p['last_day']} ({p['days']} days)",
             "Sessions: " + ", ".join(f"{n} {t}" for t, n in r["sessions_by_type"].items()), "",
             "Training load (minutes, last 7 days vs weekly average of the last 28):"]
    for row in r["load"]:
        lines.append(f"  {row['type']:<6} {row['acute_minutes']:>5.0f} min vs {_fmt(row['chronic_weekly_minutes'], 0):>5}"
                     f"  ratio {_fmt(row['acwr'], 2):>4}  {row['flag']}")
    if r["lift_progress"]:
        lines += ["", "Strength (estimated 1RM, last 8 weeks):"]
        for row in r["lift_progress"]:
            lines.append(f"  {row['exercise']:<24} latest {row['latest_e1rm']:>5.1f} kg, best {row['best_e1rm']:>5.1f},"
                         f" trend {_fmt(row['e1rm_kg_per_week'], 2)} kg/week")
    if r["knee_trends"]:
        lines += ["", "Knee pain by activity (1 = pain-free, 10 = extreme; types not comparable):"]
        for row in r["knee_trends"]:
            lines.append(f"  {row['type']:<6} mean {_fmt(row['mean'])} (n={row['n']}), last 14 days "
                         f"{_fmt(row['recent_mean'])} vs before {_fmt(row['earlier_mean'])}, "
                         f"trend {_fmt(row['slope_per_week'], 2)}/week")
    for row in r["knee_after_heavy_legs"]:
        if row["p_value"] is not None and row["p_value"] < 0.05:
            lines.append(f"  {row['type']} knee pain is {row['difference']:+.1f} within 48 h of knee-heavy lifting "
                         f"({_fmt(row['mean_after'])} vs {_fmt(row['mean_other'])}, p={row['p_value']:.3f})")
    lines += ["", f"Associations (q <= 0.05 after testing {r['tested_pairs']} pairs; correlation, not causation):"]
    shown = r["findings"][:MAX_SHOWN]
    lines += [f"  - {describe_finding(f)}" for f in shown] or ["  none yet; more days of data will help"]
    if len(r["findings"]) > MAX_SHOWN:
        lines.append(f"  ... and {len(r['findings']) - MAX_SHOWN} more (fitapp report --json)")
    return "\n".join(lines)
