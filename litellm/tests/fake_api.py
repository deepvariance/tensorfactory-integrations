"""A stand-in for TensorFactory's generations API, as an httpx transport. It records every request."""

from __future__ import annotations

import asyncio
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
        self.finish_by_run: dict[str, str] = {}  # a run's own end, by id ("gen-1", ...), over `finish`
        self.cancel_answer: tuple[int, str] = (200, "cancelled")  # the cancel's HTTP status and the run's status after
        self.requests: list[httpx.Request] = []
        self.runs: dict[str, dict] = {}
        self.downloaded: set[str] = set()

    @property
    def transport(self) -> httpx.MockTransport:
        return httpx.MockTransport(self.handle)

    @property
    def async_transport(self) -> httpx.MockTransport:
        """The same API for async clients. Each request yields to the event loop, as a real one does."""
        async def ahandle(req: httpx.Request) -> httpx.Response:
            await asyncio.sleep(0.005)
            return self.handle(req)
        return httpx.MockTransport(ahandle)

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
            code, status = self.cancel_answer
            if code >= 400:
                return httpx.Response(code, json={"error": {"type": "unavailable", "message": "Try again."}})
            if not status:
                return httpx.Response(code)
            return httpx.Response(200, json=self._gen(path.split("/")[-2], status))
        if req.method == "GET" and path.startswith("/v1/generations/"):
            gid = path.split("/")[-1]
            run = self.runs[gid]
            run["polls"] += 1
            finish = self.finish_by_run.get(gid, self.finish)
            if finish == "never" or run["polls"] <= self.running_polls:
                time.sleep(0.02)
                return httpx.Response(200, json=self._gen(gid, "running"))
            return httpx.Response(200, json=self._gen(gid, finish))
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
