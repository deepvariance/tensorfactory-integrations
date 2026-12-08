"""A small, dependency-free client for TensorFactory's OpenAI-compatible API."""

from __future__ import annotations

import json
import os
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

DEFAULT_BASE_URL = "https://api.tensorfactory.ai/v1"
USER_AGENT = "tensorfactory-python/0.1.0"


class TensorFactoryError(Exception):
    """An API error: `status` is the HTTP status (0 when the request never got an answer), `body` the parsed answer."""

    def __init__(self, status: int, message: str, body: Any = None):
        super().__init__(f"{status}: {message}" if status else message)
        self.status, self.body = status, body


def _saved_key() -> str | None:
    """The key install.sh saved, in $XDG_CONFIG_HOME/tensorfactory/api_key (default ~/.config)."""
    home = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    try:
        return (home / "tensorfactory" / "api_key").read_text().strip() or None
    except OSError:
        return None


class TensorFactory:
    """Client for the API.

    api_key: defaults to TENSORFACTORY_API_KEY, then the key install.sh saved.
    base_url: defaults to TENSORFACTORY_BASE_URL, then https://api.tensorfactory.ai/v1.
    """

    def __init__(self, api_key: str | None = None, base_url: str | None = None, timeout: float = 120):
        self.api_key = api_key or os.environ.get("TENSORFACTORY_API_KEY") or _saved_key()
        if not self.api_key:
            raise TensorFactoryError(0, "no API key: set TENSORFACTORY_API_KEY or run `tensorfactory login`")
        self.base_url = (base_url or os.environ.get("TENSORFACTORY_BASE_URL") or DEFAULT_BASE_URL).rstrip("/")
        self.timeout = timeout

    def _request(self, method: str, path: str, body: dict[str, Any] | None = None) -> Any:
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(self.base_url + path, data=data, method=method, headers={
            "Authorization": f"Bearer {self.api_key}",
            "Content-Type": "application/json",
            "User-Agent": USER_AGENT,
        })
        try:
            with urllib.request.urlopen(req, timeout=self.timeout) as r:
                return json.loads(r.read() or b"null")
        except urllib.error.HTTPError as e:
            raw = e.read()
            try:
                parsed = json.loads(raw)
            except ValueError:
                parsed = raw.decode(errors="replace")
            err = parsed.get("error") if isinstance(parsed, dict) else None
            msg = (err.get("message") if isinstance(err, dict) else err) or e.reason
            raise TensorFactoryError(e.code, str(msg), parsed) from None
        except urllib.error.URLError as e:
            raise TensorFactoryError(0, f"couldn't reach {self.base_url}: {e.reason}") from None
        except (OSError, ValueError) as e:  # timeouts, dropped connections, a body that isn't JSON
            raise TensorFactoryError(0, f"no usable answer from {self.base_url}: {e}") from None

    def models(self) -> list[dict[str, Any]]:
        """The models you can call, as GET /models lists them."""
        return self._request("GET", "/models")["data"]

    def chat(self, model: str, messages: list[dict[str, Any]], **params: Any) -> dict[str, Any]:
        """POST /chat/completions; extra keyword arguments (max_tokens, temperature, tools...) go into the body."""
        return self._request("POST", "/chat/completions", {"model": model, "messages": messages, **params})

    def ask(self, model: str, prompt: str, **params: Any) -> str:
        """One user message in, the reply's text out."""
        return self.chat(model, [{"role": "user", "content": prompt}], **params)["choices"][0]["message"]["content"]
