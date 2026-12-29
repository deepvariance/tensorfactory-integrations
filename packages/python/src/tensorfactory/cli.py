"""`tensorfactory [command] [options]`, also installed as `tf`: `sandbox ...` and `--version` are answered
here in Python (sandbox.py, API calls only, so they work on Windows too). Everything else runs the TensorFactory
installer for this platform, passing every argument through, and exits with its status.
`--help` adds the commands the installer does not know (HELP_TAIL), as the npm
package does.
"""

from __future__ import annotations

import os
import signal
import subprocess
import sys
from pathlib import Path

from . import sandbox
from ._version import __version__

HELP_TAIL = """
Sandboxes: microVMs with OpenCode inside.
  {cmd} sandbox --help         list the sandbox commands
  {cmd} --version              print the version
"""


def script() -> Path:
    """The installer shipped in the package, or the repo's own copy when run from a checkout."""
    here = Path(__file__).resolve().parent
    # In a checkout, a previous build may have staged an older installer alongside this file.
    root = here.parents[3] if here.parts[-4:-1] == ("packages", "python", "src") else here
    return root / ("install.ps1" if os.name == "nt" else "install.sh")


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
        shell = Path(os.environ["SystemRoot"]) / "System32" / "WindowsPowerShell" / "v1.0" / "powershell.exe"
        # Windows blocks every script file until someone allows them. Bypass allows this one start of our own script, and
        # changes no setting; an administrator's policy still wins.
        command = [str(shell), "-NoLogo", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File"]
    else:
        command = ["sh"]
    # The installer names this package's version in feedback, and says how to remove the command after `remove`.
    os.environ["TF_WRAPPER"] = "pypi"
    os.environ["TF_VERSION"] = __version__
    # `update` runs this Python's pip, and the menu's sandbox rows run this package again: by its path, because -m would
    # look for it in the user's current folder first
    os.environ["TF_PYTHON"] = sys.executable
    os.environ["TF_BIN"] = str(Path(__file__).resolve().with_name("__main__.py"))
    # Ctrl-C is the installer's, and a sandbox's stop under its menu: this waits for it. The child starts with the default
    signal.signal(signal.SIGINT, lambda *_: None)
    try:
        code = subprocess.call([*command, str(script()), *argv])
    except OSError as e:
        print(f"tensorfactory: couldn't start {command[0]}: {e}", file=sys.stderr)
        return 1
    if wants_help and code == 0:
        sys.stdout.write(HELP_TAIL.format(cmd=cmd))
    return code


if __name__ == "__main__":
    sys.exit(main())
