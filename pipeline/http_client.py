"""Shared HTTP client for Piru pipeline fetchers and audits.

Centralizes User-Agent, gzip (including double-gzipped dynamic edge responses),
timeouts, and retry/backoff honoring ``Retry-After`` on 429 and transient 5xx /
transport errors. Built on ``httpx`` for Python 3.15+.
"""

import gzip
import random
import time
from collections.abc import Mapping
from datetime import UTC, datetime
from email.utils import parsedate_to_datetime
from typing import Any

import httpx

DEFAULT_USER_AGENT = (
    "Piru-DataFetcher/2.0 (+https://github.com/kageroumado/piru; first-party data snapshot)"
)
RETRYABLE_STATUSES = frozenset({408, 425, 429, 500, 502, 503, 504})


def _retry_after_seconds(header: str | None) -> float | None:
    if not header:
        return None
    text = header.strip()
    try:
        return max(0.0, float(text))
    except ValueError:
        pass
    try:
        dt = parsedate_to_datetime(text)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=UTC)
        return max(0.0, (dt - datetime.now(UTC)).total_seconds())
    except TypeError, ValueError, OverflowError:
        return None


def decompress_if_gzipped(raw: bytes) -> bytes:
    """Peel any remaining gzip layers (handles double-gzipped CDN responses)."""
    while raw[:2] == b"\x1f\x8b":
        raw = gzip.decompress(raw)
    return raw


def create_client(
    *,
    timeout: float = 60.0,
    user_agent: str = DEFAULT_USER_AGENT,
    headers: Mapping[str, str] | None = None,
    http2: bool = False,
    follow_redirects: bool = True,
) -> httpx.Client:
    """Build a configured ``httpx.Client`` with consistent headers and pooling."""
    merged = {
        "User-Agent": user_agent,
        "Accept-Encoding": "gzip, deflate",
    }
    if headers:
        merged.update(headers)
    return httpx.Client(
        timeout=httpx.Timeout(timeout),
        headers=merged,
        http2=http2,
        follow_redirects=follow_redirects,
    )


def request_with_retry(
    client: httpx.Client,
    method: str,
    url: str,
    *,
    retries: int = 4,
    base_delay: float = 1.0,
    max_delay: float = 60.0,
    **kwargs: Any,
) -> httpx.Response:
    """Issue an HTTP request with exponential backoff and ``Retry-After`` support."""
    last_exc: Exception | None = None
    for attempt in range(retries + 1):
        try:
            resp = client.request(method, url, **kwargs)
        except (httpx.TransportError, httpx.TimeoutException) as exc:
            last_exc = exc
            if attempt >= retries:
                raise
            delay = min(max_delay, base_delay * (2**attempt)) + random.uniform(0.0, 0.5)
            time.sleep(delay)
            continue

        if resp.status_code not in RETRYABLE_STATUSES or attempt >= retries:
            resp.raise_for_status()
            return resp

        retry_after = _retry_after_seconds(resp.headers.get("Retry-After"))
        delay = (
            min(max_delay, retry_after)
            if retry_after is not None
            else min(max_delay, base_delay * (2**attempt)) + random.uniform(0.0, 0.5)
        )
        time.sleep(delay)

    assert last_exc is not None
    raise last_exc


def get_json(
    url: str,
    *,
    client: httpx.Client | None = None,
    params: Mapping[str, Any] | None = None,
    headers: Mapping[str, str] | None = None,
    timeout: float = 60.0,
    retries: int = 4,
) -> Any:
    """GET a JSON document, peeling any extra gzip layers."""
    if client is not None:
        resp = request_with_retry(
            client, "GET", url, params=params, headers=headers, retries=retries
        )
        raw = decompress_if_gzipped(resp.content)
        import json

        return json.loads(raw)
    with create_client(timeout=timeout, headers=headers) as own:
        return get_json(url, client=own, params=params, retries=retries)


def post_json(
    url: str,
    payload: Any,
    *,
    client: httpx.Client | None = None,
    headers: Mapping[str, str] | None = None,
    timeout: float = 60.0,
    retries: int = 4,
) -> Any:
    """POST JSON and decode the JSON response with retries."""
    if client is not None:
        resp = request_with_retry(
            client, "POST", url, json=payload, headers=headers, retries=retries
        )
        raw = decompress_if_gzipped(resp.content)
        import json

        return json.loads(raw)
    with create_client(timeout=timeout, headers=headers) as own:
        return post_json(url, payload, client=own, retries=retries)
