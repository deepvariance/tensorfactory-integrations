import base64
import json
import os
import tempfile
import time
import unittest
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
        self.api.routes[("GET", "/v1/slow")] = lambda req: (time.sleep(1), (200, {}, {}))[1]
        tf = TensorFactory(api_key="k", base_url=self.api.url, timeout=0.2)
        with self.assertRaises(TensorFactoryError) as e:
            tf.request("GET", "/slow")
        self.assertEqual(e.exception.status, 0)
        self.assertEqual(e.exception.type, "timeout")

    def test_unreachable(self):
        with self.assertRaises(TensorFactoryError) as e:
            TensorFactory(api_key="k", base_url="http://127.0.0.1:9/v1").models()
        self.assertEqual(e.exception.status, 0)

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

    def test_stream_error_event_raises(self):
        sse = (b'data: {"choices":[{"delta":{"content":"Hel"}}]}\n\n'
               b'data: {"error":{"type":"model_starting","message":"No capacity in time."}}\n\n')
        self.api.routes[("POST", "/v1/chat/completions")] = ok(sse, headers={"Content-Type": "text/event-stream"})
        got = []
        with self.assertRaises(TensorFactoryError) as e:
            for chunk in self.tf.stream("m1", [{"role": "user", "content": "hi"}]):
                got.append(chunk)
        self.assertEqual((len(got), e.exception.type), (1, "model_starting"))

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
