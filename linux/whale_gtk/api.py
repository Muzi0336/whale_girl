from __future__ import annotations

import json
import urllib.error
import urllib.request
from dataclasses import dataclass


class ApiError(RuntimeError):
    pass


@dataclass(frozen=True)
class ApiClient:
    base_url: str = "http://127.0.0.1:8787"
    timeout: float = 8.0

    def request(self, method: str, path: str, body=None):
        payload = None if body is None else json.dumps(body, ensure_ascii=False).encode("utf-8")
        request = urllib.request.Request(
            self.base_url.rstrip("/") + path,
            data=payload,
            method=method,
            headers={"Content-Type": "application/json"} if payload is not None else {},
        )
        try:
            with urllib.request.urlopen(request, timeout=self.timeout) as response:
                raw = response.read().decode("utf-8")
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as exc:
            raw = exc.read().decode("utf-8", "replace")
            try:
                detail = json.loads(raw).get("error") or raw
            except Exception:
                detail = raw
            raise ApiError(str(detail or f"HTTP {exc.code}")) from exc
        except (urllib.error.URLError, OSError) as exc:
            raise ApiError(f"无法连接鲸鲸内核：{exc}") from exc

    def get(self, path):
        return self.request("GET", path)

    def post(self, path, body):
        return self.request("POST", path, body)
