"""`tensorfactory [tools or command] [options]`: runs the TensorFactory installer (install.sh) with sh."""

from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path


def script() -> Path:
    """The installer shipped in the package, or the repo's own copy when run from a checkout."""
    here = Path(__file__).resolve().parent
    shipped = here / "install.sh"
    return shipped if shipped.exists() else here.parents[3] / "install.sh"


def main() -> int:
    if os.name == "nt":
        print("tensorfactory: this needs a POSIX shell. On Windows, run it inside WSL.", file=sys.stderr)
        return 1
    try:
        return subprocess.call(
            ["sh", str(script()), *sys.argv[1:]],
            env={**os.environ, "TF_CMD": os.environ.get("TF_CMD") or "tensorfactory"},
        )
    except OSError as e:
        print(f"tensorfactory: couldn't start sh: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
