"""Training load per activity type, and strength progression per exercise.

Load is measured in minutes so the three activities share a unit; type-specific totals (run km,
lift volume) sit beside it. The acute:chronic ratio (last 7 days vs the weekly average of the last
28) is a common heuristic for "ramping up too fast" (> 1.5) or "detraining" (< 0.8). It's a rough
guide, not a law; the planner will learn Asher's own thresholds later.
"""
from __future__ import annotations

import pandas as pd

from .stats import slope_per_week

TYPES = ("lift", "climb", "run")
ACWR_HIGH, ACWR_LOW = 1.5, 0.8


def rolling_load(daily: pd.DataFrame, types=TYPES) -> pd.DataFrame:
    """Per day and type: acute (7-day sum), chronic (28-day sum / 4) and their ratio."""
    out = pd.DataFrame(index=daily.index)
    for t in types:
        minutes = daily.get(f"minutes_{t}", pd.Series(0.0, index=daily.index)).fillna(0)
        acute = minutes.rolling(7, min_periods=1).sum()
        chronic = minutes.rolling(28, min_periods=28).sum() / 4
        out[f"acute_{t}"] = acute
        out[f"chronic_{t}"] = chronic
        out[f"acwr_{t}"] = (acute / chronic).where(chronic > 0)
    return out


def load_status(load: pd.DataFrame, types=TYPES) -> list[dict]:
    """Latest acute/chronic numbers per type, with a plain-language flag."""
    if load.empty:
        return []
    last = load.iloc[-1]
    rows = []
    for t in types:
        ratio = last.get(f"acwr_{t}")
        if pd.isna(ratio):
            flag = "not enough history (needs 28 days)"
        elif ratio > ACWR_HIGH:
            flag = "ramping up fast"
        elif ratio < ACWR_LOW:
            flag = "well below usual"
        else:
            flag = "steady"
        rows.append({"type": t, "acute_minutes": float(last[f"acute_{t}"]),
                     "chronic_weekly_minutes": None if pd.isna(last[f"chronic_{t}"]) else float(last[f"chronic_{t}"]),
                     "acwr": None if pd.isna(ratio) else float(ratio), "flag": flag})
    return rows


def lift_progress(sets: pd.DataFrame, weeks: int = 8) -> pd.DataFrame:
    """Per exercise over the last `weeks`: sessions, best and latest e1RM, and e1RM slope (kg/week)."""
    cols = ["exercise", "sessions", "best_e1rm", "latest_e1rm", "e1rm_kg_per_week"]
    if sets.empty:
        return pd.DataFrame(columns=cols)
    cutoff = sets["date"].max() - pd.Timedelta(weeks=weeks)
    recent = sets[sets["date"] > cutoff]
    per_session = recent.groupby(["exercise", "session_id", "date"], as_index=False)["e1rm"].max()
    rows = []
    for name, g in per_session.groupby("exercise"):
        g = g.sort_values("date")
        rows.append({"exercise": name, "sessions": len(g), "best_e1rm": g["e1rm"].max(),
                     "latest_e1rm": g["e1rm"].iloc[-1], "e1rm_kg_per_week": slope_per_week(g["date"], g["e1rm"])})
    return pd.DataFrame(rows, columns=cols).sort_values("exercise").reset_index(drop=True)
