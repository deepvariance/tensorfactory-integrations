import base64
import http.client
import json
import os
import socket
import tempfile
import threading
import unittest
import urllib.error
import uuid
from pathlib import Path
from unittest import mock

from stub import PNG, Api, body_json, ok, steps

from tensorfactory import TensorFactory, TensorFactoryError
from tensorfactory import client as tf_client

GEN = {"id": "gen-1", "status": "queued", "model": "m", "result": None, "error": None}


class ClientTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.api = Api()

    @classmethod
    def tearDownClass(cls):
        cls.api.close()

    def setUp(self):
        self.api.routes.clear()
        self.api.seen.clear()
        self.env = mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": "/nonexistent"})
        self.env.start()
        for k in ("TENSORFACTORY_API_KEY", "TENSORFACTORY_BASE_URL"):
            os.environ.pop(k, None)
        self.tf = TensorFactory(api_key="k1", base_url=self.api.url)
        self.dir = tempfile.TemporaryDirectory()
        self.tmp = Path(self.dir.name)

    def tearDown(self):
        self.env.stop()
        self.dir.cleanup()

    def test_ask_sends_key_model_and_params(self):
        self.api.routes[("POST", "/v1/chat/completions")] = ok({"choices": [{"message": {"content": "hi there"}}]})
        self.assertEqual(self.tf.ask("m1", "hello", max_tokens=5), "hi there")
        req = self.api.seen[0]
        self.assertEqual((req["path"], req["headers"]["Authorization"]), ("/v1/chat/completions", "Bearer k1"))
        want = {"model": "m1", "messages": [{"role": "user", "content": "hello"}], "max_tokens": 5}
        self.assertEqual(body_json(req), want)

    def test_models(self):
        self.api.routes[("GET", "/v1/models")] = ok({"data": [{"id": "m1"}], "items": []})
        self.assertEqual(self.tf.models(), [{"id": "m1"}])

    def test_api_error_has_status_type_and_retry(self):
        err = {"error": {"type": "rate_limited", "message": "slow down", "field": None, "retry_after_s": 10}}
        self.api.routes[("POST", "/v1/chat/completions")] = ok(err, 429)
        with self.assertRaises(TensorFactoryError) as e:
            self.tf.ask("m1", "x")
        self.assertEqual((e.exception.status, e.exception.type, e.exception.retry_after_s), (429, "rate_limited", 10))
        self.assertIn("slow down", str(e.exception))

    def test_error_body_that_echoes_the_key_hides_it(self):
        self.api.routes[("GET", "/v1/models")] = ok({"error": {"message": "bad header Bearer k1"}}, 400)
        with self.assertRaises(TensorFactoryError) as e:
            self.tf.models()
        self.assertNotIn("k1", str(e.exception) + str(e.exception.body))
        self.assertIn("[your key]", str(e.exception))

    def test_key_from_env_then_saved_file(self):
        os.environ["TENSORFACTORY_API_KEY"] = "envkey"
        self.assertEqual(TensorFactory(base_url=self.api.url).api_key, "envkey")
        del os.environ["TENSORFACTORY_API_KEY"]
        (self.tmp / "tensorfactory").mkdir()
        (self.tmp / "tensorfactory" / "api_key").write_text("filekey\n")
        os.environ["XDG_CONFIG_HOME"] = str(self.tmp)
        self.assertEqual(TensorFactory(base_url=self.api.url).api_key, "filekey")

    @unittest.skipIf(os.name == "nt", "symlinks need extra rights on Windows")
    def test_key_file_that_is_a_link_is_refused(self):
        (self.tmp / "elsewhere").write_text("someone-elses-key\n")
        (self.tmp / "tensorfactory").mkdir()
        (self.tmp / "tensorfactory" / "api_key").symlink_to(self.tmp / "elsewhere")
        os.environ["XDG_CONFIG_HOME"] = str(self.tmp)
        with self.assertRaises(TensorFactoryError) as e:
            TensorFactory(base_url=self.api.url)
        self.assertIn("isn't a plain file", str(e.exception))

    def test_no_key_says_how_to_get_one(self):
        with self.assertRaises(TensorFactoryError) as e:
            TensorFactory(base_url=self.api.url)
        self.assertIn("tensorfactory login", str(e.exception))

    def test_plain_http_only_to_this_machine(self):
        with self.assertRaises(TensorFactoryError):
            TensorFactory(api_key="k", base_url="http://api.example.com/v1")
        with self.assertRaises(TensorFactoryError):
            TensorFactory(api_key="k", base_url="https://user:pw@api.tensorfactory.ai/v1")
        self.assertEqual(TensorFactory(api_key="k", base_url="https://api.tensorfactory.ai/v1/").base_url,
                         "https://api.tensorfactory.ai/v1")

    def test_redirect_is_not_followed_so_the_key_stays(self):
        other = Api()
        try:
            other.routes[("GET", "/v1/models")] = ok({"data": []})
            self.api.routes[("GET", "/v1/models")] = ok(b"", 302, {"Location": other.url + "/models"})
            with self.assertRaises(TensorFactoryError) as e:
                self.tf.models()
            self.assertEqual(e.exception.status, 302)
            self.assertEqual(other.seen, [])
        finally:
            other.close()

    def test_timeout_is_an_api_error(self):
        tf = TensorFactory(api_key="k", base_url=self.api.url, timeout=7)
        with mock.patch.object(tf_client._opener, "open", side_effect=socket.timeout()) as transport:
            with self.assertRaises(TensorFactoryError) as e:
                tf.request("GET", "/slow")
        self.assertEqual(transport.call_args.kwargs["timeout"], 7)
        self.assertEqual(e.exception.status, 0)
        self.assertEqual(e.exception.type, "timeout")

    def test_unreachable(self):
        refused = urllib.error.URLError(ConnectionRefusedError("connection refused"))
        with mock.patch.object(tf_client._opener, "open", side_effect=refused):
            with self.assertRaises(TensorFactoryError) as e:
                self.tf.models()
        self.assertEqual(e.exception.status, 0)
        self.assertIn("connection refused", str(e.exception))

    def test_stream_yields_chunks_until_done(self):
        sse = (b'data: {"choices":[{"delta":{"reasoning":"hm"}}]}\n\n'
               b'data: {"choices":[{"delta":{"content":"Hel"}}]}\n\n'
               b': keep-alive\n\n'
               b'data: {"choices":[{"delta":{"content":"lo"}}]}\n\n'
               b"data: [DONE]\n\n"
               b'data: {"choices":[{"delta":{"content":"after done"}}]}\n\n')
        self.api.routes[("POST", "/v1/chat/completions")] = ok(sse, headers={"Content-Type": "text/event-stream"})
        chunks = list(self.tf.stream("m1", [{"role": "user", "content": "hi"}]))
        self.assertEqual("".join(c["choices"][0]["delta"].get("content", "") for c in chunks), "Hello")
        self.assertEqual(len(chunks), 3)
        self.assertIs(body_json(self.api.seen[0])["stream"], True)

    def test_stream_yields_text_even_without_a_done_marker(self):
        sse = b'data: {"choices":[{"delta":{"content":"hello"}}]}\n\n'
        self.api.routes[("POST", "/v1/chat/completions")] = ok(sse, headers={"Content-Type": "text/event-stream"})
        chunks = list(self.tf.stream("m1", [{"role": "user", "content": "hi"}]))
        self.assertEqual(chunks, [{"choices": [{"delta": {"content": "hello"}}]}])

    def test_stream_error_event_raises(self):
        sse = (b'data: {"choices":[{"delta":{"content":"Hel"}}]}\n\n'
               b'data: {"error":{"type":"model_starting","message":"No capacity in time."}}\n\n')
        self.api.routes[("POST", "/v1/chat/completions")] = ok(sse, headers={"Content-Type": "text/event-stream"})
        got = []
        with self.assertRaises(TensorFactoryError) as e:
            for chunk in self.tf.stream("m1", [{"role": "user", "content": "hi"}]):
                got.append(chunk)
        self.assertEqual((len(got), e.exception.type), (1, "model_starting"))

    def test_status_lists_each_model_and_says_when_the_api_is_down(self):
        items = [{"id": "m1", "name": "M1", "kind": "language", "context_length": 8192, "task": "hidden",
                  "price_per_million_tokens_usd": {"input": 0.1, "output": 0.2},
                  "stats": {"p95_s": 3.1, "success_pct": 99.6}},
                 {"id": "m2", "kind": "language", "status": "soon"}]
        self.api.routes[("GET", "/v1/models")] = ok({"data": [], "items": items})
        s = self.tf.status()
        self.assertIs(s["up"], True)
        self.assertIsInstance(s["ms"], int)
        self.assertEqual([(m["id"], m["status"]) for m in s["models"]], [("m1", "available"), ("m2", "soon")])
        self.assertEqual(s["models"][0]["stats"]["p95_s"], 3.1)
        self.assertNotIn("task", s["models"][0])
        with mock.patch.object(tf_client._opener, "open", side_effect=ConnectionRefusedError("connection refused")):
            down = self.tf.status()
        self.assertEqual((down["up"], down["models"]), (False, []))
        self.assertTrue(down["error"])

    def test_status_rejects_missing_or_malformed_catalogs(self):
        for body in ({}, ["wrong-shape"], {"items": {}}, {"data": 42}, {"items": [None]},
                     {"data": [{}]}, {"items": [{"id": "m1"}, {"id": " "}]}):
            with self.subTest(body=body):
                self.api.routes[("GET", "/v1/models")] = ok(body)
                s = self.tf.status()
                self.assertEqual((s["up"], s["models"]), (False, []))
                self.assertIn("/models", s["error"])

    def test_status_accepts_empty_and_openai_catalogs(self):
        for body in ({"items": []}, {"data": []}):
            self.api.routes[("GET", "/v1/models")] = ok(body)
            s = self.tf.status()
            self.assertEqual((s["up"], s["models"]), (True, []))
        self.api.routes[("GET", "/v1/models")] = ok({"data": [{"id": "m1", "object": "model"}]})
        s = self.tf.status()
        self.assertTrue(s["up"])
        self.assertEqual([(m["id"], m["status"]) for m in s["models"]], [("m1", "available")])

    def test_speedtest_times_each_streamed_reply_and_prices_it(self):
        items = [{"id": "m1", "kind": "language", "price_per_million_tokens_usd": {"input": 0.125, "output": 0.75}}]
        self.api.routes[("GET", "/v1/models")] = ok({"data": [], "items": items})
        sse = (b'data: {"choices":[{"delta":{"content":"1 2"}}]}\n\n'
               b'data: {"choices":[{"delta":{"content":" 3 4"}}]}\n\n'
               b'data: {"choices":[],"usage":{"prompt_tokens":21,"completion_tokens":21}}\n\n'
               b"data: [DONE]\n\n")
        self.api.routes[("POST", "/v1/chat/completions")] = ok(sse, headers={"Content-Type": "text/event-stream"})
        # each run: sent at 0, first text at 0.5, last at 1.5 (20 tokens after the first in 1 s), the usage at 1.6
        clock = iter([0.0, 0.5, 1.5, 1.6, 0.0, 0.4, 1.4, 1.5, 0.0, 0.6, 2.6, 2.7])
        with mock.patch.object(tf_client, "_now", lambda: next(clock)):
            r = self.tf.speedtest("m1")
        self.assertEqual([x["first_token_s"] for x in r["runs"]], [0.5, 0.4, 0.6])
        self.assertEqual([x["tokens_per_s"] for x in r["runs"]], [20.0, 20.0, 10.0])
        self.assertEqual((r["first_token_s"], r["tokens_per_s"]), (0.5, 20.0))
        self.assertEqual((r["input_tokens"], r["output_tokens"]), (63, 63))
        self.assertAlmostEqual(r["cost_usd"], (63 * 0.125 + 63 * 0.75) / 1_000_000, places=6)
        sent = body_json(self.api.seen[1])
        self.assertEqual((sent["model"], sent["max_tokens"], sent["stream"]), ("m1", 128, True))
        self.assertEqual(sent["stream_options"], {"include_usage": True})

    def test_speedtest_without_text_raises_and_unpriced_model_has_no_cost(self):
        self.api.routes[("GET", "/v1/models")] = ok({"data": [], "items": []})
        empty = b'data: {"choices":[{"delta":{"role":"assistant"}}]}\n\ndata: [DONE]\n\n'
        self.api.routes[("POST", "/v1/chat/completions")] = ok(empty, headers={"Content-Type": "text/event-stream"})
        with self.assertRaises(TensorFactoryError):
            self.tf.speedtest("m1", runs=1)
        one = (b'data: {"choices":[{"delta":{"content":"1"}}],"usage":{"prompt_tokens":5,"completion_tokens":1}}\n\n'
               b'data: [DONE]\n\n')
        self.api.routes[("POST", "/v1/chat/completions")] = ok(one, headers={"Content-Type": "text/event-stream"})
        r = self.tf.speedtest("m1", runs=1)
        self.assertEqual((r["tokens_per_s"], r["cost_usd"]), (None, None))
        with self.assertRaises(ValueError):
            self.tf.speedtest("m1", runs=0)

    def test_speedtest_rejects_incomplete_or_invalid_usage_after_text(self):
        prices = {"input": 1, "output": 2}
        self.api.routes[("GET", "/v1/models")] = ok({"items": [{"id": "m1", "price_per_million_tokens_usd": prices}]})
        text = b'data: {"choices":[{"delta":{"content":"1"}}]}\n\n'
        for usage in (None, "bad", {"prompt_tokens": 5}, {"completion_tokens": 1},
                      {"prompt_tokens": 0, "completion_tokens": 1}, {"prompt_tokens": 5, "completion_tokens": 0},
                      {"prompt_tokens": "5", "completion_tokens": 1}, {"prompt_tokens": 5, "completion_tokens": True}):
            with self.subTest(usage=usage):
                tail = b"" if usage is None else f'data: {json.dumps({"usage": usage})}\n\n'.encode()
                self.api.routes[("POST", "/v1/chat/completions")] = ok(
                    text + tail + b"data: [DONE]\n\n", headers={"Content-Type": "text/event-stream"})
                with self.assertRaisesRegex(TensorFactoryError, "usage"):
                    self.tf.speedtest("m1", runs=1)

    def test_speedtest_rejects_eof_before_or_after_usage(self):
        self.api.routes[("GET", "/v1/models")] = ok({"items": []})
        text = b'data: {"choices":[{"delta":{"content":"1"}}]}\n\n'
        usage = b'data: {"choices":[],"usage":{"prompt_tokens":5,"completion_tokens":1}}\n\n'
        for sse in (text, text + usage):
            with self.subTest(sse=sse):
                self.api.routes[("POST", "/v1/chat/completions")] = ok(sse, headers={"Content-Type": "text/event-stream"})
                with self.assertRaisesRegex(TensorFactoryError, "DONE"):
                    self.tf.speedtest("m1", runs=1)

    def test_speedtest_rejects_error_with_usage_and_done(self):
        self.api.routes[("GET", "/v1/models")] = ok({"items": []})
        text = b'data: {"choices":[{"delta":{"content":"1"}}]}\n\n'
        for last in ({"choices": [{"finish_reason": "error"}]}, {"choices": [], "error": {"message": "failed"}}):
            with self.subTest(last=last):
                last["usage"] = {"prompt_tokens": 5, "completion_tokens": 1}
                sse = text + f"data: {json.dumps(last)}\n\ndata: [DONE]\n\n".encode()
                self.api.routes[("POST", "/v1/chat/completions")] = ok(sse, headers={"Content-Type": "text/event-stream"})
                with self.assertRaisesRegex(TensorFactoryError, "failed"):
                    self.tf.speedtest("m1", runs=1)

    def test_speedtest_keeps_a_stream_error_after_text(self):
        self.api.routes[("GET", "/v1/models")] = ok({"items": []})
        sse = (b'data: {"choices":[{"delta":{"content":"1"}}]}\n\n'
               b'data: {"error":{"type":"model_starting","message":"No capacity in time."}}\n\n')
        self.api.routes[("POST", "/v1/chat/completions")] = ok(sse, headers={"Content-Type": "text/event-stream"})
        with self.assertRaisesRegex(TensorFactoryError, "No capacity") as e:
            self.tf.speedtest("m1", runs=1)
        self.assertEqual(e.exception.type, "model_starting")

    def test_feedback_links_fill_in_an_issue_and_an_email_without_the_key(self):
        os.environ["TENSORFACTORY_API_KEY"] = "tf_secret_key"
        links = tf_client.build_feedback_links("It hangs on step 2", "Problem")
        self.assertTrue(links["issue"].startswith(
            "https://github.com/deepvariance/tensorfactory-integrations/issues/new?title=Problem%3A%20It%20hangs"))
        self.assertTrue(links["email"].startswith("mailto:support@tensorfactory.ai?subject=Problem%3A%20It%20hangs"))
        self.assertIn(f"tensorfactory%20{tf_client.__version__}", links["issue"])
        self.assertNotIn("tf_secret_key", links["issue"] + links["email"])
        with self.assertRaises(ValueError):
            tf_client.build_feedback_links("  ")

    def test_embed_answers_vectors_in_input_order(self):
        data = [{"index": 1, "embedding": [0.2]}, {"index": 0, "embedding": [0.1]}]
        self.api.routes[("POST", "/v1/embeddings")] = ok({"data": data})
        self.assertEqual(self.tf.embed("e", ["a", "b"]), [[0.1], [0.2]])
        self.assertEqual(body_json(self.api.seen[0]), {"model": "e", "input": ["a", "b"]})

    def test_generate_waits_and_saves_the_file_without_the_key(self):
        done = {**GEN, "status": "done", "result": {"outputs": [{"url": self.api.origin + "/files/gen-1.png?sig=x"}]}}
        self.api.routes[("POST", "/v1/generations")] = ok(GEN, 202)
        self.api.routes[("GET", "/v1/generations/gen-1")] = steps((200, {}, {**GEN, "status": "running"}), (200, {}, done))
        self.api.routes[("GET", "/files/gen-1.png")] = ok(PNG, headers={"Content-Type": "image/png"})
        (self.tmp / "in.png").write_bytes(PNG)
        out = self.tmp / "out.png"
        gen = self.tf.generate("qwen-image/edit", prompt="p", image=self.tmp / "in.png", path=out)
        self.assertEqual((gen["status"], out.read_bytes()), ("done", PNG))
        post, *polls, download = self.api.seen
        uuid.UUID(post["headers"]["Idempotency-Key"])
        self.assertEqual(body_json(post)["image"], "data:image/png;base64," + base64.b64encode(PNG).decode())
        self.assertEqual([p["path"] for p in polls], ["/v1/generations/gen-1?wait=10"] * 2)
        self.assertIsNone(download["headers"].get("Authorization"))
        self.assertEqual(sorted(p.name for p in self.tmp.iterdir()), ["in.png", "out.png"])  # no .part left

    def clock(self):
        """A clock that only the client's pauses move, and the list of those pauses."""
        now, pauses = [0.0], []

        def sleep(s):
            pauses.append(s)
            now[0] += s

        for name, fake in (("_now", lambda: now[0]), ("_sleep", sleep)):
            patch = mock.patch.object(tf_client, name, fake)
            patch.start()
            self.addCleanup(patch.stop)
        return pauses

    def test_a_started_run_survives_failed_polls_and_downloads(self):
        pauses = self.clock()
        bad = (502, {"Content-Type": "text/html"}, b"<html>Bad gateway</html>")
        slow = (429, {}, {"error": {"type": "rate_limited", "message": "slow down", "retry_after_s": 7}})
        done = {**GEN, "status": "done", "result": {"outputs": [{"url": self.api.origin + "/files/gen-1.png?sig=x"}]}}
        self.api.routes[("POST", "/v1/generations")] = ok(GEN, 202)
        self.api.routes[("GET", "/v1/generations/gen-1")] = steps(bad, slow, (200, {}, done))
        self.api.routes[("GET", "/files/gen-1.png")] = steps((503, {}, b""), (200, {}, PNG))
        out = self.tmp / "out.png"
        self.assertEqual(self.tf.generate("m", prompt="p", path=out)["status"], "done")
        self.assertEqual((out.read_bytes(), pauses), (PNG, [1, 7, 1]))
        self.assertEqual([r["method"] for r in self.api.seen].count("POST"), 1)

        job = {"id": "video_1", "status": "queued", "error": None}
        self.api.routes[("POST", "/v1/videos")] = ok(job)
        self.api.routes[("GET", "/v1/videos/video_1")] = ok({**job, "status": "completed"})
        self.api.routes[("GET", "/v1/videos/video_1/content")] = ok(b"mp4bytes")
        lost = [urllib.error.URLError("connection reset"), ConnectionResetError("reset"), http.client.IncompleteRead(b"{")]
        send = tf_client._opener.open

        def flaky(req, **kw):
            if "wait=" in req.full_url and lost:
                raise lost.pop(0)
            return send(req, **kw)

        with mock.patch.object(tf_client._opener, "open", flaky):
            self.tf.video("v", self.tmp / "clip.mp4", prompt="p")
        self.assertEqual(((self.tmp / "clip.mp4").read_bytes(), pauses[3:]), (b"mp4bytes", [1, 2, 4]))

    def test_a_start_that_fails_on_the_way_is_tried_again_under_one_key(self):
        pauses = self.clock()
        bad = (502, {"Content-Type": "text/html"}, b"<html>Bad gateway</html>")
        slow = (429, {}, {"error": {"type": "rate_limited", "message": "slow down", "retry_after_s": 3}})
        self.api.routes[("POST", "/v1/generations")] = steps(bad, slow, (202, {}, {**GEN, "status": "done"}))
        self.assertEqual(self.tf.generate("m", prompt="p")["id"], "gen-1")
        self.assertEqual(len({p["headers"]["Idempotency-Key"] for p in self.api.seen}), 1)
        self.assertEqual((len(self.api.seen), pauses), (3, [1, 3]))
        # the caller's own key, and an end after a minute
        for answer in (bad, slow):
            self.api.seen.clear()
            pauses.clear()
            self.api.routes[("POST", "/v1/generations")] = steps(answer)
            with self.assertRaises(TensorFactoryError) as raised:
                self.tf.generate("m", prompt="p", idempotency_key="job-7")
            self.assertEqual({p["headers"]["Idempotency-Key"] for p in self.api.seen}, {"job-7"})
            self.assertEqual(raised.exception.idempotency_key, "job-7")
            self.assertTrue(tf_client.RETRY_START_S - 4 <= sum(pauses) <= tf_client.RETRY_START_S, sum(pauses))
        # no answer at all: heard of after START_S, not after the client's 30 minutes
        held = threading.Event()
        self.addCleanup(held.set)
        self.api.routes[("POST", "/v1/generations")] = lambda r: (held.wait(20), (202, {}, GEN))[1]
        with mock.patch.object(tf_client, "START_S", 0.2), mock.patch.object(tf_client, "RETRY_START_S", 0):
            with self.assertRaises(TensorFactoryError) as raised:
                self.tf.generate("m", prompt="p")
        held.set()
        # it may have started: the caller gets the key that finds it, also one we made
        lost, sent = raised.exception, self.api.seen[-1]["headers"]["Idempotency-Key"]
        self.assertEqual((lost.type, lost.idempotency_key), ("timeout", sent))
        self.assertIn(f"idempotency_key={sent!r}", str(lost))
        # refused: said at once
        self.api.seen.clear()
        self.api.routes[("POST", "/v1/generations")] = ok({"error": {"type": "invalid_request", "message": "No."}}, 400)
        with self.assertRaises(TensorFactoryError) as raised:
            self.tf.generate("m", prompt="p")
        self.assertEqual((len(self.api.seen), str(raised.exception)), (1, "400: No."))

    def test_a_download_that_breaks_off_is_fetched_again(self):
        self.clock()
        done = {**GEN, "status": "done", "result": {"outputs": [{"url": self.api.origin + "/files/a.png?sig=x"}]}}
        self.api.routes[("POST", "/v1/generations")] = ok(done, 202)
        out, whole = self.tmp / "out.png", PNG * 9000  # more than one read
        cuts = {"length": ({"Content-Length": str(len(whole))}, whole[:70000]),
                "chunked": ({"Transfer-Encoding": "chunked"}, b"%x\r\n" % len(whole) + whole[:70000])}
        for name, cut in cuts.items():
            with self.subTest(name):
                self.api.seen.clear()
                self.api.routes[("GET", "/files/a.png")] = steps((200, *cut), (200, {}, whole))
                self.tf.generate("m", prompt="p", path=out)
                self.assertEqual(out.read_bytes(), whole)
                self.assertEqual([r["method"] for r in self.api.seen], ["POST", "GET", "GET"])
                out.unlink()
                # A plain download starts no run: it raises at once, and leaves no file.
                self.api.routes[("GET", "/files/a.png")] = ok(cut[1], 200, cut[0])
                with self.assertRaisesRegex(TensorFactoryError, "broke off"):
                    self.tf.download(self.api.origin + "/files/a.png", out)
                self.assertEqual(list(self.tmp.iterdir()), [])

    def test_an_error_after_the_start_names_the_run(self):
        pauses = self.clock()
        self.api.routes[("POST", "/v1/generations")] = ok(GEN, 202)
        self.api.routes[("POST", "/v1/videos")] = ok({"id": "video_1", "status": "queued", "error": None})
        runs = {"gen-1": ("/v1/generations/gen-1", lambda: self.tf.generate("m", prompt="p")),
                "video_1": ("/v1/videos/video_1", lambda: self.tf.video("v", self.tmp / "clip.mp4", prompt="p"))}
        for run, (path, call) in runs.items():
            for status, gives_up_after in ((429, tf_client.RETRY_S), (502, tf_client.RETRY_5XX_S), (404, 0)):
                with self.subTest(run=run, status=status):
                    pauses.clear()
                    self.api.seen.clear()
                    self.api.routes[("GET", path)] = ok({"error": {"type": "x", "message": "No."}}, status)
                    with self.assertRaises(TensorFactoryError) as e:
                        call()
                    self.assertEqual((e.exception.status, e.exception.id), (status, run))
                    self.assertEqual(str(e.exception), f"{status}: No. (run {run})")
                    self.assertTrue(gives_up_after - 4 <= sum(pauses) <= gives_up_after, sum(pauses))
                    self.assertEqual([r["method"] for r in self.api.seen].count("POST"), 1)

    def test_calls_without_a_key_that_starts_nothing_twice_still_fail_at_once(self):
        pauses = self.clock()
        self.api.routes[("POST", "/v1/videos")] = ok({"error": {"message": "No."}}, 502)
        self.api.routes[("GET", "/files/a.png")] = ok(b"", 502)
        for call in (lambda: self.tf.video("m", self.tmp / "a.mp4", prompt="p"),
                     lambda: self.tf.download(self.api.origin + "/files/a.png", self.tmp / "a.png")):
            self.api.seen.clear()
            with self.assertRaises(TensorFactoryError) as e:
                call()
            self.assertEqual((e.exception.id, len(self.api.seen), pauses), (None, 1, []))

    def test_generate_passes_links_through_and_refuses_files_that_are_not_images(self):
        self.api.routes[("POST", "/v1/generations")] = ok({**GEN, "status": "done"}, 202)
        self.tf.generate("qwen-image/edit", prompt="p", image="https://example.com/a.jpg")
        self.assertEqual(body_json(self.api.seen[0])["image"], "https://example.com/a.jpg")
        with self.assertRaises(ValueError):
            self.tf.generate("qwen-image/edit", prompt="p", image=b"GIF89a....")

    def test_failed_generation_raises_with_its_type_and_writes_nothing(self):
        failed = {**GEN, "status": "failed", "error": {"type": "real_person", "message": "Names a real person."}}
        self.api.routes[("POST", "/v1/generations")] = ok(failed, 202)
        out = self.tmp / "out.png"
        with self.assertRaises(TensorFactoryError) as e:
            self.tf.generate("m", prompt="p", path=out)
        self.assertEqual((e.exception.type, out.exists()), ("real_person", False))

    def test_failed_job_that_echoes_the_key_hides_it(self):
        tf = TensorFactory(api_key="tf_secret123", base_url=self.api.url)
        echo = {"type": "model_error", "message": "bad header Bearer tf_secret123"}
        self.api.routes[("POST", "/v1/generations")] = ok({**GEN, "status": "failed", "error": echo, "x": ["tf_secret123"]})
        self.api.routes[("POST", "/v1/videos")] = ok({"id": "video_1", "status": "failed", "error": {**echo, "code": "x"}})
        for run in (lambda: tf.generate("m", prompt="p"), lambda: tf.video("v", self.tmp / "c.mp4", prompt="p")):
            with self.assertRaises(TensorFactoryError) as e:
                run()
            self.assertNotIn("tf_secret123", str(e.exception) + json.dumps(e.exception.body))
            self.assertIn("[your key]", str(e.exception))

    def test_speech_answers_the_audio_and_saves_it(self):
        self.api.routes[("POST", "/v1/audio/speech")] = ok(b"ID3audio", headers={"Content-Type": "audio/mpeg"})
        out = self.tmp / "hi.mp3"
        self.assertEqual(self.tf.speech("tts", "Hi", voice="Vivian", path=out), b"ID3audio")
        self.assertEqual(out.read_bytes(), b"ID3audio")
        self.assertEqual(body_json(self.api.seen[0]), {"model": "tts", "input": "Hi", "voice": "Vivian"})

    def test_transcribe_sends_the_file_in_a_form(self):
        self.api.routes[("POST", "/v1/audio/transcriptions")] = ok({"text": "hello"})
        (self.tmp / "note.wav").write_bytes(b"RIFFwave")
        self.assertEqual(self.tf.transcribe("stt", self.tmp / "note.wav", language="en"), {"text": "hello"})
        req = self.api.seen[0]
        self.assertTrue(req["headers"]["Content-Type"].startswith("multipart/form-data; boundary="))
        self.assertIn(b'name="model"\r\n\r\nstt\r\n', req["body"])
        self.assertIn(b'name="language"\r\n\r\nen\r\n', req["body"])
        self.assertIn(b'name="file"; filename="note.wav"', req["body"])
        self.assertIn(b"RIFFwave", req["body"])

    def test_video_with_a_local_image_waits_and_saves_the_clip(self):
        job = {"id": "video_1", "status": "queued", "error": None}
        self.api.routes[("POST", "/v1/videos")] = ok(job)
        self.api.routes[("GET", "/v1/videos/video_1")] = steps((200, {}, {**job, "status": "in_progress"}),
                                                              (200, {}, {**job, "status": "completed"}))
        self.api.routes[("GET", "/v1/videos/video_1/content")] = ok(b"mp4bytes", headers={"Content-Type": "video/mp4"})
        out = self.tmp / "clip.mp4"
        got = self.tf.video("wan2.2/image-to-video", out, prompt="waves", input_reference=PNG)
        self.assertEqual((got["status"], out.read_bytes()), ("completed", b"mp4bytes"))
        post = self.api.seen[0]
        self.assertTrue(post["headers"]["Content-Type"].startswith("multipart/form-data"))
        self.assertIn(b'name="input_reference"; filename="input_reference"\r\nContent-Type: image/png', post["body"])
        self.assertEqual(self.api.seen[-1]["headers"]["Authorization"], "Bearer k1")

    def test_failed_video_raises_with_its_code(self):
        failed = {"id": "video_1", "status": "failed", "error": {"code": "model_starting", "message": "No capacity."}}
        self.api.routes[("POST", "/v1/videos")] = ok(failed)
        with self.assertRaises(TensorFactoryError) as e:
            self.tf.video("wan2.2/text-to-video", self.tmp / "clip.mp4", prompt="waves")
        self.assertEqual(e.exception.type, "model_starting")
        self.assertEqual(body_json(self.api.seen[0]), {"model": "wan2.2/text-to-video", "prompt": "waves"})

    def test_sandbox_exec_quotes_each_word(self):
        self.api.routes[("POST", "/v1/sandboxes/sbx_1/exec")] = ok({"exit_code": 0, "stdout": "", "stderr": ""})
        self.tf.sandboxes.exec("sbx_1", ["echo", "a b", "it's"], cwd="/tmp")
        self.assertEqual(body_json(self.api.seen[0]), {"command": "echo 'a b' 'it'\\''s'", "cwd": "/tmp"})
        with self.assertRaises(ValueError):
            self.tf.sandboxes.get("../keys/self")

    def test_sandbox_create_and_tool_install_wait_for_each_tool(self):
        self.api.routes[("POST", "/v1/sandboxes")] = ok({"id": "sbx_1"}, 201)
        self.api.routes[("POST", "/v1/sandboxes/sbx_1/tools")] = ok({"id": "sbx_1"})
        asked, real = [], tf_client._opener.open

        def recorded(req, timeout=None):
            asked.append(timeout)
            return real(req, timeout=timeout)

        with mock.patch.object(tf_client._opener, "open", side_effect=recorded):
            self.tf.sandboxes.create()
            self.tf.sandboxes.create(tools=["trivy", "gitleaks"])
            self.tf.sandboxes.install_tools("sbx_1", ["trivy", "gitleaks", "semgrep"])
        self.assertEqual(asked, [120, 120 + 2 * 600, 120 + 3 * 600])


if __name__ == "__main__":
    unittest.main()
