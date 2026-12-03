"""Eval ortak araçları: veri seti okuma, önbellekli Claude istemcisi, sonuç biçimlendirme."""
from __future__ import annotations

import hashlib
import json
import os
import threading
from pathlib import Path
from types import SimpleNamespace
from typing import Any

EVAL_DIR = Path(__file__).resolve().parent
REPO_DIR = EVAL_DIR.parent
DATASETS = EVAL_DIR / "datasets"
CACHE_DIR = EVAL_DIR / "cache"
RESULTS_DIR = EVAL_DIR / "results"


class SkipComponent(Exception):
    """Bileşen ölçülemiyor (anahtar yok, araç yok): net mesajla atlanır."""


def read_jsonl(path: Path) -> list[dict[str, Any]]:
    rows = []
    for n, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = line.strip()
        if not line or line.startswith("//"):
            continue
        try:
            rows.append(json.loads(line))
        except json.JSONDecodeError as exc:
            raise ValueError(f"{path.name}:{n}: geçersiz JSON: {exc}") from exc
    return rows


def require_anthropic_key() -> None:
    if not os.getenv("ANTHROPIC_API_KEY"):
        raise SkipComponent("ANTHROPIC_API_KEY tanımlı değil (.env ya da --env-file); Claude ölçümü atlandı")


def _key(payload: Any) -> str:
    raw = json.dumps(payload, sort_keys=True, ensure_ascii=False, default=str)
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


class CachingClaude:
    """anthropic.Anthropic yerine geçer; yalnızca `messages.parse` destekler.

    Aynı istek (model, system, mesajlar, şema, max_tokens) önbellekteyse API çağrılmaz.
    Önbellek anahtarı prompt'u içerir: prompt değişince yeni çağrı yapılır.
    """

    def __init__(self, client: Any, namespace: str, *, use_cache: bool = True):
        self._client = client
        self._dir = CACHE_DIR / namespace
        self._use_cache = use_cache
        self._lock = threading.Lock()
        self.messages = self
        self.stats = {"api_calls": 0, "cache_hits": 0, "input_tokens": 0, "output_tokens": 0}

    def parse(self, *, output_format, **kwargs):
        key = _key({"kwargs": kwargs, "schema": output_format.model_json_schema()})
        path = self._dir / f"{key}.json"
        if self._use_cache and path.exists():
            data = json.loads(path.read_text(encoding="utf-8"))
            with self._lock:
                self.stats["cache_hits"] += 1
            return _response(data, output_format)

        res = self._client.messages.parse(output_format=output_format, **kwargs)
        parsed = res.parsed_output
        data = {
            "model": kwargs.get("model"),
            "stop_reason": res.stop_reason,
            "parsed": parsed.model_dump(mode="json") if parsed is not None else None,
            "usage": {"input_tokens": res.usage.input_tokens, "output_tokens": res.usage.output_tokens},
        }
        with self._lock:
            self.stats["api_calls"] += 1
            self.stats["input_tokens"] += res.usage.input_tokens
            self.stats["output_tokens"] += res.usage.output_tokens
        self._dir.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(data, ensure_ascii=False, indent=1), encoding="utf-8")
        return _response(data, output_format)


def _response(data: dict[str, Any], output_format) -> SimpleNamespace:
    parsed = output_format.model_validate(data["parsed"]) if data.get("parsed") is not None else None
    usage = data.get("usage") or {}
    return SimpleNamespace(
        parsed_output=parsed,
        stop_reason=data.get("stop_reason"),
        usage=SimpleNamespace(input_tokens=usage.get("input_tokens", 0), output_tokens=usage.get("output_tokens", 0)),
    )


def make_claude(namespace: str, *, use_cache: bool) -> CachingClaude:
    require_anthropic_key()
    import anthropic

    return CachingClaude(anthropic.Anthropic(max_retries=3), namespace, use_cache=use_cache)


# ----------------------------------------------------------- biçimlendirme

def pct(x: float | None) -> str:
    return "–" if x is None else f"%{x * 100:.0f}"


def num(x: float | None, digits: int = 0) -> str:
    return "–" if x is None else f"{x:,.{digits}f}".replace(",", ".")
