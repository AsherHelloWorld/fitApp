"""Small, dependency-light statistics suited to one person's data (n of tens, not thousands).

Permutation tests make no normality assumption, and Benjamini-Hochberg keeps the false-discovery
rate in check when we test many factor/metric pairs at once.
"""
from __future__ import annotations

import numpy as np
import pandas as pd

RNG_SEED = 12345
PERMUTATIONS = 4000


def spearman(x, y) -> float:
    x, y = pd.Series(x, dtype=float), pd.Series(y, dtype=float)
    if x.nunique() < 2 or y.nunique() < 2:
        return float("nan")
    return float(np.corrcoef(x.rank(), y.rank())[0, 1])


def perm_test_corr(x, y, n_perm: int = PERMUTATIONS, seed: int = RNG_SEED) -> tuple[float, float]:
    """Spearman rho and a two-sided permutation p-value."""
    x = pd.Series(x, dtype=float).rank().to_numpy()
    y = pd.Series(y, dtype=float).rank().to_numpy()
    if len(x) < 3 or np.ptp(x) == 0 or np.ptp(y) == 0:
        return float("nan"), float("nan")
    xc, yc = x - x.mean(), y - y.mean()
    denom = np.sqrt((xc ** 2).sum() * (yc ** 2).sum())
    rho = float((xc * yc).sum() / denom)
    shuffled = yc[_permutations(len(y), n_perm, seed)]
    perms = shuffled @ xc / denom
    p = (np.sum(np.abs(perms) >= abs(rho) - 1e-12) + 1) / (n_perm + 1)
    return rho, float(p)


def _permutations(n: int, n_perm: int, seed: int) -> np.ndarray:
    """n_perm random permutations of range(n), one per row (seeded, so results are reproducible)."""
    rng = np.random.default_rng(seed)
    return np.argsort(rng.random((n_perm, n)), axis=1)


def perm_test_diff(with_: np.ndarray, without: np.ndarray, n_perm: int = PERMUTATIONS,
                   seed: int = RNG_SEED) -> tuple[float, float]:
    """Difference in means (with - without) and a two-sided permutation p-value."""
    a, b = np.asarray(with_, dtype=float), np.asarray(without, dtype=float)
    if len(a) < 2 or len(b) < 2:
        return float("nan"), float("nan")
    diff = a.mean() - b.mean()
    pooled = np.concatenate([a, b])
    shuffled = pooled[_permutations(len(pooled), n_perm, seed)]
    perm_diffs = shuffled[:, :len(a)].mean(axis=1) - shuffled[:, len(a):].mean(axis=1)
    count = int(np.sum(np.abs(perm_diffs) >= abs(diff) - 1e-12))
    return float(diff), (count + 1) / (n_perm + 1)


def bh_qvalues(pvalues) -> np.ndarray:
    """Benjamini-Hochberg adjusted p-values (q-values); NaNs stay NaN."""
    p = np.asarray(pvalues, dtype=float)
    q = np.full_like(p, np.nan)
    ok = ~np.isnan(p)
    if not ok.any():
        return q
    pv = p[ok]
    order = np.argsort(pv)
    ranked = pv[order] * len(pv) / np.arange(1, len(pv) + 1)
    ranked = np.minimum.accumulate(ranked[::-1])[::-1]
    out = np.empty_like(pv)
    out[order] = np.minimum(ranked, 1.0)
    q[ok] = out
    return q


def slope_per_week(dates: pd.Series, values: pd.Series) -> float:
    """Least-squares slope of values against time, in units per week."""
    df = pd.DataFrame({"d": pd.to_datetime(dates), "v": pd.Series(values, dtype=float).to_numpy()}).dropna()
    if len(df) < 3 or df["d"].nunique() < 2:
        return float("nan")
    days = (df["d"] - df["d"].min()).dt.total_seconds() / 86400
    return float(np.polyfit(days, df["v"], 1)[0] * 7)
