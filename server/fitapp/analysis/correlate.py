"""Which daily factors go with better or worse outcomes?

Every predictor is tested against every outcome on the daily table:
- numeric predictors (sleep hours, yesterday's training minutes) -> Spearman rho,
- yes/no factors (weed_last_night, caffeine...) -> difference in mean outcome with vs without.
p-values come from permutation tests, and q-values (Benjamini-Hochberg) correct for running many
tests at once: with ~50 pairs, a few p < 0.05 would appear by chance alone. Associations, not
causes: the dashboard and the LLM should word them that way.
"""
from __future__ import annotations

import pandas as pd

from .stats import bh_qvalues, perm_test_corr, perm_test_diff

OUTCOMES = ["recovery_score", "hrv_rmssd_milli", "mood", "focus", "energy", "stress", "productivity", "sleep_quality", "climb_rating",
            "knee_pain_run", "knee_pain_lift", "knee_pain_climb"]
NUMERIC_PREDICTORS = ["sleep_hours", "sleep_quality", "sleep_performance", "study_minutes"]
LAGGED = ["day_strain", "minutes_lift", "minutes_run", "minutes_climb", "run_km", "lift_volume_kg"]
MIN_N = 8
MIN_GROUP = 3


def predictors(daily: pd.DataFrame) -> pd.DataFrame:
    """Predictor table: same-day sleep and factors, plus yesterday's training (`prev_*`)."""
    cols = [c for c in NUMERIC_PREDICTORS if c in daily.columns]
    cols += [c for c in daily.columns if c.startswith("factor_")]
    out = daily[cols].copy()
    for c in LAGGED:
        if c in daily.columns:
            out[f"prev_{c}"] = daily[c].shift(1)
    return out


def _is_binary(s: pd.Series) -> bool:
    return set(s.dropna().unique()) <= {0, 1}


def correlations(daily: pd.DataFrame, min_n: int = MIN_N) -> pd.DataFrame:
    """All predictor/outcome pairs with enough data, strongest evidence first.

    Columns: predictor, outcome, kind ('corr' or 'diff'), n, effect (rho, or mean difference in
    outcome points), mean_with / mean_without (for factors), p_value, q_value.
    """
    cols = ["predictor", "outcome", "kind", "n", "effect", "mean_with", "mean_without", "p_value", "q_value"]
    if daily.empty:
        return pd.DataFrame(columns=cols)
    preds = predictors(daily)
    rows = []
    for outcome in (o for o in OUTCOMES if o in daily.columns):
        for pred in preds.columns:
            if pred == outcome:
                continue
            pair = pd.DataFrame({"x": preds[pred], "y": daily[outcome]}).dropna()
            if len(pair) < min_n or pair["x"].nunique() < 2:
                continue
            if _is_binary(pair["x"]):
                yes, no = pair.loc[pair["x"] == 1, "y"], pair.loc[pair["x"] == 0, "y"]
                if len(yes) < MIN_GROUP or len(no) < MIN_GROUP:
                    continue
                effect, p = perm_test_diff(yes.to_numpy(), no.to_numpy())
                rows.append({"predictor": pred, "outcome": outcome, "kind": "diff", "n": len(pair),
                             "effect": effect, "mean_with": yes.mean(), "mean_without": no.mean(), "p_value": p})
            else:
                rho, p = perm_test_corr(pair["x"], pair["y"])
                rows.append({"predictor": pred, "outcome": outcome, "kind": "corr", "n": len(pair),
                             "effect": rho, "mean_with": None, "mean_without": None, "p_value": p})
    df = pd.DataFrame(rows, columns=cols)
    if df.empty:
        return df
    df["q_value"] = bh_qvalues(df["p_value"])
    return df.sort_values(["q_value", "p_value"]).reset_index(drop=True)
