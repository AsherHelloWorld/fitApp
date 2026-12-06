"""Knee pain (1 = pain-free, 10 = extremely painful), always analysed per activity type.

A 4 after a run and a 4 after a climb aren't the same thing, so nothing here pools across types.
"""
from __future__ import annotations

import numpy as np
import pandas as pd

from .frames import KNEE_TYPES
from .stats import perm_test_diff, slope_per_week

RECENT_DAYS = 14
HIGH_LOAD_WINDOW = pd.Timedelta(hours=48)


def knee_trends(sessions: pd.DataFrame, types=KNEE_TYPES) -> pd.DataFrame:
    """Per type: ratings, mean, recent (14 days) vs earlier mean, and slope per week."""
    cols = ["type", "n", "mean", "recent_mean", "earlier_mean", "slope_per_week"]
    rows = []
    rated = sessions.dropna(subset=["knee_pain"]) if not sessions.empty else sessions
    if rated.empty:
        return pd.DataFrame(columns=cols)
    cutoff = rated["date"].max() - pd.Timedelta(days=RECENT_DAYS)
    for t in types:
        g = rated[rated["type"] == t]
        if g.empty:
            continue
        recent, earlier = g[g["date"] > cutoff], g[g["date"] <= cutoff]
        rows.append({"type": t, "n": len(g), "mean": g["knee_pain"].mean(),
                     "recent_mean": recent["knee_pain"].mean() if len(recent) else np.nan,
                     "earlier_mean": earlier["knee_pain"].mean() if len(earlier) else np.nan,
                     "slope_per_week": slope_per_week(g["date"], g["knee_pain"])})
    return pd.DataFrame(rows, columns=cols)


def high_knee_load_sessions(sets: pd.DataFrame) -> pd.DataFrame:
    """Lift sessions that included a high knee-load exercise, with when the first such set happened."""
    if sets.empty:
        return pd.DataFrame(columns=["session_id", "at"])
    high = sets[sets["knee_load"] == "high"]
    return high.groupby("session_id", as_index=False)["performed_at"].min().rename(columns={"performed_at": "at"})


def after_heavy_legs(sessions: pd.DataFrame, sets: pd.DataFrame, types=KNEE_TYPES,
                     window: pd.Timedelta = HIGH_LOAD_WINDOW) -> pd.DataFrame:
    """Does knee pain run higher when the session follows high knee-load lifting within `window`?

    Per type: n with/without a preceding high-load lift, mean pain in each group, the difference,
    and a permutation p-value.
    """
    cols = ["type", "n_after", "n_other", "mean_after", "mean_other", "difference", "p_value"]
    heavy = high_knee_load_sessions(sets)
    if sessions.empty or heavy.empty:
        return pd.DataFrame(columns=cols)
    heavy_times = heavy.set_index("session_id")["at"]
    rated = sessions.dropna(subset=["knee_pain"])
    rows = []
    for t in types:
        g = rated[rated["type"] == t]
        if g.empty:
            continue
        flags = []
        for _, s in g.iterrows():
            others = heavy_times.drop(labels=[s["id"]], errors="ignore")
            gap = s["started_at"] - others
            flags.append(bool(((gap > pd.Timedelta(0)) & (gap <= window)).any()))
        flags = np.array(flags)
        after, other = g["knee_pain"].to_numpy()[flags], g["knee_pain"].to_numpy()[~flags]
        diff, p = perm_test_diff(after, other)
        rows.append({"type": t, "n_after": int(flags.sum()), "n_other": int((~flags).sum()),
                     "mean_after": after.mean() if len(after) else np.nan,
                     "mean_other": other.mean() if len(other) else np.nan, "difference": diff, "p_value": p})
    return pd.DataFrame(rows, columns=cols)
