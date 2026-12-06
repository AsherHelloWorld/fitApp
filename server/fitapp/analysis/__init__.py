"""Analysis layer: turns the merged logs into per-session and per-day tables, then finds trends.

- frames:    load typed tables (live rows only) and bucket everything by *local* day
- load:      training load per session and rolling acute/chronic load per activity type
- knee:      knee pain trends, analysed per activity type (scores aren't comparable across types)
- correlate: which daily factors move mood, focus, energy, productivity, climbing and knee pain
- report:    a plain-text summary of all of it (`fitapp report`), and JSON for the dashboard
"""
