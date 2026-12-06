import sys
from pathlib import Path

# Lets the tests run without installing the package: python -m pytest -q tests/server
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "server"))
