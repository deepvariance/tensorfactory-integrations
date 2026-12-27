"""`python -m tensorfactory`. The installer's menu starts this file by its path instead (cli.py, TF_BIN), so Python does not
look for the package in the user's current folder."""

import sys
from pathlib import Path

if not __package__:  # started by its path: its package is found last, so nothing beside it stands in for a Python module
    sys.path.append(str(Path(__file__).resolve().parents[1]))

from tensorfactory.cli import main  # noqa: E402

sys.exit(main())
