"""Limitador de ventana fija en memoria para el servicio de IA.

El servicio corre con un único worker (`--workers 1`) y solo es alcanzable
desde la red interna; Redis se evalúa como evolución si se escala.
"""

from __future__ import annotations

import math
import threading
import time
from dataclasses import dataclass


@dataclass
class _Bucket:
    count: int
    expires_at: float


class WindowLimiter:
    def __init__(
        self,
        limit: int,
        window_seconds: float = 60.0,
        now=time.monotonic,
    ) -> None:
        self.limit = max(1, limit)
        self.window_seconds = max(1.0, window_seconds)
        self._now = now
        self._lock = threading.Lock()
        self._buckets: dict[str, _Bucket] = {}

    def allow(self, key: str) -> tuple[bool, int]:
        """Devuelve (permitido, segundos_para_reintentar)."""
        if not key:
            return True, 0

        with self._lock:
            now = self._now()
            bucket = self._buckets.get(key)
            if bucket is None or bucket.expires_at <= now:
                self._buckets[key] = _Bucket(
                    count=1, expires_at=now + self.window_seconds
                )
                self._prune(now)
                return True, 0

            if bucket.count >= self.limit:
                retry = max(1, math.ceil(bucket.expires_at - now))
                return False, retry

            bucket.count += 1
            return True, 0

    def _prune(self, now: float) -> None:
        if len(self._buckets) <= 10_000:
            return
        for key, bucket in list(self._buckets.items()):
            if bucket.expires_at <= now:
                del self._buckets[key]
