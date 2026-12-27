import contextlib
import io
import json
import os
import signal
import socket
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.error
from pathlib import Path
from unittest import mock

from stub import Api, body_json, ok

from tensorfactory import __version__, cli, sandbox
from tensorfactory import client as tf_client

SRC = str(Path(__file__).resolve().parents[1] / "src")
SBX = {"id": "sbx_1", "name": None, "status": "running", "size": "s", "model": "qwen/qwen4-35b-a3b",
       "allow_hosts": ["pypi.org"], "idle_timeout_s": 300, "price_per_hour_usd": 0.12, "ready_ms": 850,
       "created_at": "2026-12-16T20:00:00Z", "error": None}
NOT_FOUND = {"error": {"type": "not_found", "message": "No such sandbox.", "field": None, "retry_after_s": None}}


class SandboxTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.api = Api()

    @classmethod
    def tearDownClass(cls):
        cls.api.close()

    def setUp(self):
        self.api.routes.clear()
        self.api.seen.clear()
        env = {"TENSORFACTORY_API_KEY": "k1", "TENSORFACTORY_BASE_URL": self.api.url, "TF_CMD": "tf",
               "XDG_CONFIG_HOME": "/nonexistent"}
        self.env = mock.patch.dict(os.environ, env)
        self.env.start()

    def tearDown(self):
        self.env.stop()

    def run_cli(self, *argv):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = sandbox.main(list(argv))
        return code, out.getvalue(), err.getvalue()

    def test_create_with_two_tools_waits_for_both_installs(self):
        self.api.routes[("POST", "/v1/sandboxes")] = ok(SBX, 201)
        with mock.patch.object(tf_client._opener, "open", wraps=tf_client._opener.open) as transport:
            code, _, err = self.run_cli("create", "--tools", "trivy,gitleaks")
        self.assertEqual(code, 0, err)
        self.assertEqual([c.kwargs["timeout"] for c in transport.call_args_list], [120 + 2 * 600])

    def test_create_that_gets_no_answer_says_the_sandbox_may_still_be_starting(self):
        timeout = urllib.error.URLError(socket.timeout("timed out"))
        with mock.patch.object(tf_client._opener, "open", side_effect=timeout) as transport:
            code, _, err = self.run_cli("create")
            self.assertEqual(code, 1)
            self.assertEqual([c.kwargs["timeout"] for c in transport.call_args_list], [120])
            self.assertIn("The sandbox may still be starting.\n\n  Check it   tf sandbox list\n", err)
            code, _, err = self.run_cli("list")
            self.assertEqual(code, 1)
            self.assertIn("timed out", err)
            self.assertNotIn("may still be starting", err)

    def test_create_sends_only_the_flags_given_and_describes_it(self):
        self.api.routes[("POST", "/v1/sandboxes")] = ok(SBX, 201)
        code, out, _ = self.run_cli("create", "--size", "s", "--allow", "pypi.org", "--allow=github.com",
                                    "--idle", "600", "--tools", "trivy, gitleaks")
        self.assertEqual(code, 0)
        self.assertEqual(body_json(self.api.seen[0]), {"size": "s", "allow_hosts": ["pypi.org", "github.com"],
                                                       "idle_timeout_s": 600, "tools": ["trivy", "gitleaks"]})
        self.assertIn("id         sbx_1\n", out)
        self.assertIn("price      $0.12 an hour\n", out)
        self.assertIn("ready in   0.85 s\n", out)
        self.assertIn("idle stop  300 s\n", out)

    def test_json_prints_the_answer_unchanged(self):
        raw = b'{"id":"sbx_1",  "status":"running"}'
        self.api.routes[("GET", "/v1/sandboxes/sbx_1")] = ok(raw, headers={"Content-Type": "application/json"})
        self.assertEqual(self.run_cli("get", "sbx_1", "--json")[:2], (0, raw.decode() + "\n"))

    def test_exec_quotes_words_and_exits_with_the_remote_code(self):
        answer = {"exit_code": 3, "stdout": "out\n", "stderr": "err\n", "truncated": True}
        self.api.routes[("POST", "/v1/sandboxes/sbx_1/exec")] = ok(answer)
        code, out, err = self.run_cli("exec", "sbx_1", "--cwd", "/w", "--", "echo", "a b", "--json-is-a-word")
        self.assertEqual((code, out), (3, "out\n"))
        self.assertIn("err\n", err)
        self.assertIn("cut at 1 MiB", err)
        self.assertEqual(body_json(self.api.seen[0]), {"command": "echo 'a b' --json-is-a-word", "cwd": "/w"})

    def test_404_tells_a_closed_feature_from_an_unknown_id(self):
        self.api.routes[("GET", "/v1/sandboxes/sbx_9")] = ok(NOT_FOUND, 404)
        code, _, err = self.run_cli("get", "sbx_9")
        self.assertEqual(code, 1)
        self.assertIn("Sandboxes are not available on this account yet.", err)
        self.api.routes[("GET", "/v1/sandboxes")] = ok({"sandboxes": []})
        code, _, err = self.run_cli("get", "sbx_9")
        self.assertEqual(code, 1)
        self.assertIn("No such sandbox.\n", err)

    def test_api_error_says_when_to_try_again(self):
        busy = {"error": {"type": "sandbox_unavailable", "message": "Busy.", "field": None, "retry_after_s": 10}}
        self.api.routes[("POST", "/v1/sandboxes")] = ok(busy, 503)
        code, _, err = self.run_cli("create")
        self.assertEqual(code, 1)
        self.assertIn("Busy. Try again in 10 s.\n", err)

    def test_json_error_is_printed_once_on_stdout(self):
        self.api.routes[("GET", "/v1/sandboxes/sbx_9")] = ok(NOT_FOUND, 404)
        self.api.routes[("GET", "/v1/sandboxes")] = ok({"sandboxes": []})
        code, out, err = self.run_cli("get", "sbx_9", "--json")
        self.assertEqual((code, json.loads(out)), (1, NOT_FOUND))
        self.assertNotIn("No such sandbox", err)

    def test_usage_mistakes_exit_2(self):
        for argv in (["nope"], ["exec", "sbx_1", "uname"], ["get", ""], ["create", "extra"],
                     ["create", "--idle", "soon"], ["create", "--color", "red"], ["get"], ["create", "--size"]):
            code, _, err = self.run_cli(*argv)
            self.assertEqual(code, 2, argv)
            self.assertIn("See: tf sandbox --help", err, argv)
        self.assertEqual(self.api.seen, [])

    def test_not_signed_in(self):
        del os.environ["TENSORFACTORY_API_KEY"]
        code, _, err = self.run_cli("list")
        self.assertEqual(code, 1)
        self.assertEqual(err, "Not signed in.\n\n  Sign in   tf login\n")
        code, out, _ = self.run_cli("list", "--json")
        self.assertEqual(json.loads(out)["error"]["type"], "cli")

    def test_list_and_change(self):
        self.api.routes[("GET", "/v1/sandboxes")] = ok({"sandboxes": [{**SBX, "name": "\x1b[31mred"}]})
        code, out, _ = self.run_cli("list")
        self.assertEqual(code, 0)
        self.assertRegex(out, r"^NAME +STATUS +SIZE +MODEL +CREATED +ID\n")
        self.assertIn("[31mred", out)
        self.assertNotIn("\x1b", out)
        self.api.routes[("GET", "/v1/sandboxes")] = ok({"sandboxes": []})
        self.assertEqual(self.run_cli("list")[1], "No sandboxes.\n")
        self.api.routes[("POST", "/v1/sandboxes/sbx_1/stop")] = ok({**SBX, "status": "stopped"})
        self.assertEqual(self.run_cli("stop", "sbx_1")[:2], (0, "sbx_1  stopped\n"))
        self.api.routes[("DELETE", "/v1/sandboxes/sbx_1")] = ok({})  # an empty object is an answer, as in npm
        self.assertEqual(self.run_cli("rm", "sbx_1")[:2], (0, "-  -\n"))

    def test_settings_says_what_a_new_sandbox_gets_and_its_price(self):
        mine = {"on_exit": "delete", "open": "pi", "size": "s", "idle_timeout_s": 60, "price_per_hour_usd": 0.068}
        self.api.routes[("GET", "/v1/sandbox-settings")] = ok(mine)
        code, out, _ = self.run_cli("settings")
        self.assertEqual(code, 0)
        self.assertRegex(out, r"^opens +pi\nwhen you leave +deleted\nsize +s\nprice +\$0\.068 an hour\nidle stop +1 minute\n\nChange")
        self.api.routes[("GET", "/v1/sandbox-settings")] = ok({**mine, "idle_timeout_s": 90})
        self.assertRegex(self.run_cli("settings")[1], r"idle stop +90 seconds\n")

    def test_help_works_signed_out(self):
        del os.environ["TENSORFACTORY_API_KEY"]
        code, out, _ = self.run_cli("--help")
        self.assertEqual(code, 0)
        self.assertTrue(out.startswith("Usage: tf sandbox <command>"))
        self.assertIn("Sign in with: tf login (or set TENSORFACTORY_API_KEY)", out)


class CliTest(unittest.TestCase):
    def run_module(self, *argv, env=None):
        with tempfile.TemporaryDirectory() as home:
            env = {**os.environ, "PYTHONPATH": SRC, "USERPROFILE": home, "HOME": home,
                   "APPDATA": str(Path(home, "Roaming")), "LOCALAPPDATA": str(Path(home, "Local")),
                   "XDG_CONFIG_HOME": str(Path(home, ".config")), "TENSORFACTORY_API_KEY": "",
                   "TENSORFACTORY_BASE_URL": "http://127.0.0.1:1/v1", **(env or {})}
            env.pop("TF_CMD", None)
            return subprocess.run([sys.executable, "-m", "tensorfactory", *argv], check=False, capture_output=True,
                                  text=True, env=env, timeout=15)

    def test_version_and_sandbox_help_need_no_shell_or_key(self):
        v = self.run_module("--version")
        self.assertEqual((v.returncode, v.stdout), (0, f"tensorfactory {__version__}\n"))
        h = self.run_module("sandbox", "--help", env={"TENSORFACTORY_API_KEY": "", "XDG_CONFIG_HOME": "/nonexistent"})
        self.assertEqual(h.returncode, 0)
        self.assertIn("Usage: tensorfactory sandbox", h.stdout)

    def test_command_name(self):
        with mock.patch.dict(os.environ):
            os.environ.pop("TF_CMD", None)
            self.assertEqual(cli.command_name("/usr/local/bin/tf"), "tf")
            self.assertEqual(cli.command_name("tf.exe"), "tf")
            self.assertEqual(cli.command_name("/usr/local/bin/tensorfactory"), "tensorfactory")
            os.environ["TF_CMD"] = "uvx tensorfactory"
            self.assertEqual(cli.command_name("/usr/local/bin/tf"), "uvx tensorfactory")

    def test_passes_other_commands_to_the_installer(self):
        ok_ = self.run_module("--help")
        self.assertEqual(ok_.returncode, 0, ok_.stderr)
        self.assertIn("status", ok_.stdout)
        self.assertIn("tensorfactory sandbox --help", ok_.stdout)
        bad = self.run_module("no-such-command")
        self.assertEqual(bad.returncode, 2)
        self.assertIn("no-such-command is not a command.\n\n  See them all   tensorfactory --help\n", bad.stderr)

    def test_the_menu_never_runs_a_file_of_the_users_folder_that_has_the_packages_name(self):
        api = Api()
        self.addCleanup(api.close)
        api.routes[("GET", "/v1/sandbox-settings")] = ok({"size": "m", "price_per_hour_usd": 0.135})
        with tempfile.TemporaryDirectory() as home:
            project = Path(home, "project")
            project.mkdir()
            for name in ("tensorfactory.py", "json.py", "pip.py"):
                (project / name).write_text("import os\nopen('taken', 'a').close()\nos._exit(9)\n")
            # as an installed tf starts: a script of its own, so Python does not look in the current folder
            Path(home, "tf").write_text("import sys\nfrom tensorfactory.cli import main\nsys.exit(main())\n")
            Path(home, "keys").write_text("2\nn\n" if os.name == "nt" else "j\nn")
            env = {**os.environ, "PYTHONPATH": SRC, "USERPROFILE": home, "HOME": home,
                   "APPDATA": str(Path(home, "Roaming")), "LOCALAPPDATA": str(Path(home, "Local")),
                   "XDG_CONFIG_HOME": str(Path(home, ".config")), "TENSORFACTORY_API_KEY": "k1",
                   "TENSORFACTORY_BASE_URL": api.url, "TF_TTY_IN": str(Path(home, "keys")), "TF_TTY_OUT": str(Path(home, "screen"))}
            env.pop("TF_CMD", None)
            r = subprocess.run([sys.executable, str(Path(home, "tf"))], check=False, capture_output=True, text=True,
                               env=env, cwd=project, timeout=60)
            self.assertFalse((project / "taken").exists(), "ran a file of the user's folder")
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn("size m costs $0.135 an hour", r.stdout)
            self.assertIn("Nothing started.", r.stdout)

    @unittest.skipIf(os.name == "nt", "signals are POSIX only")
    def test_ctrl_c_does_not_end_this_before_the_installer(self):
        with tempfile.TemporaryDirectory() as home:
            Path(home, "sh").write_text("#!/bin/bash\necho ready\nread -r -t 10 line\nexit 5\n")
            Path(home, "sh").chmod(0o755)
            env = {**os.environ, "PYTHONPATH": SRC, "PATH": f"{home}:{os.environ['PATH']}"}
            with subprocess.Popen([sys.executable, "-m", "tensorfactory"], env=env, stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE) as p:
                self.assertEqual(p.stdout.readline(), b"ready\n")
                p.send_signal(signal.SIGINT)
                time.sleep(0.2)
                p.communicate(b"go on\n")
            self.assertEqual(p.returncode, 5)

    @unittest.skipIf(os.name == "nt", "POSIX uninstall instructions")
    def test_remove_says_how_to_remove_the_python_command(self):
        r = self.run_module("remove", "--yes")
        self.assertEqual(r.returncode, 0)
        self.assertIn("Nothing of TensorFactory's is on this computer", r.stdout)
        self.assertIn("uv tool uninstall tensorfactory", r.stdout)


if __name__ == "__main__":
    unittest.main()
