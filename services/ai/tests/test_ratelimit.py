from __future__ import annotations

from app.core.ratelimit import WindowLimiter


def test_limiter_blocks_after_limit_and_recovers() -> None:
    now = [0.0]
    limiter = WindowLimiter(2, window_seconds=60, now=lambda: now[0])

    assert limiter.allow("k") == (True, 0)
    assert limiter.allow("k") == (True, 0)

    allowed, retry = limiter.allow("k")
    assert not allowed
    assert retry == 60

    now[0] = 60.5
    assert limiter.allow("k") == (True, 0)


def test_limiter_keys_are_independent() -> None:
    limiter = WindowLimiter(1, window_seconds=60, now=lambda: 0.0)
    assert limiter.allow("a")[0]
    assert not limiter.allow("a")[0]
    assert limiter.allow("b")[0]


def test_limiter_retry_is_at_least_one_second() -> None:
    now = [0.0]
    limiter = WindowLimiter(1, window_seconds=2, now=lambda: now[0])
    assert limiter.allow("k")[0]
    now[0] = 1.9
    allowed, retry = limiter.allow("k")
    assert not allowed
    assert retry == 1


def test_limiter_ignores_empty_key() -> None:
    limiter = WindowLimiter(1)
    assert limiter.allow("") == (True, 0)
    assert limiter.allow("") == (True, 0)
