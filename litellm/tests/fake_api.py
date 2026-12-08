"""A stand-in for TensorFactory's generations API, as an httpx transport. It records every request."""

from __future__ import annotations

import json
import time

import httpx

BASE = "https://api.tensorfactory.ai/v1"
PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 24
JPEG = b"\xff\xd8\xff\xe0" + b"\x00" * 24


class FakeAPI:
    """finish: "done", "failed" or "never". running_polls: how many polls answer running before the end."""

    def __init__(self, finish: str = "done", running_polls: int = 1, post_error: tuple[int, str] | None = None):
        self.finish, self.running_polls, self.post_error = finish, running_polls, post_error
        self.requests: list[httpx.Request] = []
        self.runs: dict[str, dict] = {}
        self.downloaded: set[str] = set()

    @property
    def transport(self) -> httpx.MockTransport:
        return httpx.MockTransport(self.handle)

    def bodies(self) -> list[dict]:
        return [json.loads(r.content) for r in self.requests if r.method == "POST" and r.url.path == "/v1/generations"]

    def handle(self, req: httpx.Request) -> httpx.Response:
        self.requests.append(req)
        path = req.url.path
        if req.method == "POST" and path == "/v1/generations":
            if self.post_error:
                status, kind = self.post_error
                return httpx.Response(status, json={"error": {"type": kind, "message": f"{kind} happened"}})
            gid = f"gen-{len(self.runs) + 1}"
            self.runs[gid] = {"polls": 0, "body": json.loads(req.content)}
            return httpx.Response(202, json=self._gen(gid, "queued"))
        if req.method == "POST" and path.endswith("/cancel"):
            return httpx.Response(200, json=self._gen(path.split("/")[-2], "cancelled"))
        if req.method == "GET" and path.startswith("/v1/generations/"):
            gid = path.split("/")[-1]
            run = self.runs[gid]
            run["polls"] += 1
            if self.finish == "never" or run["polls"] <= self.running_polls:
                time.sleep(0.02)
                return httpx.Response(200, json=self._gen(gid, "running"))
            return httpx.Response(200, json=self._gen(gid, self.finish))
        if req.method == "GET" and path.startswith("/v1/files/outputs/"):
            if path in self.downloaded:
                return httpx.Response(410, json={"error": {"type": "expired", "message": "Gone."}})
            self.downloaded.add(path)
            return httpx.Response(200, content=PNG, headers={"Content-Type": "image/png"})
        return httpx.Response(404, json={"error": {"type": "not_found", "message": "No such route."}})

    @staticmethod
    def _gen(gid: str, status: str) -> dict:
        done = status == "done"
        url = f"{BASE}/files/outputs/{gid}.png?expires=1&signature=x"
        return {
            "id": gid, "status": status, "model": "qwen-image/text-to-image", "seed": 7, "steps": 4, "mode": "fast",
            "price_usd": 0.003 if status != "failed" else 0,
            "result": {"image_url": url, "width": 1024, "height": 1024, "expires_at": "2026-12-08T10:10:00Z"}
            if done else None,
            "error": {"type": "real_person", "message": "The prompt names a real person."} if status == "failed"
            else None,
        }
