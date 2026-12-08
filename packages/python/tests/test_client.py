import json
import os
import subprocess
import sys
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))
from tensorfactory import TensorFactory, TensorFactoryError

SEEN = []


class Api(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _send(self, code, body):
        raw = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        if self.path.endswith("/slow"):
            import time
            time.sleep(1)
        SEEN.append((self.path, self.headers.get("Authorization"), None))
        self._send(200, {"data": [{"id": "m1"}]})

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        SEEN.append((self.path, self.headers.get("Authorization"), body))
        if body["model"] == "broke":
            self._send(402, {"error": {"message": "out of credit"}})
        else:
            self._send(200, {"choices": [{"message": {"content": "hi there"}}]})


class ClientTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.srv = HTTPServer(("127.0.0.1", 0), Api)
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()
        cls.url = f"http://127.0.0.1:{cls.srv.server_port}/v1"

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()

    def setUp(self):
        SEEN.clear()
        os.environ.pop("TENSORFACTORY_API_KEY", None)

    def test_ask_sends_key_model_and_params(self):
        tf = TensorFactory(api_key="k1", base_url=self.url)
        self.assertEqual(tf.ask("m1", "hello", max_tokens=5), "hi there")
        path, auth, body = SEEN[0]
        self.assertEqual((path, auth), ("/v1/chat/completions", "Bearer k1"))
        self.assertEqual(body, {"model": "m1", "messages": [{"role": "user", "content": "hello"}], "max_tokens": 5})

    def test_models(self):
        self.assertEqual(TensorFactory(api_key="k1", base_url=self.url).models(), [{"id": "m1"}])

    def test_api_error_has_status_and_message(self):
        with self.assertRaises(TensorFactoryError) as e:
            TensorFactory(api_key="k1", base_url=self.url).ask("broke", "x")
        self.assertEqual(e.exception.status, 402)
        self.assertIn("out of credit", str(e.exception))

    def test_key_from_env_then_saved_file(self):
        os.environ["TENSORFACTORY_API_KEY"] = "envkey"
        self.assertEqual(TensorFactory(base_url=self.url).api_key, "envkey")
        del os.environ["TENSORFACTORY_API_KEY"]
        import tempfile
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / "tensorfactory").mkdir()
            (Path(d) / "tensorfactory" / "api_key").write_text("filekey\n")
            old = os.environ.get("XDG_CONFIG_HOME")
            os.environ["XDG_CONFIG_HOME"] = d
            try:
                self.assertEqual(TensorFactory(base_url=self.url).api_key, "filekey")
            finally:
                if old is None:
                    os.environ.pop("XDG_CONFIG_HOME")
                else:
                    os.environ["XDG_CONFIG_HOME"] = old

    def test_no_key_says_how_to_get_one(self):
        old = os.environ.get("XDG_CONFIG_HOME")
        os.environ["XDG_CONFIG_HOME"] = "/nonexistent"
        try:
            with self.assertRaises(TensorFactoryError) as e:
                TensorFactory(base_url=self.url)
        finally:
            if old is None:
                os.environ.pop("XDG_CONFIG_HOME")
            else:
                os.environ["XDG_CONFIG_HOME"] = old
        self.assertIn("tensorfactory login", str(e.exception))

    def test_timeout_is_an_api_error(self):
        tf = TensorFactory(api_key="k", base_url=self.url, timeout=0.2)
        with self.assertRaises(TensorFactoryError) as e:
            tf._request("GET", "/slow")
        self.assertEqual(e.exception.status, 0)

    def test_unreachable(self):
        with self.assertRaises(TensorFactoryError) as e:
            TensorFactory(api_key="k", base_url="http://127.0.0.1:9/v1").models()
        self.assertEqual(e.exception.status, 0)


class CliTest(unittest.TestCase):
    def test_passes_args_and_status(self):
        cli = [sys.executable, "-m", "tensorfactory.cli"]
        env = {**os.environ, "PYTHONPATH": str(Path(__file__).resolve().parents[1] / "src")}
        ok = subprocess.run([*cli, "--help"], check=False, capture_output=True, text=True, env=env)
        self.assertEqual(ok.returncode, 0)
        self.assertIn("tensorfactory status", ok.stdout)
        bad = subprocess.run([*cli, "no-such-tool"], check=False, capture_output=True, text=True, env=env)
        self.assertEqual(bad.returncode, 1)
        self.assertIn("no-such-tool", bad.stderr)


if __name__ == "__main__":
    unittest.main()
