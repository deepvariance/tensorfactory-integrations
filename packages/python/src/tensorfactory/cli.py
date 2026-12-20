"""`tensorfactory [tools or command] [options]`, also installed as `tf`: `sandbox ...` and `--version` are answered
here in Python (sandbox.py, API calls only, so they work on Windows too). Everything else runs the TensorFactory
installer (install.sh, shipped in the package; from a checkout, the repo's own copy) with sh, passing every argument
through, and exits with its status. `--help` adds the commands the installer does not know (HELP_TAIL), as the npm
package does.
"""

from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

from . import sandbox
from ._version import __version__

HELP_TAIL = """
Sandboxes: isolated microVMs with OpenCode inside.
  {cmd} sandbox --help         list the sandbox commands
  {cmd} --version              print the version
"""


def script() -> Path:
    """The installer shipped in the package, or the repo's own copy when run from a checkout."""
    here = Path(__file__).resolve().parent
    shipped = here / "install.sh"
    return shipped if shipped.exists() else here.parents[3] / "install.sh"


def command_name(argv0: str) -> str:
    """How hints name this command, so a hint can be pasted back: `tf` when started by that name, else
    `tensorfactory`. A TF_CMD already set wins."""
    if os.environ.get("TF_CMD"):
        return os.environ["TF_CMD"]
    name = Path(argv0).name.lower()
    return "tf" if name in ("tf", "tf.exe") else "tensorfactory"


def main() -> int:
    argv = sys.argv[1:]
    cmd = os.environ["TF_CMD"] = command_name(sys.argv[0])
    first = argv[0] if argv else None
    if first in ("--version", "-V"):
        print(f"tensorfactory {__version__}")
        return 0
    if first == "sandbox":
        return sandbox.main(argv[1:])
    wants_help = first in ("--help", "-h")
    if os.name == "nt":
        if wants_help:  # the installer can't run here, so its usage can't print: say what does work
            sys.stdout.write(HELP_TAIL.format(cmd=cmd))
            return 0
        print("tensorfactory: this needs a POSIX shell. On Windows, run it inside WSL.", file=sys.stderr)
        return 1
    # The installer names this package's version in feedback, and says how to remove the command after `remove`.
    os.environ["TF_WRAPPER"] = "pypi"
    os.environ["TF_VERSION"] = __version__
    try:
        code = subprocess.call(["sh", str(script()), *argv])
    except OSError as e:
        print(f"tensorfactory: couldn't start sh: {e}", file=sys.stderr)
        return 1
    if wants_help and code == 0:
        sys.stdout.write(HELP_TAIL.format(cmd=cmd))
    return code


if __name__ == "__main__":
    sys.exit(main())
