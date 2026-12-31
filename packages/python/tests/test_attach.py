"""ssh, run and create's command form against a local stand-in that speaks the attach contract's frames."""

import base64
import hashlib
import io
import os
import re
import signal
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

from stub import Api, body_json, ok, read_stdin

from tensorfactory import attach

SRC = str(Path(__file__).resolve().parents[1] / "src")
KEY = "tf_test_key_not_real_0123456789"
SID = "sbx_0123456789abcdef0123456789abcdef"
BOX = {"id": SID, "name": None, "status": "running", "size": "m", "model": "qwen-test", "allow_hosts": [],
       "idle_timeout_s": 300, "price_per_hour_usd": 0.135, "created_at": "2026-12-23T00:00:00Z", "ready_ms": 900,
       "error": None}
ATTACH = f"/v1/sandboxes/{SID}/attach"
OTTER = {**BOX, "name": "sleepy-otter"}
CREATED = f"Created sandbox {SID}. It is deleted when the program ends. To keep it: --keep\n"
DELETED = f"Deleted sandbox {SID} and its files.\n"
STOPPED = f"""Stopped sandbox {SID}.

  Open it     tensorfactory sandbox ssh {SID}
  Delete it   tensorfactory sandbox rm {SID}

It costs nothing while stopped.
Its files stay until it is deleted, which can be 7 days after it was made.
"""
LEFT = (f"Sandbox {SID} runs and is charged until it is idle for 5 minutes.\n\n"
        f"  Stop it now   tensorfactory sandbox stop {SID}\n")
RESET = "\x1b[?1049l\x1b[?25h\x1b[?1000l\x1b[?1002l\x1b[?1003l\x1b[?1006l\x1b[?2004l"


def exits(code):
    def program(conn, start):
        conn.send({"type": "ready"})
        conn.exit(code)
    return program


class AttachTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.api = Api()
        cls.tmp = tempfile.TemporaryDirectory()

    @classmethod
    def tearDownClass(cls):
        cls.api.close()
        cls.tmp.cleanup()

    def setUp(self):
        self.api.routes.clear()
        self.api.seen.clear()
        self.api.sockets.clear()
        self.api.conns.clear()
        self.api.routes[("GET", f"/v1/sandboxes/{SID}")] = ok(BOX)
        self.api.routes[("GET", "/v1/sandbox-settings")] = ok({"on_exit": "stop", "open": "opencode", "size": "m", "idle_timeout_s": 300})
        self.api.sockets[ATTACH] = exits(0)

    def env(self):
        home = tempfile.mkdtemp(dir=self.tmp.name)
        env = {**os.environ, "PYTHONPATH": SRC, "HOME": home, "USERPROFILE": home,
               "XDG_CONFIG_HOME": str(Path(home, ".config")), "TENSORFACTORY_API_KEY": KEY,
               "TENSORFACTORY_BASE_URL": self.api.url}
        env.pop("TF_CMD", None)
        return env

    def signalled(self, *argv, cwd=None, close_at_output=False):
        """Starts the command into self.child, for a route or program to signal. Answers (code, stderr text), and with
        `close_at_output` closes its stdout once something came."""
        self.child = subprocess.Popen([sys.executable, "-m", "tensorfactory", "sandbox", *argv], cwd=cwd, env=self.env(),
                                      stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        with self.child as child:
            if close_at_output:
                child.stdout.read(1)
                child.stdout.close()
            err = child.stderr.read().decode()
        return child.returncode, err.split("is sent there.\n")[-1]

    def cli(self, *argv, stdin=b"", cwd=None):
        """Runs the command with `stdin` on a pipe. Answers (code, stdout bytes, stderr text, its lines ended by \\n on
        Windows too)."""
        r = subprocess.run([sys.executable, "-m", "tensorfactory", "sandbox", *argv], input=stdin,
                           capture_output=True, env=self.env(), cwd=cwd, timeout=30, check=False)
        self.assertNotIn(KEY.encode(), r.stdout + r.stderr, "the key never reaches the output")
        note = f"tensorfactory: note: TENSORFACTORY_BASE_URL is {self.api.url}, so your API key is sent there.\n"
        return r.returncode, r.stdout, r.stderr.decode().replace("\r\n", "\n").replace(note, "")

    def calls(self):
        return [f"{q['method']} {q['path']}" for q in self.api.seen]

    def starts(self):
        return [c.frames[0] for c in self.api.conns]

    def test_run_passes_output_exit_code_and_piped_stdin(self):
        def program(conn, start):
            conn.send({"type": "ready"})

            def done(data):
                conn.out(f"got {len(data)} bytes: ".encode() + data, "stdout", 3)
                conn.out("a warning\n", "stderr")
                conn.exit(7)
            read_stdin(conn, done)
        self.api.sockets[ATTACH] = program
        code, out, err = self.cli("run", "--in", SID, "grep", "-n", "--json", "x", stdin=b"line one\nline two\n")
        self.assertEqual((code, out, err), (7, b"got 18 bytes: line one\nline two\n", "a warning\n"))
        self.assertEqual(self.calls(), [f"GET /v1/sandboxes/{SID}", f"GET {ATTACH}"])
        self.assertEqual(self.api.seen[1]["headers"]["Authorization"], f"Bearer {KEY}")
        self.assertEqual(self.starts(), [{"type": "start", "command": "grep", "args": ["-n", "--json", "x"],
                                          "tty": False}])
        self.assertEqual(self.api.conns[0].pongs, ["are you there"])
        self.assertTrue(self.api.conns[0].masked, "every client frame is masked")

    def test_a_local_file_is_uploaded_byte_for_byte_then_run_with_python3(self):
        data = os.urandom(1024 * 1024)
        job = Path(tempfile.mkdtemp(dir=self.tmp.name), "job.py")
        job.write_bytes(data)
        got = {}

        def program(conn, start):
            conn.send({"type": "ready"})
            if start["command"] == "sh":
                conn.on(lambda m: m["type"] == "stdin" and got.setdefault("sizes", []).append(
                    len(base64.b64decode(m["data"]))))

                def done(b):
                    got["bytes"] = b
                    conn.exit(0)
                read_stdin(conn, done)
            else:
                conn.out(got["bytes"])  # one large frame back
                conn.exit(0)
        self.api.sockets[ATTACH] = program
        code, out, err = self.cli("run", "--in", SID, str(job), "--fast")
        self.assertEqual(code, 0, err)
        self.assertEqual(got["bytes"], data)
        self.assertEqual(max(got["sizes"]), 8192)
        self.assertEqual(out, data)
        self.assertEqual(self.starts(), [
            {"type": "start", "command": "sh", "args": ["-c", 'cat > "$0"', "/workspace/job.py"], "tty": False},
            {"type": "start", "command": "python3", "args": ["/workspace/job.py", "--fast"], "tty": False},
        ])

    def test_each_kind_of_file_runs_with_its_interpreter(self):
        d = tempfile.mkdtemp(dir=self.tmp.name)
        for f in ("a.sh", "b.mjs", "tool", "c.txt"):
            Path(d, f).write_text("x")

        def program(conn, start):
            conn.send({"type": "ready"})
            if start["args"][1:2] == ['cat > "$0"']:
                read_stdin(conn, lambda b: conn.exit(0))
            else:
                conn.exit(0)
        self.api.sockets[ATTACH] = program
        cases = [(["a.sh", "1"], "bash", ["/workspace/a.sh", "1"]),
                 (["b.mjs"], "node", ["/workspace/b.mjs"]),
                 (["tool", "-v"], "sh", ["-c", 'chmod +x "$0" && exec "$0" "$@"', "/workspace/tool", "-v"]),
                 (["python", "c.txt"], "python", ["/workspace/c.txt"])]
        for words, command, args in cases:
            self.api.conns.clear()
            code, _, err = self.cli("run", "--in", SID, *words, cwd=d)
            self.assertEqual(code, 0, err)
            self.assertEqual(len(self.starts()), 2, words)
            self.assertEqual(self.starts()[1], {"type": "start", "command": command, "args": args, "tty": False})

    def test_a_failed_upload_stops_before_the_run(self):
        job = Path(tempfile.mkdtemp(dir=self.tmp.name), "job.py")
        job.write_text("print(1)\n")

        def program(conn, start):
            conn.send({"type": "ready"})

            def done(b):
                conn.out("sh: Read-only file system\n", "stderr")
                conn.exit(2)
            read_stdin(conn, done)
        self.api.sockets[ATTACH] = program
        code, _, err = self.cli("run", "--in", SID, str(job))
        self.assertEqual(code, 1)
        self.assertRegex(err, r"Read-only file system\nCouldn't upload .*job\.py to /workspace/job\.py \(exit 2\)\.\n$")
        self.assertEqual(len(self.api.conns), 1)

    def test_a_missing_id_says_so_and_opens_nothing(self):
        self.api.routes[("GET", f"/v1/sandboxes/{SID}")] = ok(
            {"error": {"type": "not_found", "message": "No such sandbox.", "field": None, "retry_after_s": None}}, 404)
        self.api.routes[("GET", "/v1/sandboxes")] = ok({"sandboxes": []})
        self.assertEqual(self.cli("run", "--in", SID, "uname"), (1, b"", "No such sandbox.\n"))
        self.assertEqual(self.api.conns, [])

    def test_a_stopped_sandbox_is_resumed_first(self):
        self.api.routes[("GET", f"/v1/sandboxes/{SID}")] = ok({**BOX, "status": "stopped"})
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/resume")] = ok(BOX)
        self.assertEqual(self.cli("run", "--in", SID, "true"), (0, b"", f"Sandbox {SID} is stopped. Resuming it.\n{LEFT}"))
        self.assertEqual(self.calls(), [f"GET /v1/sandboxes/{SID}", f"POST /v1/sandboxes/{SID}/resume", f"GET {ATTACH}"])

    def test_an_http_error_on_the_upgrade_shows_the_message_and_a_redirect_is_not_followed(self):
        del self.api.sockets[ATTACH]
        self.api.routes[("GET", ATTACH)] = lambda req: (409, {}, {"error": {
            "type": "conflict", "message": f"Not running for {req['headers']['Authorization']}. Resume it first.",
            "field": None, "retry_after_s": None}})
        self.assertEqual(self.cli("run", "--in", SID, "true"), (1, b"", "Not running for Bearer [your key]. Resume it first.\n"))
        self.api.seen.clear()
        self.api.routes[("GET", ATTACH)] = ok(b"", 302, {"Location": "https://example.com/elsewhere"})
        self.assertEqual(self.cli("run", "--in", SID, "true"), (1, b"", "TensorFactory answered HTTP 302.\n"))
        self.assertEqual(len(self.api.seen), 2)

    def test_the_prompt_form_is_refused_before_any_call(self):
        self.assertEqual(self.cli("run", "--in", SID, "Review the code in /workspace"), (2, b"", (
            "run takes a file or a program.\n\n  Give OpenCode a task   tensorfactory sandbox run --keep opencode run '<task>'\n")))
        self.assertEqual(self.api.seen, [])

    def test_run_refuses_before_any_call_what_it_cannot_do(self):
        for args, message in (
                ([], "Without a terminal, run needs a file or a program.\n\n  For example   tensorfactory sandbox run job.py\n\n"
                     "See: tensorfactory sandbox --help\n"),
                (["--bg"], "--bg needs a file or a program to start."),
                (["--open", "omp", "job.py"], "run takes --open or a program, not both."),
                (["--open", "none"], "--open takes opencode, omp, pi or shell"),
                (["--in", "sleepy-otter", "--keep", "true"], "--in uses a sandbox you have, so it takes no --keep."),
                (["--keep", "--rm", "true"], "run takes --keep or --rm, not both."),
                (["--bg", "--rm", "true"], "--bg leaves the program running, so it takes no --rm."),
                (["--in", "sleepy-otter", "--rm", "true"], "--in uses a sandbox you have, so it takes no --rm."),
                (["--in", "sleepy-otter", "--size", "s", "true"], "--in uses a sandbox you have, so it takes no --size."),
                (["--sise", "s", "true"], "Unknown option '--sise'."),
                ([SID, "job.py"], f"{SID} is a sandbox, not a program.\n\n"
                                  f"  Run in it   tensorfactory sandbox run --in {SID} <file or program>\n")):
            code, _, err = self.cli("run", *args)
            self.assertEqual(code, 2, args)
            self.assertTrue(err.startswith(message), err)
        code, _, err = self.cli("create", "--", "job.py")
        self.assertEqual((code, err.split("\n")[:3]), (2, [
            "create takes options only (got 'job.py').", "", "  Run something   tensorfactory sandbox run <file or program>"]))
        self.assertEqual(self.api.seen, [])

    def test_a_command_takes_a_name_and_only_the_id_reaches_a_url(self):
        other = {**BOX, "id": "sbx_" + "1" * 32, "name": "../keys"}
        self.api.routes[("GET", "/v1/sandboxes")] = ok({"sandboxes": [other, OTTER]})
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = ok({**OTTER, "status": "stopped"})
        self.api.routes[("DELETE", f"/v1/sandboxes/{other['id']}")] = ok(other)
        code, out, _ = self.cli("stop", "sleepy-otter")
        self.assertEqual((code, out.split()), (0, [b"sleepy-otter", b"stopped"]))
        self.assertEqual(self.cli("run", "--in", "sleepy-otter", "true"), (0, b"", ""))
        self.assertEqual(self.cli("rm", "../keys")[0], 0)
        self.assertEqual(self.calls(), ["GET /v1/sandboxes", f"POST /v1/sandboxes/{SID}/stop", "GET /v1/sandboxes",
                                        f"GET {ATTACH}", "GET /v1/sandboxes", f"DELETE /v1/sandboxes/{other['id']}"])
        self.assertEqual(self.cli("get", "sleepy-ottre"), (
            1, b"", "You have no sandbox named sleepy-ottre.\n\n  See them   tensorfactory sandbox list\n"))
        self.api.routes[("GET", "/v1/sandboxes")] = ok({"sandboxes": [OTTER, {**other, "name": "sleepy-otter"}]})
        self.assertEqual(self.cli("rm", "sleepy-otter"), (
            1, b"", f"2 sandboxes are named sleepy-otter. Use an id: {SID} or {other['id']}\n"))
        # one that failed to start does not count while another has the name
        failed = {**other, "name": "sleepy-otter", "status": "failed"}
        self.api.routes[("GET", "/v1/sandboxes")] = ok({"sandboxes": [failed, OTTER]})
        self.api.routes[("DELETE", f"/v1/sandboxes/{SID}")] = ok(OTTER)
        self.assertEqual(self.cli("rm", "sleepy-otter")[0], 0)
        self.assertEqual(self.calls()[-1], f"DELETE /v1/sandboxes/{SID}")

    def test_run_bg_starts_the_program_and_says_how_to_go_into_it(self):
        d = tempfile.mkdtemp(dir=self.tmp.name)
        Path(d, "job.py").write_text("print(1)\n")
        self.api.routes[("POST", "/v1/sandboxes")] = ok({**OTTER, "idle_timeout_s": 3600}, 201)
        answer = {"exit_code": 0, "stdout": "", "stderr": "", "duration_ms": 1000, "truncated": False}
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/exec")] = ok(answer)

        def program(conn, start):
            conn.send({"type": "ready"})
            read_stdin(conn, lambda _: conn.exit(0))
        self.api.sockets[ATTACH] = program
        code, out, err = self.cli("run", "--bg", "--size", "s", "job.py", "--size", "9", cwd=d)
        self.assertEqual((code, out.split()), (0, [b"sleepy-otter"]), err)
        self.assertIn("job.py runs in the background in sandbox sleepy-otter.\n", err)
        self.assertIn("  Go into it         tensorfactory sandbox attach sleepy-otter\n"
                      "  Stop the sandbox   tensorfactory sandbox stop sleepy-otter\n\n", err)
        self.assertIn("It costs $0.135 an hour until it stops: when you stop it, or after 60 minutes with nobody", err)
        self.assertEqual(self.calls(), ["POST /v1/sandboxes", f"GET {ATTACH}", f"POST /v1/sandboxes/{SID}/exec"])
        self.assertEqual(body_json(self.api.seen[0]), {"size": "s", "idle_timeout_s": 3600})
        self.assertTrue(body_json(self.api.seen[2])["command"].endswith(" sh python3 /workspace/job.py --size 9"))
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/exec")] = ok({**answer, "stdout": "ended 5\nlast words\n"})
        self.api.routes[("DELETE", f"/v1/sandboxes/{SID}")] = ok(OTTER)
        code, out, err = self.cli("run", "--bg", "--idle", "60", "true", "a;", ";", "b;c")
        self.assertEqual((code, out), (5, b""))
        self.assertTrue(err.startswith("last words\ntrue has already ended, with exit code 5.\nDeleted sandbox sleepy-otter"), err)
        self.assertTrue(body_json(self.api.seen[4])["command"].endswith(r" sh true 'a\;' '\;' 'b;c'"))
        self.assertEqual(self.calls()[-1], f"DELETE /v1/sandboxes/{SID}")

    def test_run_bg_in_a_new_sandbox_deletes_it_only_when_the_program_failed_or_never_started(self):
        self.api.routes[("POST", "/v1/sandboxes")] = ok(BOX, 201)
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = self.api.routes[("DELETE", f"/v1/sandboxes/{SID}")] = ok(BOX)

        def exits(code, stdout=""):
            return ok({"exit_code": code, "stdout": stdout, "stderr": "no space", "duration_ms": 1, "truncated": False})
        unsure = ok({"error": {"type": "sandbox_unavailable", "message": "It may have run."}}, 503)
        for answer, status, message, end in (
                (exits(0, "ended 0\n"), 0, "nginx has already ended, with exit code 0.\n", STOPPED),
                (exits(0, "ended 4\n"), 4, "nginx has already ended, with exit code 4.\n", DELETED),
                (exits(0, "ended 137\n"), 137, "nginx was killed.\n", STOPPED),
                (exits(0, "ended \n"), 1, "nginx was killed.\n", STOPPED),
                (exits(126), 1, "Couldn't start nginx in the background: no space\n", DELETED),
                (exits(137), 1, "The start of nginx was cut off. It may run in the background.\n", STOPPED),
                (unsure, 1, "It may have run.\n", STOPPED)):
            self.api.routes[("POST", f"/v1/sandboxes/{SID}/exec")] = answer
            self.assertEqual(self.cli("run", "--bg", "nginx"), (status, b"", message + end))

    def test_run_deletes_only_for_the_exit_code_of_a_program_that_ended_by_itself_and_says_when_somebody_deleted_it(self):
        self.api.routes[("POST", "/v1/sandboxes")] = ok(BOX, 201)
        stop, delete = ("POST", f"/v1/sandboxes/{SID}/stop"), ("DELETE", f"/v1/sandboxes/{SID}")
        self.api.routes[stop] = self.api.routes[delete] = ok(BOX)
        for raw, status, end in ((0, 0, DELETED), (128, 128, DELETED), (129, 129, STOPPED), (137, 137, STOPPED),
                                 (143, 143, STOPPED), (-1, 1, STOPPED), (None, 1, STOPPED)):
            def program(conn, start, raw=raw):
                conn.send({"type": "ready"})
                conn.exit(raw)
            self.api.sockets[ATTACH] = program
            self.assertEqual(self.cli("run", "job"), (status, b"", CREATED + end), raw)

        def ended(conn, start):
            conn.send({"type": "ready"})
            conn.send({"type": "error", "message": "The connection to the sandbox ended."})
        self.api.sockets[ATTACH] = ended
        self.api.routes[stop] = ok({"error": {"type": "not_found", "message": "No such sandbox."}}, 404)
        self.api.routes[("GET", "/v1/sandboxes")] = ok({"sandboxes": []})
        self.assertEqual(self.cli("run", "job"), (
            1, b"", f"{CREATED}The connection to the sandbox ended.\nSandbox {SID} was deleted meanwhile.\n"))

    def test_a_sandbox_somebody_stopped_during_the_run_is_not_deleted_and_an_unreadable_file_makes_none(self):
        self.api.routes[("POST", "/v1/sandboxes")] = ok(BOX, 201)
        self.api.routes[("GET", f"/v1/sandboxes/{SID}")] = ok({**BOX, "status": "stopped"})
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = ok(
            {"error": {"type": "conflict", "message": "The sandbox is not running."}}, 409)

        def program(conn, start):
            conn.send({"type": "ready"})
            conn.send({"type": "error", "message": "The connection to the sandbox ended."})
        self.api.sockets[ATTACH] = program
        self.assertEqual(self.cli("run", "sleep", "600"),
                         (1, b"", f"{CREATED}The connection to the sandbox ended.\n{STOPPED}"))
        if os.name == "nt" or os.getuid() == 0:
            return
        job = Path(tempfile.mkdtemp(dir=self.tmp.name), "job.py")
        job.write_text("print(1)\n")
        job.chmod(0)
        self.api.seen.clear()
        self.assertEqual(self.cli("run", str(job)), (1, b"", f"Couldn't read {job}.\n"))
        self.assertEqual(self.api.seen, [])

    def test_run_bg_in_a_sandbox_without_tmux_says_so(self):
        self.api.routes[("GET", f"/v1/sandboxes/{SID}")] = self.api.routes[("DELETE", f"/v1/sandboxes/{SID}")] = ok(OTTER)
        self.api.routes[("POST", "/v1/sandboxes")] = ok(OTTER, 201)
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/exec")] = ok({"exit_code": 127, "stdout": "", "stderr": ""})
        message = "This sandbox was made before programs could run in the background. Make a new one.\n"
        code, out, err = self.cli("run", "--bg", "sleep", "60")
        self.assertEqual((code, out), (1, b""))
        self.assertTrue(err.startswith(f"{message}Deleted sandbox sleepy-otter"), err)
        self.assertEqual(self.cli("run", "--in", SID, "--bg", "sleep", "60"), (1, b"", message))

    @unittest.skipIf(os.name == "nt", "signals are POSIX only")
    def test_ctrl_c_in_run_bg_says_that_the_sandbox_it_resumed_runs_on(self):
        self.api.routes[("GET", f"/v1/sandboxes/{SID}")] = ok({**BOX, "status": "stopped"})
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/resume")] = ok(BOX)
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/exec")] = self.interrupt
        self.assertEqual(self.signalled("run", "--in", SID, "--bg", "sleep", "60"),
                         (130, f"Sandbox {SID} is stopped. Resuming it.\n{LEFT}"))

    def test_the_npm_package_sends_the_same_scripts(self):
        from tensorfactory import sandbox
        js = Path(__file__).parents[2].joinpath("npm", "lib", "sandbox.js").read_text(encoding="utf-8")
        self.assertIn("`" + sandbox.BACKGROUND.replace("\\", "\\\\") + "`", js)
        self.assertIn(f"const PACK = '{sandbox.PACK}';", js)
        self.assertIn(f"'{sandbox.NO_TMUX}'", js)
        self.assertIn("`" + sandbox.ATTACH[2].replace(sandbox.NO_TMUX, "${NO_TMUX}") + "`", js)

    def test_a_lost_connection_says_the_sandbox_may_still_run(self):
        def program(conn, start):
            conn.send({"type": "ready"})
            conn.out("half")
            time.sleep(0.05)
            conn.drop()
        self.api.sockets[ATTACH] = program
        self.assertEqual(self.cli("run", "--in", SID, "sleep", "100"), (1, b"half", (
            f"Connection lost. The sandbox may still be running.\n\n  Go back to it   tensorfactory sandbox ssh {SID}\n")))

    def test_pings_keep_a_quiet_program_alive_and_a_silent_server_is_a_lost_connection(self):
        def quiet(deaf):
            def program(conn, start):
                conn.deaf = deaf
                conn.send({"type": "ready"})
                threading.Timer(0.6, conn.exit, (5,)).start()
            self.api.sockets[ATTACH] = program
            ws = attach.open_socket(f"{self.api.url}/sandboxes/{SID}/attach", {"Authorization": f"Bearer {KEY}"}, 5)
            return attach.run(ws, {"type": "start", "command": "sleep"}, None, sys.stdout, sys.stderr)
        with mock.patch.object(attach, "PING_S", 0.05):
            self.assertEqual(quiet(False), ("exit", 5))
            self.assertIsNone(quiet(True))
        self.assertGreaterEqual(self.api.conns[0].pings, 5)
        self.assertEqual(self.api.conns[1].pings, 3)

    def test_without_a_tty_a_silent_program_gets_ping_frames_and_a_tty_session_none(self):
        def program(conn, start):
            conn.send({"type": "ready"})
            threading.Timer(0.5, conn.exit, (7,)).start()
        self.api.sockets[ATTACH] = program

        def silent(tty):
            ws = attach.open_socket(f"{self.api.url}/sandboxes/{SID}/attach", {"Authorization": f"Bearer {KEY}"}, 5)
            frame = {"type": "start", "command": "sleep", "tty": tty}
            if not tty:
                return attach.run(ws, frame, None, sys.stdout, sys.stderr)
            s = attach.Session(ws, sys.stdout, sys.stderr)
            s.start(frame)
            s.wait()
            return s.result

        def pings(n):
            return sum(m["type"] == "ping" for m in self.api.conns[n].frames)
        with mock.patch.object(attach, "HERE_S", 0.05):
            self.assertEqual(silent(False), ("exit", 7))
            self.assertEqual(silent(True), ("exit", 7))
        self.assertGreaterEqual(pings(0), 5)
        self.assertEqual(pings(1), 0, "a tty session sends no ping frame")

    def test_ten_megabytes_arrive_whole_through_a_stdout_nobody_reads_for_a_while(self):
        total = 10 * 1024 * 1024
        data = os.urandom(total)

        # The output goes out on its own thread, so the stand-in keeps reading frames while its writes wait.
        def send_all(conn):
            for i in range(0, total, 64 * 1024):
                conn.out(data[i:i + 64 * 1024])
            conn.exit(0)

        def program(conn, start):
            conn.send({"type": "ready"})
            threading.Thread(target=send_all, args=(conn,), daemon=True).start()
        self.api.sockets[ATTACH] = program
        child = subprocess.Popen([sys.executable, "-m", "tensorfactory", "sandbox", "run", "--in", SID, "cat", "big"],
                                 stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                 env=self.env())
        try:
            time.sleep(1)
            self.assertIsNone(child.poll(), "it waits while nothing is read")
            out, _ = child.communicate(timeout=60)
        finally:
            if child.poll() is None:
                child.kill()
                child.wait()
        self.assertEqual(child.returncode, 0)
        self.assertTrue(out == data, "the output arrives whole once it is read")
        self.assertEqual({m["type"] for m in self.api.conns[0].frames}, {"start", "close_stdin"},
                         "nothing answers the output")

    class FrameRecorder:
        """A stand-in socket for pump: records each stdin frame and when it was sent."""

        def __init__(self):
            self.frames, self.closed = [], False

        def stdin(self, data):
            self.frames.append((time.monotonic(), bytes(data)))

        def send(self, m):
            self.closed = self.closed or m["type"] == "close_stdin"

        def close(self):
            pass

    def test_without_a_tty_twenty_thousand_lines_arrive_whole_in_order_in_far_fewer_frames(self):
        lines = [f"line {i}\n".encode() for i in range(20_000)]
        left = list(reversed(lines))

        # One line a read, as a program that flushes after every line gives them to us, and more always on its way.
        def read(n):
            return left.pop() if left else b""
        ws = self.FrameRecorder()
        attach.pump(ws, read, lambda seconds: True)
        self.assertEqual(b"".join(data for _, data in ws.frames), b"".join(lines))
        self.assertTrue(ws.closed, "close_stdin after the last line")
        self.assertLess(len(ws.frames), 1000)
        self.assertTrue(all(len(data) <= 8192 for _, data in ws.frames), "no frame over 8 KiB")

    @unittest.skipIf(os.name == "nt", "select watches no pipe on Windows")
    def test_without_a_tty_one_lone_line_goes_at_once_with_the_input_still_open(self):
        r, w = os.pipe()
        ws = self.FrameRecorder()
        pump = threading.Thread(target=attach.pump, args=(ws, lambda n: os.read(r, n), attach.arriving(r)))
        pump.start()
        start = time.monotonic()
        os.write(w, b"only line\n")
        while not ws.frames and time.monotonic() - start < 5:
            time.sleep(0.002)
        os.close(w)
        pump.join(5)
        os.close(r)
        self.assertEqual([data for _, data in ws.frames], [b"only line\n"])
        self.assertLess(ws.frames[0][0] - start, 1)  # it waits 10 ms for more, a busy CI machine took 69
        self.assertTrue(ws.closed)

    def test_five_megabytes_of_input_reach_a_slow_program_with_never_more_than_one_mib_untaken(self):
        total = 5 * 1024 * 1024
        data = os.urandom(total)
        state = {"got": 0, "taken": 0, "most": 0, "done": False}
        parts = []

        # Takes 64 KiB every 10 ms.
        def take(conn):
            while not state["done"]:
                time.sleep(0.01)
                n = min(64 * 1024, state["got"] - state["taken"])
                if n > 0:
                    state["taken"] += n
                    conn.send({"type": "taken", "bytes": n})

        def program(conn, start):
            def on(m):
                if m["type"] == "stdin":
                    parts.append(base64.b64decode(m["data"]))
                    state["got"] += len(parts[-1])
                    state["most"] = max(state["most"], state["got"] - state["taken"])
                if m["type"] == "close_stdin":
                    state["done"] = True
                    conn.out(hashlib.sha256(b"".join(parts)).hexdigest())
                    conn.exit(0)
            conn.on(on)
            conn.send({"type": "ready"})
            threading.Thread(target=take, args=(conn,), daemon=True).start()
        self.api.sockets[ATTACH] = program
        code, out, err = self.cli("run", "--in", SID, "sha256sum", stdin=data)
        self.assertEqual(code, 0, err)
        self.assertEqual(out.decode(), hashlib.sha256(data).hexdigest())
        self.assertLessEqual(state["most"], 1024 * 1024)
        self.assertGreater(state["most"], 512 * 1024, "the window was used")

    def test_an_error_frame_shows_its_message(self):
        def program(conn, start):
            conn.send({"type": "error", "message": "The sandbox failed.\x1b[31m"})
            conn.frame(0x8, (1011).to_bytes(2, "big"))
        self.api.sockets[ATTACH] = program
        self.assertEqual(self.cli("run", "--in", SID, "true"), (1, b"", "The sandbox failed.[31m\n"))

    def test_create_without_a_terminal_prints_as_before_and_open_omp_adds_the_tool(self):
        self.api.routes[("POST", "/v1/sandboxes")] = ok(BOX, 201)
        code, out, err = self.cli("create", "--open", "omp")
        self.assertEqual(code, 0, err)
        self.assertIn(f"id         {SID}".encode(), out.splitlines())
        self.assertEqual(self.calls(), ["POST /v1/sandboxes"])
        self.assertEqual(body_json(self.api.seen[0]), {"tools": ["omp"]})
        code, _, err = self.cli("create", "--open", "vim")
        self.assertEqual(code, 2)
        self.assertIn("--open takes opencode, omp, pi, shell or none", err)

    def test_run_in_a_new_sandbox_deletes_it_also_when_the_program_fails_and_keep_stops_it(self):
        self.api.routes[("POST", "/v1/sandboxes")] = ok(BOX, 201)
        self.api.routes[("DELETE", f"/v1/sandboxes/{SID}")] = ok({**BOX, "status": "deleted"})
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = ok({**BOX, "status": "stopped"})

        def program(conn, start):
            conn.send({"type": "ready"})

            def done(b):
                conn.out(b.upper())
                conn.exit(3)
            read_stdin(conn, done)
        self.api.sockets[ATTACH] = program
        code, out, err = self.cli("run", "--size", "s", "tr", "a-z", "A-Z", stdin=b"quiet\n")
        self.assertEqual((code, out), (3, b"QUIET\n"))
        self.assertEqual(self.calls(), ["POST /v1/sandboxes", f"GET {ATTACH}", f"DELETE /v1/sandboxes/{SID}"])
        self.assertEqual(body_json(self.api.seen[0]), {"size": "s"})
        self.assertEqual(err, f"{CREATED}{DELETED}")
        code, _, err = self.cli("run", "--keep", "omp", "-p", "hi")
        self.assertEqual((code, err), (3, f"Created sandbox {SID}.\n{STOPPED}"))
        self.assertEqual(body_json(self.api.seen[3]), {"tools": ["omp"]})

    @unittest.skipIf(os.name == "nt", "signals are POSIX only")
    def test_a_signal_during_the_create_the_upload_or_the_run_stops_the_sandbox_first(self):
        d = tempfile.mkdtemp(dir=self.tmp.name)
        Path(d, "job.py").write_text("print(1)\n")
        for when, sig in (("create", signal.SIGINT), ("opening", signal.SIGINT), ("upload", signal.SIGINT),
                          ("upload", signal.SIGHUP), ("run", signal.SIGTERM), ("run", signal.SIGINT)):
            with self.subTest(when=when, sig=sig):
                self.api.seen.clear()

                def create(req, when=when, sig=sig):
                    if when == "create":
                        self.child.send_signal(sig)
                        time.sleep(0.2)  # the signal is there before the answer
                    return 201, {}, BOX

                def stop(req):
                    self.child.send_signal(signal.SIGTERM)  # a second signal does not end the stop
                    time.sleep(0.2)
                    return 200, {}, {**BOX, "status": "stopped"}

                def program(conn, start, when=when, sig=sig):
                    conn.send({"type": "ready"})
                    if start["command"] == "sh" and when == "run":
                        read_stdin(conn, lambda b: conn.exit(0))
                    else:
                        self.child.send_signal(sig)
                self.api.routes[("POST", "/v1/sandboxes")] = create
                self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = stop
                self.api.sockets[ATTACH] = program
                if when == "opening":
                    del self.api.sockets[ATTACH]
                    self.api.routes[("GET", ATTACH)] = self.interrupt
                code, text = self.signalled("run", "job.py", cwd=d)
                self.assertEqual(code, 128 + sig, text)
                attaches = {"create": 0, "opening": 1, "upload": 1, "run": 2}[when]
                self.assertEqual(self.calls(), ["POST /v1/sandboxes", *[f"GET {ATTACH}"] * attaches,
                                                f"POST /v1/sandboxes/{SID}/stop"])
                lines = [CREATED, "Stopping the sandbox. This can take a moment.\n"]
                self.assertEqual(text, "".join(lines[::-1] if when == "create" else lines) + STOPPED)

    def interrupt(self, req, answer=(503, {}, {})):
        """A route that sends the command SIGINT, and answers later"""
        self.child.send_signal(signal.SIGINT)
        time.sleep(0.4)
        return answer

    @unittest.skipIf(os.name == "nt", "signals are POSIX only")
    def test_ctrl_c_says_how_to_find_a_created_sandbox_and_that_a_resumed_one_runs_on(self):
        self.api.routes[("POST", "/v1/sandboxes")] = lambda req: self.interrupt(req, (201, {}, BOX))
        self.assertEqual(self.signalled("create"), (
            130, "The sandbox may still be starting.\n\n  Check it   tensorfactory sandbox list\n"))
        resume = ("POST", f"/v1/sandboxes/{SID}/resume")
        self.api.routes[("GET", f"/v1/sandboxes/{SID}")] = ok({**BOX, "status": "stopped"})
        for when in ("resume", "opening", "run"):
            self.api.routes[resume] = ok(BOX)
            self.api.sockets.clear()
            if when == "resume":
                self.api.routes[resume] = lambda req: self.interrupt(req, (200, {}, BOX))
            elif when == "opening":
                self.api.routes[("GET", ATTACH)] = self.interrupt
            else:
                self.api.sockets[ATTACH] = lambda conn, start: self.interrupt(conn.send({"type": "ready"}))
            want = LEFT.replace("runs", "may still run") if when == "resume" else LEFT
            self.assertEqual(self.signalled("run", "--in", SID, "sleep", "99"),
                             (130, f"Sandbox {SID} is stopped. Resuming it.\n{want}"), when)

    @unittest.skipIf(os.name == "nt", "a closed pipe reads differently there")
    def test_an_output_closed_early_still_stops_the_sandbox(self):
        self.api.routes[("POST", "/v1/sandboxes")] = ok(BOX, 201)
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = ok({**BOX, "status": "stopped"})

        def program(conn, start):
            conn.send({"type": "ready"})
            try:
                for _ in range(200):
                    conn.out("line\n")
                    time.sleep(0.02)
            except OSError:
                pass
        self.api.sockets[ATTACH] = program
        self.assertEqual(self.signalled("run", "yes", close_at_output=True), (
            1, f"{CREATED}Stopping the sandbox. This can take a moment.\n{STOPPED}"))

    @unittest.skipIf(os.name == "nt", "a pty is POSIX only")
    def test_a_terminal_closed_during_run_with_a_program_stops_the_sandbox_and_exits_129(self):
        import pty
        started = threading.Event()
        self.api.routes[("POST", "/v1/sandboxes")] = ok(BOX, 201)
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = ok({**BOX, "status": "stopped"})

        def program(conn, start):
            conn.send({"type": "ready"})
            conn.out("some output\r\n")
            started.set()
        self.api.sockets[ATTACH] = program
        env = self.env()
        pid, fd = pty.fork()
        if pid == 0:
            os.execvpe(sys.executable, [sys.executable, "-m", "tensorfactory", "sandbox", "run", "sleep", "99"], env)
        self.assertTrue(started.wait(20))
        time.sleep(0.3)
        os.close(fd)
        self.assertEqual(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]), 129)
        self.assertEqual(self.calls()[-1], f"POST /v1/sandboxes/{SID}/stop")

    def test_a_program_that_cannot_start_in_a_sandbox_this_command_resumed_says_that_it_runs(self):
        refused = ok({"error": {"type": "sandbox_unavailable", "message": "Sandboxes are not available right now."}}, 503)
        state = {}

        def get(req):
            return (500, {}, {}) if state["now"] == "gone" else (200, {}, {**BOX, "status": state["now"]})

        def resume(req):
            state["now"] = state["after"]
            return 200, {}, BOX
        self.api.sockets.clear()
        self.api.routes[("GET", ATTACH)] = refused
        self.api.routes[("GET", f"/v1/sandboxes/{SID}")] = get
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/resume")] = resume
        resumed, why = f"Sandbox {SID} is stopped. Resuming it.\n", "Sandboxes are not available right now.\n"
        for before, after, want in (("stopped", "running", resumed + why + LEFT), ("running", None, why),
                                    ("stopped", "gone", resumed + why + LEFT.replace("runs", "may still run")),
                                    ("stopped", "failed", resumed + why)):
            state.update(now=before, after=after)
            code, _, err = self.cli("run", "--in", SID, "true")
            self.assertEqual((code, err), (1, want))

    def test_run_in_a_new_sandbox_only_stops_it_after_a_lost_connection(self):
        self.api.routes[("POST", "/v1/sandboxes")] = ok(BOX, 201)
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = ok({**BOX, "status": "stopped"})
        self.api.sockets[ATTACH] = lambda conn, start: conn.drop()
        code, _, err = self.cli("run", "true")
        self.assertEqual(code, 1)
        self.assertRegex(err, r"^Created sandbox .*\nConnection lost\.(.*\n)+Stopped sandbox ")
        self.assertEqual(self.calls()[-1], f"POST /v1/sandboxes/{SID}/stop")

    def test_ssh_needs_a_terminal_and_json_goes_with_neither(self):
        code, _, err = self.cli("ssh", SID)
        self.assertEqual(code, 2)
        self.assertTrue(err.startswith(
            f"ssh needs a terminal.\n\n  Without one   tensorfactory sandbox run --in {SID} <file or program>\n"), err)
        self.assertEqual(self.cli("run", "--json", "true")[0], 2)
        self.assertTrue(self.cli("attach", SID)[2].startswith("attach needs a terminal."))
        self.assertEqual(self.api.seen, [])

    def test_without_termios_a_live_terminal_names_the_npm_package(self):
        import contextlib
        import io
        from unittest import mock

        from tensorfactory import attach, sandbox
        self.api.routes[("POST", "/v1/sandboxes")] = ok(BOX, 201)
        out, err = io.StringIO(), io.StringIO()
        env = {"TENSORFACTORY_API_KEY": KEY, "TENSORFACTORY_BASE_URL": self.api.url, "TF_CMD": "tf"}
        with mock.patch.object(attach, "LIVE", False), mock.patch.object(sandbox, "is_terminal", lambda: True), \
                mock.patch.dict(os.environ, env), contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            ssh = sandbox.main(["ssh", SID])
            create = sandbox.main(["create"])
        line = f"A live terminal from Windows needs the npm package.\n\n  Run   npx tensorfactory sandbox ssh {SID}\n"
        self.assertEqual((ssh, create), (1, 0))
        self.assertIn(f"id         {SID}\n", out.getvalue())
        note = f"tensorfactory: note: TENSORFACTORY_BASE_URL is {self.api.url}, so your API key is sent there.\n"
        self.assertEqual(err.getvalue().replace(note, ""), line + line)
        self.assertEqual(self.calls(), ["POST /v1/sandboxes"])

    def ssh_in_pty(self, *args, type_at=b"hello from the sandbox", term="xterm-256color", keys=(b"\x03",)):
        """Runs `sandbox ssh` (or `args`) in a real pty, 24x80, from a shell that saves `stty -a` before and after. The
        driver types Ctrl-C once `type_at` shows, and resizes to 50x132 once "ctrl-c reached" shows.
        Answers the exit status, all the pty showed, whether raw mode was on, and whether the terminal's modes came back
        as they were."""
        import fcntl
        import pty
        import select
        import struct
        import termios

        d = tempfile.mkdtemp(dir=self.tmp.name)
        before, after = str(Path(d, "before")), str(Path(d, "after"))
        script = 'trap : INT; stty -a > "$1"; f="$2"; shift 2; "$@"; echo "exit=$?"; stty -a > "$f"'
        env = {**self.env(), "TERM": term}

        def size(fd, rows, cols):
            fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))

        pid, fd = pty.fork()
        if pid == 0:
            size(0, 24, 80)
            os.execvpe("sh", ["sh", "-c", script, "sh", before, after, sys.executable, "-m", "tensorfactory", "sandbox",
                              *(args or ("ssh", SID))], env)
        out, step, end, raw = b"", 0, time.time() + 30, False
        while time.time() < end:
            r, _, _ = select.select([fd], [], [], 0.2)
            if r:
                try:
                    data = os.read(fd, 4096)
                except OSError:
                    break
                if not data:
                    break
                out += data
            if step == 0 and type_at in out:
                time.sleep(0.3)
                raw = not termios.tcgetattr(fd)[3] & (termios.ICANON | termios.ECHO | termios.ISIG)
                for key in keys:
                    os.write(fd, key)
                    time.sleep(0.2)
                step = 1
            if step == 1 and b"ctrl-c reached" in out:
                size(fd, 50, 132)
                step = 2
        _, status = os.waitpid(pid, 0)
        os.close(fd)
        # The size line differs by the resize. macOS sets PENDIN for a moment whenever canonical mode comes back.
        modes = [re.sub(r"-?pendin", "", Path(f).read_text().split("\n", 1)[1]) for f in (before, after)]
        return os.WEXITSTATUS(status), out.decode("utf-8", "replace"), raw, modes[0] == modes[1]

    @unittest.skipIf(os.name == "nt", "a pty is POSIX only")
    def test_ssh_in_a_real_terminal(self):
        seen_stdin = []

        def program(conn, start):
            conn.send({"type": "ready"})
            conn.out("hello from the sandbox\r\n")

            def on(m):
                if m["type"] == "stdin":
                    b = base64.b64decode(m["data"])
                    seen_stdin.append(b)
                    if b"\x03" in b:
                        conn.out("ctrl-c reached\r\n")
                if m["type"] == "resize":
                    conn.exit(0)
            conn.on(on)
        self.api.sockets[ATTACH] = program
        status, text, raw, restored = self.ssh_in_pty()
        self.assertEqual(status, 0, text)
        self.assertNotIn(KEY, text)
        self.assertTrue(raw, "raw mode while the program runs")
        self.assertIn("ctrl-c reached", text)
        self.assertIn("exit=0", text)
        self.assertIn(f"Sandbox {SID} runs until it is idle for 5 minutes.\n\n"
                      f"  Stop it now     tensorfactory sandbox stop {SID}\n"
                      f"  Open it again   tensorfactory sandbox ssh {SID}\nexit=0", text.replace("\r", ""))
        frames = self.api.conns[0].frames
        self.assertEqual(frames[0], {"type": "start", "command": "bash", "args": ["-l"], "tty": True,
                                     "term": "xterm-256color", "rows": 24, "cols": 80})
        self.assertIn(b"\x03", seen_stdin, "the Ctrl-C key went at once, in a frame of its own")
        self.assertIn({"type": "resize", "rows": 50, "cols": 132}, frames)
        self.assertTrue(restored, "the terminal is put back as it was")
        self.assertNotIn(RESET, text, "a program that exits by itself cleans up its own screen")

    @unittest.skipIf(os.name == "nt", "a pty is POSIX only")
    def test_create_in_a_terminal_that_cannot_open_it_says_that_the_sandbox_runs(self):
        self.api.sockets.clear()
        self.api.routes[("GET", ATTACH)] = ok({"error": {"type": "not_found", "message": "No such endpoint."}}, 404)
        self.api.routes[("GET", "/v1/sandboxes")] = ok({"sandboxes": [BOX]})
        self.api.routes[("POST", "/v1/sandboxes")] = ok(BOX, 201)
        _, text, _, _ = self.ssh_in_pty("create")
        self.assertIn(f"No such endpoint.\n{LEFT}exit=1", text.replace("\r", ""))

    @unittest.skipIf(os.name == "nt", "a pty is POSIX only")
    def test_run_opens_opencode_and_attach_goes_into_the_background_program(self):
        def program(conn, start):
            conn.send({"type": "ready"})
            conn.exit(0)
        self.api.sockets[ATTACH] = program
        self.api.routes[("POST", "/v1/sandboxes")] = ok(OTTER, 201)
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = ok({**OTTER, "status": "stopped"})
        _, text, _, _ = self.ssh_in_pty("run", type_at=b"nobody types")
        self.assertIn("name   sleepy-otter\nprice  $0.135 an hour\n"
                      "Opening OpenCode. When you leave it, the sandbox stops. Its files stay until it is deleted.\n",
                      text.replace("\r", ""))
        stopped = STOPPED.replace(f"ssh {SID}", "run --in sleepy-otter").replace(SID, "sleepy-otter")
        self.assertIn(f"{stopped}exit=0", text.replace("\r", ""))
        self.assertEqual(self.api.conns[0].frames[0]["command"], "opencode")
        self.assertEqual(self.calls()[0], "GET /v1/sandbox-settings")
        self.assertEqual(body_json(self.api.seen[1]), {})
        self.assertEqual(self.calls()[-1], f"POST /v1/sandboxes/{SID}/stop")
        _, text, _, _ = self.ssh_in_pty("run", "pi", type_at=b"nobody types", term="xterm-ghostty")
        frame = self.api.conns.pop().frames[0]
        self.assertEqual((frame["command"], frame["tty"], frame["term"]), ("pi", True, "xterm-256color"))
        self.assertEqual(body_json(self.api.seen[5]), {"tools": ["pi"]})
        self.assertIn("  Open it     tensorfactory sandbox run --in sleepy-otter --open pi\n", text.replace("\r", ""))
        self.api.routes[("GET", "/v1/sandboxes")] = ok({"sandboxes": [{**OTTER, "status": "stopped"}]})
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/resume")] = ok(OTTER)
        _, text, _, _ = self.ssh_in_pty("attach", "sleepy-otter", type_at=b"nobody types")
        self.assertIn("Sandbox sleepy-otter is stopped. Resuming it.\n", text.replace("\r", ""))
        self.assertIn("  Open it again   tensorfactory sandbox attach sleepy-otter\nexit=0", text.replace("\r", ""))
        self.assertTrue(self.api.conns[1].frames[0]["args"][1].endswith("exec tmux -u attach -t =bg"))

    @unittest.skipIf(os.name == "nt", "a pty is POSIX only")
    def test_the_accounts_settings_choose_what_opens_and_whether_leaving_deletes_and_an_option_wins(self):
        ended = [0]

        def program(conn, start):
            conn.send({"type": "ready"})
            conn.exit(ended[0])
        settings = ("GET", "/v1/sandbox-settings")
        mine = {"on_exit": "delete", "open": "pi", "size": "s", "idle_timeout_s": 900}
        self.api.sockets[ATTACH] = program
        self.api.routes[settings] = ok(mine)
        self.api.routes[("POST", "/v1/sandboxes")] = ok(OTTER, 201)
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = ok({**OTTER, "status": "stopped"})
        self.api.routes[("DELETE", f"/v1/sandboxes/{SID}")] = ok({**OTTER, "status": "deleted"})
        stop, delete = f"POST /v1/sandboxes/{SID}/stop", f"DELETE /v1/sandboxes/{SID}"

        def left(*args, code=0):
            """What `args` opened, the create's body, the call that ended it and what was printed"""
            ended[0] = code
            self.api.seen.clear()
            _, text, _, _ = self.ssh_in_pty(*args, type_at=b"nobody types")
            made = next(q for q in self.api.seen if q["method"] == "POST" and q["path"] == "/v1/sandboxes")
            return self.api.conns.pop().frames[0]["command"], body_json(made), self.calls()[-1], text.replace("\r", "")
        opened, body, end, text = left("run")
        self.assertEqual((opened, body, end), ("pi", {"tools": ["pi"]}, delete))
        self.assertIn("When you leave it, the sandbox and its files are deleted. To keep them: --keep\n", text)
        self.assertIn("Deleting sandbox sleepy-otter.\nDeleted sandbox sleepy-otter and its files.\nexit=0", text)
        killed = left("run", code=137)
        self.assertEqual(killed[2], stop, "a killed program never deletes")
        self.assertIn("Not deleting sandbox sleepy-otter, because the program ended with code 137.\nStopped sandbox sleepy-otter.", killed[3])
        self.assertEqual(left("run", "--keep")[2], stop)
        self.assertEqual(left("run", "--open", "opencode")[:3], ("opencode", {}, delete))
        self.assertEqual(left("create")[::2], ("pi", stop), "create follows what opens, and never deletes")
        self.api.routes[("DELETE", f"/v1/sandboxes/{SID}")] = ok({"error": {"type": "x", "message": "Not now."}}, 503)
        self.assertIn("Couldn't delete sandbox sleepy-otter: Not now.\nIt may still run, and is charged until it is idle for "
                      "5 minutes.\n\n  Delete it   tensorfactory sandbox rm sleepy-otter\nexit=1", left("run")[3])
        self.api.routes[("DELETE", f"/v1/sandboxes/{SID}")] = ok({**OTTER, "status": "deleted"})
        self.api.routes[settings] = ok({**mine, "on_exit": "stop", "open": "opencode"})
        self.assertEqual(left("run", "--rm")[2], delete)
        # one that can't be read, or that this version doesn't know, is ours: a stop loses nothing
        for answer in (ok({"error": {"type": "x", "message": "No."}}, 503), ok({"on_exit": "later", "open": "vim"}),
                       ok({"open": ["pi"]}), ok([1]), ok(b'"delete"'), ok(b"1")):
            self.api.routes[settings] = answer
            self.assertEqual(left("run")[:3], ("opencode", {}, stop))

    @unittest.skipIf(os.name == "nt", "a pty is POSIX only")
    def test_a_closed_window_never_deletes_also_when_the_shell_ignores_hup(self):
        import pty
        import select
        ready = threading.Event()

        def program(conn, start):
            # a program that ends well as soon as its input does
            conn.on(lambda m: conn.exit(0) if m["type"] == "close_stdin" else None)
            conn.send({"type": "ready"})
            ready.set()
        self.api.sockets[ATTACH] = program
        self.api.routes[("POST", "/v1/sandboxes")] = ok(OTTER, 201)
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = ok({**OTTER, "status": "stopped"})
        self.api.routes[("DELETE", f"/v1/sandboxes/{SID}")] = ok({**OTTER, "status": "deleted"})
        pid, fd = pty.fork()
        if pid == 0:
            os.execvpe("sh", ["sh", "-c", 'trap "" HUP; "$@"; :', "sh", sys.executable, "-m", "tensorfactory", "sandbox", "run",
                              "--rm", "--open", "opencode"], {**self.env(), "TERM": "xterm"})
        end = time.time() + 20
        while not ready.is_set() and time.time() < end:  # setting raw mode waits until its output is read
            if select.select([fd], [], [], 0.05)[0]:
                os.read(fd, 4096)
        self.assertTrue(ready.is_set())
        time.sleep(0.5)
        os.close(fd)
        os.waitpid(pid, 0)
        self.assertNotIn(f"DELETE /v1/sandboxes/{SID}", self.calls())

    @unittest.skipIf(os.name == "nt", "a pty is POSIX only")
    def test_leaving_opencode_does_not_wait_for_a_slow_stop_and_says_when_a_stop_was_refused(self):
        def program(conn, start):
            conn.send({"type": "ready"})
            conn.exit(0)

        def slow(req):
            time.sleep(8)
            return 200, {}, OTTER
        self.api.sockets[ATTACH] = program
        self.api.routes[("POST", "/v1/sandboxes")] = ok(OTTER, 201)
        self.api.routes[("GET", f"/v1/sandboxes/{SID}")] = ok(OTTER)
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = slow
        began = time.time()
        # OpenCode is gone when the first Ctrl-C arrives here, as with the second of two quick ones
        _, text, _, _ = self.ssh_in_pty("run", type_at=b"until it is deleted.")
        self.assertLess(time.time() - began, 5.5, "back before the stop is answered")
        self.assertRegex(text.replace("\r", ""), r"\^CStopping sandbox sleepy-otter\. This can take a minute\.\n\n  Open it (.*\n)+"
                                                 r"If the stop fails, it stops by itself after 5 minutes idle\.\nexit=0")
        self.api.routes[("GET", f"/v1/sandboxes/{SID}")] = ok({**OTTER, "status": "stopped"})
        _, text, _, _ = self.ssh_in_pty("run", type_at=b"nobody types")
        self.assertRegex(text.replace("\r", ""), r"Stopped sandbox sleepy-otter\.\n(.*\n)+.*after it was made\.\nexit=0")
        # the network is gone: nothing says that the stop was ever asked for
        self.api.routes[("GET", f"/v1/sandboxes/{SID}")] = slow
        _, text, _, _ = self.ssh_in_pty("run", type_at=b"nobody types")
        self.assertRegex(text.replace("\r", ""), r"Sandbox sleepy-otter may still be running: .*\n\n"
                                                 r"  Stop it   tensorfactory sandbox stop sleepy-otter\nexit=1")
        self.assertNotRegex(text, "Stopping|Stopped")
        self.api.routes[("GET", f"/v1/sandboxes/{SID}")] = ok(OTTER)
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = ok({**OTTER, "status": "failed", "error": "lost"})
        _, text, _, _ = self.ssh_in_pty("run", type_at=b"nobody types")
        self.assertRegex(text, r"Sandbox sleepy-otter is lost, and its files with it\.\r?\nexit=1")
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = ok({"error": {"type": "x", "message": "Not now."}}, 503)
        _, text, _, _ = self.ssh_in_pty("run", type_at=b"nobody types")
        self.assertIn("Couldn't stop sandbox sleepy-otter: Not now.\n\n  Stop it   tensorfactory sandbox stop sleepy-otter\nexit=1",
                      text.replace("\r", ""))

    @unittest.skipIf(os.name == "nt", "a pty is POSIX only")
    def test_run_in_opens_opencode_and_stops_the_sandbox_only_when_it_had_to_resume_it(self):
        def program(conn, start):
            conn.send({"type": "ready"})
            conn.exit(0)
        self.api.sockets[ATTACH] = program
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/resume")] = ok(OTTER)
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = ok({**OTTER, "status": "stopped"})
        for status, want in (("running", "Sandbox sleepy-otter runs until it is idle for 5 minutes."),
                             ("stopped", "Stopped sandbox sleepy-otter.")):
            self.api.routes[("GET", "/v1/sandboxes")] = ok({"sandboxes": [{**OTTER, "status": status}]})
            _, text, _, _ = self.ssh_in_pty("run", "--in", "sleepy-otter", type_at=b"nobody types")
            self.assertIn(want, text)
            self.assertEqual(self.calls()[-1].endswith("/stop"), status == "stopped")

    def test_ctrl_z_is_taken_out_of_each_read_beside_other_keys_and_never_out_of_a_paste(self):
        from tensorfactory import attach
        for reads, want in (
                ([b"a\x1ab"], [b"ab"]),
                ([b"\x1b\x1a", b"\x1b", b"x\x1b\x1ay"], [b"", b"\x1b", b"xy"]),
                ([b"\x1b[<0;9;9M\x1a", b"\x1a"], [b"\x1b[<0;9;9M", b""]),
                ([b"\x1b[122;5u\x1b[122;5:3uq\x1b[27;5;122~"], [b"q"]),
                ([b"\x1b[122;1uz\x1b[121;5u"], [b"\x1b[122;1uz\x1b[121;5u"]),
                ([b"\x1a\x1b[200~x\x1ay\x1b[201~\x1az"], [b"\x1b[200~x\x1ay\x1b[201~z"]),
                ([b"\x1b[200~x\x1a", b"y\x1a\x1b[20", b"1~\x1az"], [b"\x1b[200~x\x1a", b"y\x1a\x1b[20", b"1~z"]),
                ([b"\x1b[20", b"0~\x1a\x1b[201~\x1a"], [b"\x1b[20", b"0~\x1a\x1b[201~"]),
                ([b"caf\xc3\xa9\x1a"], [b"caf\xc3\xa9"])):
            typed = attach.without_ctrl_z()
            self.assertEqual([typed(r) for r in reads], want)

    def test_a_wait_ends_after_its_seconds_in_all_whatever_the_work_does(self):
        from tensorfactory import sandbox
        began = time.time()
        with self.assertRaises(sandbox.Exit) as e:
            sandbox.within(0.2, lambda: time.sleep(5))
        self.assertTrue(e.exception.late and time.time() - began < 2)
        self.assertEqual(sandbox.within(2, lambda: 7), 7)
        with self.assertRaises(ZeroDivisionError):
            sandbox.within(2, lambda: 1 / 0)

    @unittest.skipIf(os.name == "nt", "a pty is POSIX only")
    def test_ctrl_z_goes_to_a_shell_but_not_to_opencode(self):
        for args, want in ((("ssh", SID), b"\x1a\x1b[122;5uz\x03"), (("ssh", SID, "--", "opencode"), b"z\x03")):
            typed = []

            def program(conn, start, typed=typed):
                conn.send({"type": "ready"})
                conn.out("hello from the sandbox\r\n")

                def on(m):
                    if m["type"] == "stdin":
                        typed.append(base64.b64decode(m["data"]))
                        if b"\x03" in typed[-1]:
                            conn.exit(0)
                conn.on(on)
            self.api.sockets[ATTACH] = program
            self.ssh_in_pty(*args, keys=(b"\x1a", b"\x1b[122;5u", b"z", b"\x03"))
            self.assertEqual(b"".join(typed), want)

    @unittest.skipIf(os.name == "nt", "a pty is POSIX only")
    def test_ctrl_c_while_create_opens_the_terminal_says_that_the_sandbox_runs(self):
        def hang(req):
            time.sleep(2)
            return 503, {}, {}
        self.api.sockets.clear()
        self.api.routes[("GET", ATTACH)] = hang
        self.api.routes[("POST", "/v1/sandboxes")] = ok(BOX, 201)
        _, text, _, _ = self.ssh_in_pty("create", type_at=b"until it is deleted.")
        self.assertTrue(text.replace("\r", "").endswith(f"{LEFT}exit=130\n"), text)

    @unittest.skipIf(os.name == "nt", "a pty is POSIX only")
    def test_a_cut_connection_undoes_what_the_program_did_to_the_screen(self):
        def program(conn, start):
            conn.send({"type": "ready"})
            conn.out("\x1b[?1049h\x1b[?25lhello from the sandbox")
            time.sleep(0.3)
            conn.drop()
        self.api.sockets[ATTACH] = program
        _, text, _, restored = self.ssh_in_pty(type_at=b"nobody types")
        self.assertRegex(text.replace("\r", ""), r"Connection lost\.(.*\n)+exit=1")
        self.assertTrue(0 < text.find(RESET) < text.find("Connection lost"), "before the message")
        self.assertTrue(restored)

    @unittest.skipIf(os.name == "nt", "a pty is POSIX only")
    def test_a_live_terminal_ended_for_idleness_says_how_to_open_it_again(self):
        message = "Nothing was sent or received for 60 seconds, so the connection was closed."

        def program(conn, start):
            conn.send({"type": "ready"})
            conn.out("hello from the sandbox\r\n")
            time.sleep(0.3)
            conn.send({"type": "error", "message": message})
            conn.frame(0x8, (1011).to_bytes(2, "big"))
        self.api.sockets[ATTACH] = program
        status, text, _, restored = self.ssh_in_pty(type_at=b"nobody types")
        self.assertEqual(status, 0, text)
        self.assertIn(f"{message}\nA sandbox stops when it is idle for 5 minutes.\n\n"
                      f"  Stop it now     tensorfactory sandbox stop {SID}\n"
                      f"  Open it again   tensorfactory sandbox ssh {SID}\nexit=1", text.replace("\r", ""))
        self.assertTrue(restored, "the terminal is put back first")
        self.assertTrue(0 < text.find(RESET) < text.find(message), "and so is the screen")

    def packs(self, box, **env):
        """The stand-in runs cp's script with a real sh and tar, `box` in place of /workspace."""
        def program(conn, start):
            conn.send({"type": "ready"})
            flag, script, remote = start["args"]
            x = subprocess.run([start["command"], flag, script, remote.replace("/workspace", str(box))],
                               capture_output=True, env={**os.environ, "COPYFILE_DISABLE": "1", **env}, check=False)
            for i in range(0, len(x.stdout), 65536):
                conn.out(x.stdout[i:i + 65536])
            if x.stderr:
                conn.out(x.stderr, "stderr")
            conn.exit(x.returncode)
        return program

    @staticmethod
    def tarball(*entries):
        """A .tar.gz of (name, kind, text or link target[, mode]) entries, for archives no honest tar makes."""
        out = io.BytesIO()
        with tarfile.open(fileobj=out, mode="w:gz") as t:
            for name, kind, text, *mode in entries:
                info = tarfile.TarInfo(name)
                info.type, info.mode = kind, mode[0] if mode else 0o755
                if kind == tarfile.SYMTYPE:
                    info.linkname = str(text)
                data = text if kind == tarfile.REGTYPE else b""
                info.size = len(data)
                t.addfile(info, io.BytesIO(data))
        return out.getvalue()

    @staticmethod
    def sends(data, code=0):
        """The stand-in sends `data` as what the sandbox packed, then ends with `code`."""
        def program(conn, start):
            conn.send({"type": "ready"})
            conn.out(data)
            conn.exit(code)
        return program

    def folder(self):
        return Path(tempfile.mkdtemp(dir=self.tmp.name))

    @unittest.skipIf(os.name == "nt", "a real sh")
    def test_cp_brings_a_folder_or_a_file_as_it_is_and_never_over_something_there(self):
        box, cwd, big = self.folder(), self.folder(), os.urandom(3 * 1024 * 1024)
        (box / "-my results/deep").mkdir(parents=True)
        (box / "-my results/deep/big.bin").write_bytes(big)
        (box / "-my results/go.sh").write_text("echo go\n")
        (box / "-my results/go.sh").chmod(0o755)
        (box / "-my results/latest").symlink_to("deep/big.bin")
        (box / "link").symlink_to("-my results")
        self.api.sockets[ATTACH] = self.packs(box)
        self.assertEqual(self.cli("cp", f"{SID}:-my results/", cwd=cwd), (0, b"Saved -my results\n", ""))
        self.assertEqual((cwd / "-my results/deep/big.bin").read_bytes(), big)
        self.assertEqual((cwd / "-my results/go.sh").stat().st_mode & 0o777, 0o755)
        self.assertEqual(os.readlink(cwd / "-my results/latest"), "deep/big.bin")
        self.assertEqual(self.starts()[0]["args"][2:], ["/workspace/-my results"])

        # one file, by its full path, under a new name; then a link, into a folder that is there
        code, _, err = self.cli("cp", f"{SID}:/workspace/-my results/go.sh", "mine.sh", cwd=cwd)
        self.assertEqual((code, (cwd / "mine.sh").read_text()), (0, "echo go\n"), err)
        (cwd / "out").mkdir()
        self.assertEqual(self.cli("cp", f"{SID}:link", "out", cwd=cwd), (0, b"Saved out/link\n", ""))
        self.assertFalse((cwd / "out/link").is_symlink(), "what the link points to, not the link")

        self.api.seen.clear()
        (cwd / "mine.sh").write_text("changed by me\n")
        code, _, err = self.cli("cp", f"{SID}:go.sh", "mine.sh", cwd=cwd)
        self.assertEqual(code, 1)
        self.assertRegex(err, r"mine\.sh is there already\. Name another place, or move it away\.\n$")
        self.assertRegex(self.cli("cp", f"{SID}:go.sh", "no/such/place", cwd=cwd)[2], r"^There is no folder .*such\.\n$")
        self.assertEqual(self.api.seen, [], "both are known before anything is asked")
        self.assertEqual((cwd / "mine.sh").read_text(), "changed by me\n")
        self.assertEqual(sorted(os.listdir(cwd)), ["-my results", "mine.sh", "out"], "nothing else is left")

    def test_cp_starts_a_stopped_sandbox_and_stops_it_again_also_when_the_copy_fails(self):
        self.api.routes[("GET", f"/v1/sandboxes/{SID}")] = ok({**BOX, "status": "stopped"})
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/resume")] = ok(BOX)
        self.api.routes[("POST", f"/v1/sandboxes/{SID}/stop")] = ok({**BOX, "status": "stopped"})
        self.api.sockets[ATTACH] = self.sends(self.tarball(("a.txt", tarfile.REGTYPE, b"hi")))
        cwd = self.folder()
        code, out, err = self.cli("cp", f"{SID}:a.txt", cwd=cwd)
        resumed = f"Sandbox {SID} is stopped. Resuming it.\n{STOPPED}"
        self.assertEqual((code, out.split(), err), (0, [b"Saved", b"a.txt"], resumed))
        self.assertEqual((cwd / "a.txt").read_bytes(), b"hi")
        self.assertEqual([c.split(SID)[1] for c in self.calls()], ["", "/resume", "/attach", "/stop"])
        self.api.sockets[ATTACH] = self.sends(b"", 66)
        self.assertEqual(self.cli("cp", f"{SID}:b.txt", cwd=cwd),
                         (1, b"", f"{resumed}There is no /workspace/b.txt in sandbox {SID}.\n"))

    @unittest.skipUnless(sys.platform == "linux", "elsewhere tar has a fixed place")
    def test_cp_starts_nothing_that_costs_when_this_computer_has_no_tar(self):
        self.api.routes[("GET", f"/v1/sandboxes/{SID}")] = ok({**BOX, "status": "stopped"})
        none = str(self.folder())
        with mock.patch.dict(os.environ, {"PATH": none}):
            code, _, err = self.cli("cp", f"{SID}:a.txt", cwd=self.folder())
        self.assertEqual((code, err, self.api.seen), (1, "cp needs the program tar on this computer.\n", []))

    def test_a_sandboxs_words_during_cp_cannot_work_the_terminal(self):
        def program(conn, start):
            conn.send({"type": "ready"})
            said = "tar: caf\u00e9: \x1b]52;c;ZXZpbA==\x07\x1b[2J\u009b2Jno\r such\tfile\nline two\n".encode()
            conn.out(said[:9], "stderr")  # in the middle of a letter
            conn.out(said[9:], "stderr")
            conn.exit(2)
        self.api.sockets[ATTACH] = program
        with mock.patch.dict(os.environ, {"PYTHONIOENCODING": "utf-8"}):
            err = self.cli("cp", f"{SID}:a.txt", cwd=self.folder())[2]
        self.assertEqual(err, "tar: caf\u00e9: ]52;c;ZXZpbA==[2J2Jno suchfile\nline two\n"
                              "Couldn't copy /workspace/a.txt (exit 2).\n")

    @unittest.skipIf(os.name == "nt", "folder rights")
    def test_cp_takes_read_only_and_closed_folders_with_their_rights_and_leaves_none_behind(self):
        cwd, out = self.folder(), self.folder()
        entries = [("r", tarfile.DIRTYPE, "", 0o555), ("r/closed", tarfile.DIRTYPE, "", 0o100),
                   ("r/closed/a", tarfile.REGTYPE, b"x", 0o400)]
        self.api.sockets[ATTACH] = self.sends(self.tarball(*entries))
        self.assertEqual(self.cli("cp", f"{SID}:r", cwd=cwd), (0, b"Saved r\n", ""))
        self.assertEqual([(cwd / d).stat().st_mode & 0o777 for d in ("r", "r/closed")], [0o555, 0o100])
        self.assertEqual(os.listdir(cwd), ["r"])
        (cwd / "r/closed").chmod(0o700)
        self.assertEqual((cwd / "r/closed/a").read_bytes(), b"x")
        (cwd / "r").chmod(0o700)
        # a link out of it keeps its target's rights
        cwd = self.folder()
        out.chmod(0o500)
        self.api.sockets[ATTACH] = self.sends(self.tarball(*entries, ("r/closed/out", tarfile.SYMTYPE, out),
                                                           ("r/pipe", tarfile.FIFOTYPE, "")))
        self.assertEqual(self.cli("cp", f"{SID}:r", cwd=cwd),
                         (1, b"", "r/pipe is no file, folder or link. Nothing was saved.\n"))
        self.assertEqual((os.listdir(cwd), out.stat().st_mode & 0o777), ([], 0o500))

    def test_cp_loses_no_file_to_a_disk_that_takes_two_names_for_one(self):
        cwd = self.folder()
        (cwd / "Aa").write_text("")
        same = (cwd / "aA").exists()
        odd = [] if os.name == "nt" else [("r/new\nline", tarfile.REGTYPE, b"3")]
        self.api.sockets[ATTACH] = self.sends(self.tarball(
            ("r", tarfile.DIRTYPE, ""), ("r/Aa", tarfile.REGTYPE, b"1"), ("r/aA", tarfile.REGTYPE, b"2"), *odd))
        code, _, err = self.cli("cp", f"{SID}:r", cwd=cwd)
        if same:
            self.assertRegex(err, r"^/workspace/r has names that this computer's disk can't tell apart, such as A and a\. "
                                  r"Nothing was saved\.\n")
            self.assertEqual((code, os.listdir(cwd)), (1, ["Aa"]))
        else:
            self.assertEqual((code, len(os.listdir(cwd / "r"))), (0, 2 + len(odd)), err)
        # two that differ are two on every disk
        self.api.sockets[ATTACH] = self.sends(self.tarball(
            ("r", tarfile.DIRTYPE, ""), ("r/._b", tarfile.REGTYPE, b"1"), ("r/b", tarfile.REGTYPE, b"2")))
        code, _, err = self.cli("cp", f"{SID}:r", "two", cwd=cwd)
        self.assertEqual(code, 0, err)
        self.assertEqual(sorted(os.listdir(cwd / "two")), ["._b", "b"])

    def test_cp_says_what_went_wrong_and_leaves_nothing_behind(self):
        whole = self.tarball(("a.txt", tarfile.REGTYPE, os.urandom(200_000)))

        def cut(conn, start):
            conn.send({"type": "ready"})
            conn.out(whole[:100_000])
            time.sleep(0.1)
            conn.drop()
        for what, says in (
                (self.sends(b"", 66), rf"^There is no /workspace/a\.txt in sandbox {SID}\.\n$"),
                (self.sends(whole, 2), r"^Couldn't copy /workspace/a\.txt \(exit 2\)\.\n$"),
                (self.sends(whole[:100_000]), r"^Couldn't write a\.txt: \S.*\n$"),
                (self.sends(b"no archive at all, whatever it says it is"), r"^Couldn't write a\.txt: \S.*\n$"),
                (cut, r"^Connection lost\. The sandbox may still be running\.")):
            self.api.sockets[ATTACH] = what
            cwd = self.folder()
            code, out, err = self.cli("cp", f"{SID}:a.txt", cwd=cwd)
            self.assertEqual((code, out, os.listdir(cwd)), (1, b"", []), err)
            self.assertRegex(err, says)
        # an empty place is this folder, and // is /: the same in both packages
        self.api.sockets[ATTACH] = self.sends(b"", 66)
        self.assertEqual(self.cli("cp", f"{SID}://b.txt", "", cwd=self.folder()),
                         (1, b"", f"There is no /b.txt in sandbox {SID}.\n"))
        # tar's 1: a file changed while it was read. The copy is there, and the person knows.
        self.api.sockets[ATTACH] = self.sends(whole, 1)
        cwd = self.folder()
        code, out, err = self.cli("cp", f"{SID}:a.txt", cwd=cwd)
        self.assertEqual((code, out.split(), os.listdir(cwd)), (0, [b"Saved", b"a.txt"], ["a.txt"]))
        self.assertRegex(err, r"^Some files changed while they were copied\.")

    @unittest.skipIf(os.name == "nt", "a real sh")
    def test_cp_does_not_follow_a_link_to_the_whole_sandbox(self):
        box, cwd = self.folder(), self.folder()
        (box / "results").symlink_to("/")
        # in place of tar on the sandbox's side: this computer's / must never be packed
        (box / "tar").write_text(f"#!/bin/sh\n: > '{box}/packed'\n")
        (box / "tar").chmod(0o755)
        self.api.sockets[ATTACH] = self.packs(box, PATH=f"{box}:{os.environ['PATH']}")
        code, out, err = self.cli("cp", f"{SID}:results", cwd=cwd)
        self.assertFalse((box / "packed").exists(), "nothing is packed")
        self.assertEqual((code, out, err), (
            1, b"", "/workspace/results is a link to the whole sandbox. cp needs a file or a folder.\n"))
        self.assertEqual(os.listdir(cwd), [])

    def test_cp_never_writes_over_what_came_to_its_place_while_it_copied(self):
        file = self.tarball(("r", tarfile.REGTYPE, b"from the sandbox"))
        folder = self.tarball(("r", tarfile.DIRTYPE, ""), ("r/a", tarfile.REGTYPE, b"from the sandbox"))
        for data, mine in ((file, "r"), (folder, "r"), (file, "r/a"), (folder, "r/a")):
            cwd = self.folder()

            def program(conn, start, data=data, at=cwd / mine):
                at.parent.mkdir(exist_ok=True)
                at.write_text("mine")
                self.sends(data)(conn, start)
            self.api.sockets[ATTACH] = program
            code, out, err = self.cli("cp", f"{SID}:r", cwd=cwd)
            self.assertEqual((cwd / mine).read_text(), "mine")
            self.assertEqual((code, out, err), (1, b"", "r is there already. Name another place, or move it away.\n"))
            self.assertEqual(os.listdir(cwd), ["r"], "nothing else is left")

    def test_cp_no_archive_writes_outside_its_folder_whatever_a_sandbox_sends(self):
        file, link, folder = tarfile.REGTYPE, tarfile.SYMTYPE, tarfile.DIRTYPE
        for what, make in (
                ("a name that goes up", lambda out: [("../evil", file, b"x")]),
                ("a full path", lambda out: [((out / "evil").as_posix(), file, b"x")]),
                ("a link out, then a file through it",
                 lambda out: [("r", folder, ""), ("r/l", link, out), ("r/l/evil", file, b"x")]),
                ("a link up, then a file through it",
                 lambda out: [("r", folder, ""), ("r/l", link, "../.."), ("r/l/evil", file, b"x")]),
                ("a link in place of the folder", lambda out: [("r", link, out)]),
                ("two things", lambda out: [("r", file, b"x"), (".zshrc", file, b"x")]),
                ("nothing", lambda out: [])):
            with self.subTest(what):
                cwd, out = self.folder(), self.folder()
                self.api.sockets[ATTACH] = self.sends(self.tarball(*make(out)))
                code, _, err = self.cli("cp", f"{SID}:r", cwd=cwd)
                self.assertEqual(os.listdir(out), [], "outside is untouched")
                self.assertIn(os.listdir(cwd), [[]] if code else [["r"]], err)
                self.assertFalse((cwd / "r").is_symlink(), "no link in its place")

    @unittest.skipIf(os.name == "nt", "a signal")
    def test_ctrl_c_during_cp_ends_it_with_nothing_left(self):
        def program(conn, start):
            conn.send({"type": "ready"})
            conn.out(self.tarball(("a.txt", tarfile.REGTYPE, b"hi"))[:20])
            time.sleep(0.5)
            self.child.send_signal(signal.SIGINT)
        self.api.sockets[ATTACH] = program
        cwd = self.folder()
        self.assertEqual(self.signalled("cp", f"{SID}:a.txt", cwd=cwd), (130, ""))
        self.assertEqual(os.listdir(cwd), [])

    @unittest.skipIf(os.name == "nt" or os.getuid() == 0, "folder rights")
    def test_cp_into_a_folder_that_takes_no_files_says_so(self):
        cwd = self.folder()
        cwd.chmod(0o555)
        self.assertEqual(self.cli("cp", f"{SID}:a.txt", cwd=cwd), (1, b"", "Couldn't write a.txt: EACCES\n"))
        self.assertEqual(self.api.conns, [])

    def test_cp_asked_wrongly_says_how_it_goes_and_asks_nothing(self):
        for args in ([], [SID], ["a.txt", f"{SID}:a.txt"], [f"{SID}:"], [":a.txt"], [f"{SID}:a", "b", "c"], [f"{SID}:/"],
                     [f"{SID}:.."], ["--json", f"{SID}:a"]):
            self.assertEqual(self.cli("cp", *args, cwd=self.folder())[0], 2, args)
        self.assertEqual(self.api.seen, [])


if __name__ == "__main__":
    unittest.main()
