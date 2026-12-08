"""TensorFactory images for LiteLLM: `image_generation` and `image_edit` on TensorFactory's generations API.

Register it, then call models as `tensorfactory/<model id>`:

    import litellm, tensorfactory_litellm
    tensorfactory_litellm.register()
    litellm.image_generation(model="tensorfactory/qwen-image/text-to-image", prompt="...")

For the LiteLLM proxy: `custom_provider_map: [{"provider": "tensorfactory",
"custom_handler": tensorfactory_litellm.tensorfactory_images}]` under `litellm_settings`.
"""

from __future__ import annotations

import asyncio
import base64
import os
import time
import uuid
from typing import Any

import httpx
import litellm
from litellm import CustomLLM
from litellm.llms.custom_llm import CustomLLMError
from litellm.types.utils import ImageObject, ImageResponse

__version__ = "0.1.0"
__all__ = ["PROVIDER", "TensorFactoryImages", "register", "tensorfactory_images"]

PROVIDER = "tensorfactory"
DEFAULT_BASE_URL = "https://api.tensorfactory.ai/v1"
USER_AGENT = f"tensorfactory-litellm/{__version__}"
WAIT_S = 10  # the API holds GET /v1/generations/{id}?wait= at most this long
MAX_N = 10
FINAL = ("done", "failed", "cancelled")

# The request fields TensorFactory takes (GenerationRequest). Anything else LiteLLM hands over is left out.
FIELDS = (
    "aspect_ratio", "resolution", "seed", "steps", "mode", "output_format", "image_2", "image_3",
    "transparent_background", "horizontal_angle", "vertical_angle", "zoom", "mask", "outpaint", "end_user",
)
FILE_FIELDS = ("image_2", "image_3", "mask")

# OpenAI-style `size` values each model draws exactly, as (aspect_ratio, resolution).
TEXT_SIZES = {
    "1024x1024": ("1:1", "1K"), "1280x720": ("16:9", "1K"), "720x1280": ("9:16", "1K"),
    "1152x864": ("4:3", "1K"), "864x1152": ("3:4", "1K"), "896x1120": ("4:5", "1K"),
    "1328x1328": ("1:1", "1.3K"), "1664x928": ("16:9", "1.3K"), "928x1664": ("9:16", "1.3K"),
    "1472x1104": ("4:3", "1.3K"), "1104x1472": ("3:4", "1.3K"), "1184x1472": ("4:5", "1.3K"),
    "2048x2048": ("1:1", "2K"), "2048x1152": ("16:9", "2K"), "1152x2048": ("9:16", "2K"),
    "2048x1536": ("4:3", "2K"), "1536x2048": ("3:4", "2K"), "1632x2048": ("4:5", "2K"),
}
EDIT_SIZES = {
    "1024x1024": ("1:1", "1K"), "1280x720": ("16:9", "1K"), "720x1280": ("9:16", "1K"),
    "2048x2048": ("1:1", "2K"), "2048x1152": ("16:9", "2K"), "1152x2048": ("9:16", "2K"),
}


def _fail(status: int, message: str) -> CustomLLMError:
    return CustomLLMError(status_code=status, message=f"TensorFactory: {message}")


def _sniff(data: bytes) -> str:
    """The image type from its first bytes: PNG, JPEG or WebP, the three the API reads."""
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return "image/png"
    if data[:3] == b"\xff\xd8\xff":
        return "image/jpeg"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    raise _fail(400, "an image must be a PNG, JPEG or WebP file")


def _as_image(value: Any) -> str:
    """One input image as the API takes it: a link, data URL or upload id as given; a file, path or bytes inline."""
    if isinstance(value, tuple):  # (name, content[, mime]), the shape OpenAI's SDK sends files in
        value = value[1]
    if isinstance(value, os.PathLike):
        value = os.fspath(value)
    if isinstance(value, str):
        if not os.path.isfile(value):
            return value  # an https link, a data: URL or an upload's asset_id
        with open(value, "rb") as f:
            value = f.read()
    if hasattr(value, "read"):
        value = value.read()
    if isinstance(value, (bytes, bytearray)):
        data = bytes(value)
        return f"data:{_sniff(data)};base64,{base64.b64encode(data).decode()}"
    raise _fail(400, f"can't read an image from {type(value).__name__}")


def _body(model: str, prompt: str | None, images: list[Any], params: dict[str, Any]) -> dict[str, Any]:
    """The generation request: the allowed fields only, `size` turned into a shape and resolution."""
    params = {**params, **(params.get("extra_body") or {})}
    body: dict[str, Any] = {"model": model}
    if prompt:
        body["prompt"] = prompt
    if len(images) > 3:
        raise _fail(400, "an edit takes at most 3 images")
    for field, img in zip(("image", "image_2", "image_3"), images):
        body[field] = _as_image(img)
    for k in FIELDS:
        if params.get(k) is not None:
            body.setdefault(k, _as_image(params[k]) if k in FILE_FIELDS else params[k])
    size = params.get("size")
    if size and size != "auto":
        table = EDIT_SIZES if images else TEXT_SIZES
        if size not in table:
            raise _fail(400, f"size {size} isn't one this model draws. Use one of: {', '.join(table)}")
        if "aspect_ratio" in body or "resolution" in body:
            raise _fail(400, "send size, or aspect_ratio and resolution, not both")
        body["aspect_ratio"], body["resolution"] = table[size]
    return body


def _count(params: dict[str, Any]) -> int:
    n = params.get("n") or 1
    if not isinstance(n, int) or not 1 <= n <= MAX_N:
        raise _fail(400, f"n must be 1 to {MAX_N}: each image is its own run, charged on its own")
    return n


def _format(params: dict[str, Any]) -> str:
    fmt = params.get("response_format") or "b64_json"
    if fmt not in ("b64_json", "url"):
        raise _fail(400, "response_format must be b64_json or url")
    return fmt


def _error(r: httpx.Response) -> CustomLLMError:
    try:
        err = r.json().get("error") or {}
        msg = f"{err.get('type', 'error')}: {err.get('message', r.text)}"
    except ValueError:
        msg = r.text or r.reason_phrase
    return _fail(r.status_code, msg)


def _image(gen: dict[str, Any], fmt: str, content: bytes | None) -> ImageObject:
    """The run as an OpenAI image, with TensorFactory's own details kept in provider_specific_fields."""
    result = gen.get("result") or {}
    extra = {k: gen.get(k) for k in ("id", "seed", "steps", "mode", "price_usd")}
    extra.update({k: result.get(k) for k in ("width", "height", "expires_at")})
    if fmt == "url":
        return ImageObject(url=result.get("image_url"), provider_specific_fields=extra)
    return ImageObject(b64_json=base64.b64encode(content or b"").decode(), provider_specific_fields=extra)


def _done_url(gen: dict[str, Any]) -> str | None:
    """Raise unless the run is done; then its image link (None when the run made no image file)."""
    if gen["status"] != "done":
        err = gen.get("error") or {}
        what = f"{err.get('type', '')} {err.get('message', '')}".strip()
        raise _fail(400 if gen["status"] == "failed" else 499, f"run {gen['id']} {gen['status']}: {what}")
    return (gen.get("result") or {}).get("image_url")


def _download(c: httpx.Client | httpx.AsyncClient, url: str | None, gen_id: str) -> httpx.Request:
    """The request for a finished image. The link is signed, so it goes without the API key."""
    if not url:
        raise _fail(410, f"run {gen_id} has no image to download")
    req = c.build_request("GET", url)
    req.headers.pop("Authorization", None)
    return req


class TensorFactoryImages(CustomLLM):
    """LiteLLM's custom handler for TensorFactory images. The transports are for tests (httpx transports)."""

    def __init__(self, transport: Any = None, async_transport: Any = None) -> None:
        super().__init__()
        self._transport, self._async_transport = transport, async_transport

    @staticmethod
    def _setup(model: str, prompt: str | None, images: list[Any], api_key: str | None, api_base: str | None,
               params: dict[str, Any], timeout: Any) -> tuple[str, dict[str, str], dict[str, Any], int, str, float]:
        """Everything a call needs, checked before any request: base URL, headers, body, n, format, deadline."""
        key = api_key or os.environ.get("TENSORFACTORY_API_KEY")
        if not key:
            raise _fail(401, "no API key: pass api_key or set TENSORFACTORY_API_KEY")
        base = (api_base or os.environ.get("TENSORFACTORY_BASE_URL") or DEFAULT_BASE_URL).rstrip("/")
        headers = {"Authorization": f"Bearer {key}", "User-Agent": USER_AGENT}
        seconds = timeout.read if isinstance(timeout, httpx.Timeout) else timeout
        deadline = time.monotonic() + float(seconds or 600)
        return base, headers, _body(model, prompt, images, params), _count(params), _format(params), deadline

    # ---------- sync ----------

    def _run(self, c: httpx.Client, base: str, body: dict[str, Any], fmt: str, deadline: float) -> ImageObject:
        """One run: start it, wait for it to end, and return its image."""
        r = c.post(f"{base}/generations", json=body, headers={"Idempotency-Key": str(uuid.uuid4())})
        gen = _json(r)
        while gen.get("status") not in FINAL:
            left = deadline - time.monotonic()
            if left <= 0:
                raise _late(gen["id"], self._cancel(c, base, gen["id"]))
            gen = _json(c.get(f"{base}/generations/{gen['id']}", params={"wait": _wait(left)}))
        url = _done_url(gen)
        if fmt == "url":
            return _image(gen, fmt, None)  # the link works once: whoever reads the response downloads it
        return _image(gen, fmt, _content(c.send(_download(c, url, gen["id"]))))

    @staticmethod
    def _cancel(c: httpx.Client, base: str, gen_id: str) -> httpx.Response | Exception:
        try:
            return c.post(f"{base}/generations/{gen_id}/cancel")
        except httpx.HTTPError as e:
            return e

    def _generate(self, model: str, prompt: str | None, images: list[Any], api_key: str | None,
                  api_base: str | None, params: dict[str, Any], timeout: Any, out: ImageResponse) -> ImageResponse:
        base, headers, body, n, fmt, deadline = self._setup(model, prompt, images, api_key, api_base, params, timeout)
        with httpx.Client(headers=headers, timeout=WAIT_S + 30, transport=self._transport) as c:
            out.data = [self._run(c, base, body, fmt, deadline) for _ in range(n)]
        out.created = int(time.time())
        return out

    def image_generation(self, model: str, prompt: str, api_key: str | None, api_base: str | None,
                         model_response: ImageResponse, optional_params: dict, logging_obj: Any,
                         timeout: Any = None, client: Any = None) -> ImageResponse:
        return self._generate(model, prompt, [], api_key, api_base, optional_params, timeout, model_response)

    def image_edit(self, model: str, image: Any, prompt: str, model_response: ImageResponse, api_key: str | None,
                   api_base: str | None, optional_params: dict, logging_obj: Any, timeout: Any = None,
                   client: Any = None) -> ImageResponse:
        return self._generate(model, prompt, _images(image), api_key, api_base, optional_params, timeout,
                              model_response)

    # ---------- async ----------

    @staticmethod
    async def _acancel(c: httpx.AsyncClient, base: str, gen_id: str) -> httpx.Response | Exception:
        try:
            return await c.post(f"{base}/generations/{gen_id}/cancel")
        except httpx.HTTPError as e:
            return e

    async def _arun(self, c: httpx.AsyncClient, base: str, body: dict[str, Any], fmt: str, deadline: float,
                    open_runs: set[str]) -> ImageObject:
        """One run, as _run. Its id stays in open_runs until it ends, so a failed sibling can cancel it."""
        r = await c.post(f"{base}/generations", json=body, headers={"Idempotency-Key": str(uuid.uuid4())})
        gen = _json(r)
        open_runs.add(gen["id"])
        while gen.get("status") not in FINAL:
            left = deadline - time.monotonic()
            if left <= 0:
                open_runs.discard(gen["id"])
                raise _late(gen["id"], await self._acancel(c, base, gen["id"]))
            gen = _json(await c.get(f"{base}/generations/{gen['id']}", params={"wait": _wait(left)}))
        open_runs.discard(gen["id"])
        url = _done_url(gen)
        if fmt == "url":
            return _image(gen, fmt, None)
        return _image(gen, fmt, _content(await c.send(_download(c, url, gen["id"]))))

    async def _agenerate(self, model: str, prompt: str | None, images: list[Any], api_key: str | None,
                         api_base: str | None, params: dict[str, Any], timeout: Any,
                         out: ImageResponse) -> ImageResponse:
        base, headers, body, n, fmt, deadline = self._setup(model, prompt, images, api_key, api_base, params, timeout)
        open_runs: set[str] = set()
        async with httpx.AsyncClient(headers=headers, timeout=WAIT_S + 30, transport=self._async_transport) as c:
            tasks = [asyncio.ensure_future(self._arun(c, base, body, fmt, deadline, open_runs)) for _ in range(n)]
            try:
                out.data = list(await asyncio.gather(*tasks))
            except BaseException:  # one run failed (or the call was cancelled): stop the others, here and on the API
                for t in tasks:
                    t.cancel()
                await asyncio.gather(*tasks, return_exceptions=True)
                await asyncio.gather(*(self._acancel(c, base, gid) for gid in open_runs))
                raise
        out.created = int(time.time())
        return out

    async def aimage_generation(self, model: str, prompt: str, model_response: ImageResponse, api_key: str | None,
                                api_base: str | None, optional_params: dict, logging_obj: Any, timeout: Any = None,
                                client: Any = None) -> ImageResponse:
        return await self._agenerate(model, prompt, [], api_key, api_base, optional_params, timeout, model_response)

    async def aimage_edit(self, model: str, image: Any, prompt: str, model_response: ImageResponse,
                          api_key: str | None, api_base: str | None, optional_params: dict, logging_obj: Any,
                          timeout: Any = None, client: Any = None) -> ImageResponse:
        return await self._agenerate(model, prompt, _images(image), api_key, api_base, optional_params, timeout,
                                     model_response)


def _wait(left: float) -> int:
    return max(1, min(WAIT_S, int(left)))


def _cancelled(gen_id: str, answer: httpx.Response | Exception) -> str:
    """What a cancel request did, from the API's answer: the run's state after it, or why it didn't go through."""
    status = None
    if isinstance(answer, httpx.Response) and answer.status_code < 400:
        try:
            status = answer.json().get("status")
        except ValueError:  # not the generation the API answers with: the outcome is unknown
            status = None
    if status == "cancelled":
        return f"run {gen_id} was cancelled (a cancelled run costs nothing)"
    if status in FINAL:
        return f"run {gen_id} ended {status} as it was being cancelled"
    why = f"{type(answer).__name__}" if isinstance(answer, Exception) else f"HTTP {answer.status_code}"
    return (f"run {gen_id} may still be running and charged: the cancel didn't go through ({why}). "
            f"Cancel it with POST /v1/generations/{gen_id}/cancel")


def _late(gen_id: str, answer: httpx.Response | Exception) -> CustomLLMError:
    return _fail(408, f"didn't finish in time: {_cancelled(gen_id, answer)}")


def _json(r: httpx.Response) -> dict[str, Any]:
    if r.status_code >= 400:
        raise _error(r)
    return r.json()


def _images(image: Any) -> list[Any]:
    images = list(image) if isinstance(image, list) else ([image] if image is not None else [])
    if not images:
        raise _fail(400, "an edit needs an image")
    return images


def _content(r: httpx.Response) -> bytes:
    if r.status_code >= 400:
        raise _error(r)
    return r.content


tensorfactory_images = TensorFactoryImages()


def register(handler: TensorFactoryImages | None = None) -> TensorFactoryImages:
    """Add the `tensorfactory/` provider to litellm.custom_provider_map, keeping any providers already there."""
    handler = handler or tensorfactory_images
    entries = [e for e in (litellm.custom_provider_map or []) if e.get("provider") != PROVIDER]
    litellm.custom_provider_map = [*entries, {"provider": PROVIDER, "custom_handler": handler}]
    return handler
