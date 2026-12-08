"""Offline tests: LiteLLM's own image_generation and image_edit calls, answered by a stand-in API."""

from __future__ import annotations

import base64
import io

import litellm
import pytest
from fake_api import JPEG, PNG, FakeAPI

import tensorfactory_litellm as tf

GEN = "tensorfactory/qwen-image/text-to-image"
EDIT = "tensorfactory/qwen-image/edit"
ALLOWED = {"model", "prompt", "image", *tf.FIELDS}


@pytest.fixture
def api(monkeypatch):
    monkeypatch.delenv("TENSORFACTORY_API_KEY", raising=False)
    monkeypatch.delenv("TENSORFACTORY_BASE_URL", raising=False)
    fake = FakeAPI()
    tf.register(tf.TensorFactoryImages(transport=fake.transport, async_transport=fake.async_transport))
    return fake


def test_generate_maps_size_and_fields(api):
    r = litellm.image_generation(model=GEN, prompt="a cat", size="1280x720", api_key="k", seed=3, mode="fast")
    assert api.bodies() == [{"model": "qwen-image/text-to-image", "prompt": "a cat", "aspect_ratio": "16:9",
                             "resolution": "1K", "seed": 3, "mode": "fast"}]
    post = api.requests[0]
    assert post.headers["Authorization"] == "Bearer k"
    assert post.headers["User-Agent"].startswith("tensorfactory-litellm/")
    assert post.headers["Idempotency-Key"]
    assert base64.b64decode(r.data[0].b64_json) == PNG  # b64_json is the default
    assert r.data[0].provider_specific_fields["id"] == "gen-1"
    assert r.data[0].provider_specific_fields["price_usd"] == 0.003


def test_generate_sends_only_api_fields(api):
    litellm.image_generation(model=GEN, prompt="a cat", api_key="k", quality="hd", style="vivid", user="me@x.com",
                             metadata={"a": 1}, extra_body={"aspect_ratio": "4:5"})
    (body,) = api.bodies()
    assert set(body) <= ALLOWED
    assert body["aspect_ratio"] == "4:5"  # extra_body is read on generation
    assert "end_user" not in body  # LiteLLM's `user` may be an email: never sent as end_user


def test_the_download_goes_without_the_key(api):
    litellm.image_generation(model=GEN, prompt="a cat", api_key="k")
    (download,) = [r for r in api.requests if r.url.path.startswith("/v1/files/")]
    assert "Authorization" not in download.headers


def test_url_format_leaves_the_link_undownloaded(api):
    r = litellm.image_generation(model=GEN, prompt="a cat", api_key="k", response_format="url")
    assert r.data[0].url.startswith("https://api.tensorfactory.ai/v1/files/outputs/gen-1.png")
    assert not api.downloaded  # the link works once: it is the caller's to fetch


def test_n_is_one_run_each(api):
    r = litellm.image_generation(model=GEN, prompt="a cat", api_key="k", n=2)
    keys = {q.headers["Idempotency-Key"] for q in api.requests if q.method == "POST"}
    assert len(r.data) == 2 and len(api.bodies()) == 2 and len(keys) == 2


@pytest.mark.parametrize("kwargs,words", [
    ({"size": "1536x1024"}, "isn't one this model draws"),
    ({"size": "1024x1024", "aspect_ratio": "1:1"}, "not both"),
    ({"n": 11}, "n must be 1 to 10"),
    ({"response_format": "png"}, "response_format"),
])
def test_refused_before_any_request(api, kwargs, words):
    with pytest.raises(Exception, match=words):
        litellm.image_generation(model=GEN, prompt="a cat", api_key="k", **kwargs)
    assert api.requests == []


def test_no_key(api):
    with pytest.raises(Exception, match="no API key"):
        litellm.image_generation(model=GEN, prompt="a cat")


def test_key_and_base_from_env(api, monkeypatch):
    monkeypatch.setenv("TENSORFACTORY_API_KEY", "envkey")
    monkeypatch.setenv("TENSORFACTORY_BASE_URL", "https://api.tensorfactory.ai/v1/")
    litellm.image_generation(model=GEN, prompt="a cat")
    assert api.requests[0].headers["Authorization"] == "Bearer envkey"
    assert str(api.requests[0].url) == "https://api.tensorfactory.ai/v1/generations"


def test_api_error_is_raised(api):
    api.post_error = (402, "spend_limit_reached")
    with pytest.raises(Exception, match="spend_limit_reached"):
        litellm.image_generation(model=GEN, prompt="a cat", api_key="k")


def test_failed_run_is_raised(api):
    api.finish = "failed"
    with pytest.raises(Exception, match="real_person"):
        litellm.image_generation(model=GEN, prompt="a cat", api_key="k")


def test_late_run_is_cancelled(api):
    api.finish = "never"
    with pytest.raises(Exception, match="was cancelled"):
        litellm.image_generation(model=GEN, prompt="a cat", api_key="k", timeout=0.3)
    assert [r.url.path for r in api.requests if r.url.path.endswith("/cancel")] == ["/v1/generations/gen-1/cancel"]


@pytest.mark.parametrize("answer,words", [
    ((503, ""), "may still be running and charged: the cancel didn't go through"),
    ((200, "done"), "ended done as it was being cancelled"),
    ((204, ""), "may still be running and charged: the cancel didn't go through"),
])
def test_late_run_says_what_the_cancel_did(api, answer, words):
    api.finish, api.cancel_answer = "never", answer
    with pytest.raises(Exception, match=words):
        litellm.image_generation(model=GEN, prompt="a cat", api_key="k", timeout=0.3)


def test_edit_takes_files_and_kwargs(api, tmp_path):
    jpg = tmp_path / "jacket.jpg"
    jpg.write_bytes(JPEG)
    litellm.image_edit(model=EDIT, image=[io.BytesIO(PNG), ("j.jpg", JPEG, "image/jpeg"), str(jpg)],
                       prompt="Dress picture 1 in picture 2", size="1280x720", api_key="k", seed=4, mode="fast")
    (body,) = api.bodies()
    assert body["image"] == "data:image/png;base64," + base64.b64encode(PNG).decode()
    assert body["image_2"].startswith("data:image/jpeg;base64,")
    assert body["image_3"].startswith("data:image/jpeg;base64,")
    assert (body["aspect_ratio"], body["resolution"], body["seed"], body["mode"]) == ("16:9", "1K", 4, "fast")
    assert set(body) <= ALLOWED  # none of LiteLLM's own call keys (api_key, litellm_call_id, ...) get through


def test_edit_reads_a_pathlib_path(api, tmp_path):
    png = tmp_path / "mug.png"
    png.write_bytes(PNG)
    litellm.image_edit(model=EDIT, image=[png, ("m.png", png)], prompt="red mug", api_key="k")
    body = api.bodies()[0]
    assert body["image"] == body["image_2"] == "data:image/png;base64," + base64.b64encode(PNG).decode()


def test_edit_passes_links_as_they_are(api):
    litellm.image_edit(model=EDIT, image="https://example.com/mug.jpg", prompt="red mug", api_key="k")
    assert api.bodies()[0]["image"] == "https://example.com/mug.jpg"


@pytest.mark.parametrize("image,words", [
    ([PNG, PNG, PNG, PNG], "at most 3 images"),
    (b"GIF89a....", "PNG, JPEG or WebP"),
])
def test_edit_refusals(api, image, words):
    with pytest.raises(Exception, match=words):
        litellm.image_edit(model=EDIT, image=image, prompt="x", api_key="k")
    assert api.requests == []


def test_edit_refuses_a_text_size(api):
    with pytest.raises(Exception, match="isn't one this model draws"):
        litellm.image_edit(model=EDIT, image=PNG, prompt="x", api_key="k", size="1152x864")


async def test_async_generate(api):
    r = await litellm.aimage_generation(model=GEN, prompt="a cat", api_key="k", n=2)
    assert len(r.data) == 2 and all(base64.b64decode(d.b64_json) == PNG for d in r.data)


async def test_async_edit(api):
    r = await litellm.aimage_edit(model=EDIT, image=PNG, prompt="red", api_key="k", response_format="url")
    assert r.data[0].url and not api.downloaded
    assert set(api.bodies()[0]) <= ALLOWED


async def test_async_one_failure_cancels_the_others(api):
    api.finish_by_run = {"gen-1": "never", "gen-2": "failed"}
    with pytest.raises(Exception, match="real_person"):
        await litellm.aimage_generation(model=GEN, prompt="a cat", api_key="k", n=2)
    assert [r.url.path for r in api.requests if r.url.path.endswith("/cancel")] == ["/v1/generations/gen-1/cancel"]


async def test_async_late_run_is_cancelled(api):
    api.finish = "never"
    with pytest.raises(Exception, match="cancelled"):
        await litellm.aimage_generation(model=GEN, prompt="a cat", api_key="k", timeout=0.3)
    assert any(r.url.path.endswith("/cancel") for r in api.requests)


def test_register_keeps_other_providers():
    other = {"provider": "mine", "custom_handler": object()}
    litellm.custom_provider_map = [other]
    tf.register()
    tf.register()
    assert litellm.custom_provider_map[0] is other
    assert [e["provider"] for e in litellm.custom_provider_map] == ["mine", "tensorfactory"]
