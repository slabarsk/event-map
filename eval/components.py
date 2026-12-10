"""Bileşen çalıştırıcıları. Her biri veri setini okur, AI bileşenini çağırır, skor sözlüğü döndürür.

Üretimdeki kod doğrudan kullanılır (crawler.extract, crawler.price, crawler.dedup,
supabase/functions/nl-search); prompt'lar tek yerde durur.
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from typing import Any, Callable

from . import scoring
from .common import CACHE_DIR, DATASETS, EVAL_DIR, REPO_DIR, SkipComponent, make_claude, read_jsonl

WORKERS = int(os.getenv("EVAL_WORKERS", "4"))


def _map(fn: Callable[[dict[str, Any]], dict[str, Any]], rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        return list(pool.map(fn, rows))


def _limit(rows: list[dict[str, Any]], limit: int | None) -> list[dict[str, Any]]:
    return rows[:limit] if limit else rows


# ----------------------------------------------------------------- çıkarım

def run_extraction(*, limit: int | None, use_cache: bool) -> dict[str, Any]:
    from crawler.extract.extractor import extract_events
    from crawler.models import RawItem

    rows = _limit(read_jsonl(DATASETS / "extraction.jsonl"), limit)
    claude = make_claude("extraction", use_cache=use_cache)

    def one(row: dict[str, Any]) -> dict[str, Any]:
        text = (DATASETS / "extraction" / row["page"]).read_text(encoding="utf-8")
        item = RawItem(url=row["url"], external_id=row["url"], text=text, hint=row["hint"])
        try:
            events, _ = extract_events(claude, item, now=datetime.fromisoformat(row["now"]))
        except Exception as exc:  # tek sayfa hatası ölçümü durdurmaz
            return {"id": row["id"], "error": f"{type(exc).__name__}: {exc}",
                    **scoring.score_extraction_page([], row["expected"])}
        preds = [e.model_dump() for e in events]
        return {"id": row["id"], **scoring.score_extraction_page(preds, row["expected"]),
                "predicted": [_brief(p) for p in preds]}

    pages = _map(one, rows)
    return {"summary": scoring.aggregate_extraction(pages), "items": pages, "usage": claude.stats}


def _brief(p: dict[str, Any]) -> dict[str, Any]:
    keys = ("title", "starts_at", "venue_name", "price_min", "price_max", "is_free",
            "requires_registration", "category", "in_izmir")
    return {k: p.get(k) for k in keys}


# ----------------------------------------------------------------- NL arama

NL_SCRIPT = EVAL_DIR / "nlsearch_eval.ts"


def run_nlsearch(*, limit: int | None, use_cache: bool) -> dict[str, Any]:
    """Kural tabanlı ve Claude yolunu Deno betiğiyle (üretimdeki filter.ts/claude.ts) ölçer."""
    deno = shutil.which("deno")
    if not deno:
        raise SkipComponent("deno bulunamadı; NL arama ölçümü atlandı (https://deno.land)")
    rows = _limit(read_jsonl(DATASETS / "nlsearch.jsonl"), limit)
    modes = ["rules"] + (["claude"] if os.getenv("ANTHROPIC_API_KEY") else [])
    payload = {"now": _nl_now(), "queries": [{"id": r["id"], "query": r["query"]} for r in rows],
               "modes": modes, "cache_dir": str(CACHE_DIR / "nlsearch"), "use_cache": use_cache}
    proc = subprocess.run(
        [deno, "run", "--allow-env", "--allow-net=api.anthropic.com", "--allow-read", "--allow-write="
         + str(CACHE_DIR), str(NL_SCRIPT)],
        input=json.dumps(payload), capture_output=True, text=True, cwd=REPO_DIR, timeout=900,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"nlsearch_eval.ts başarısız:\n{proc.stderr[-2000:]}")
    out = json.loads(proc.stdout)

    result: dict[str, Any] = {"summary": {}, "items": [], "usage": out.get("usage", {})}
    if "claude" not in modes:
        result["skipped"] = ["claude: ANTHROPIC_API_KEY tanımlı değil"]
    for mode in modes:
        preds = out["results"][mode]
        pairs = [(preds.get(r["id"]), r["expected"]) for r in rows]
        result["summary"][mode] = scoring.score_nl(pairs)
    for r in rows:
        item = {"id": r["id"], "query": r["query"], "expected": r["expected"]}
        for mode in modes:
            pred = out["results"][mode].get(r["id"])
            item[mode] = pred
            item[f"{mode}_wrong"] = [] if pred is None else [
                f for f in scoring.NL_FIELDS if not scoring.nl_field_correct(f, pred, r["expected"])]
        result["items"].append(item)
    return result


def _nl_now() -> str:
    # Sabit "şu an": tekrar çalıştırmada aynı prompt (önbellek) ve aynı göreli ifadeler.
    return "2026-11-26T14:05:00+03:00"  # Perşembe


# ----------------------------------------------------------------- fiyat

def run_price(*, limit: int | None, use_cache: bool) -> dict[str, Any]:
    """Fiyatı bilinen etkinliklerde fiyat gizlenir; ajanın tahmin adımı (_estimate) ölçülür.
    Benzer örnekler canlı DB yerine veri setinin geri kalanından (leave-one-out) gelir."""
    from crawler.models import NormalizedEvent
    from crawler.price.agent import PriceAgent

    all_rows = read_jsonl(DATASETS / "price.jsonl")
    # Aynı oyunun başka mekândaki kaydı yalnızca örnek havuzunda durur (eval: false).
    rows = _limit([r for r in all_rows if r.get("eval", True)], limit)
    claude = make_claude("price", use_cache=use_cache)

    def one(row: dict[str, Any]) -> dict[str, Any]:
        similar = lambda venue, category: _similar(all_rows, row, venue, category)  # noqa: E731
        agent = PriceAgent(claude, search=False, similar=similar)
        ev = NormalizedEvent(
            title=row["title"], description=row.get("description"),
            starts_at=datetime.fromisoformat(row["starts_at"]), ends_at=None,
            venue_name=row["venue"], address=None, category=row["category"],
            price_min=None, price_max=None, price_status="unknown",
        )
        try:
            est = agent._estimate(ev)
        except Exception as exc:
            return {"id": row["id"], "error": f"{type(exc).__name__}: {exc}", "estimate": None,
                    "true": [row["price_min"], row["price_max"]]}
        return {"id": row["id"], "title": row["title"],
                "estimate": [est["price_min"], est["price_max"]] if est else None,
                "true": [row["price_min"], row["price_max"]]}

    items = _map(one, rows)
    summary = scoring.score_price([(tuple(i["estimate"]) if i["estimate"] else None, tuple(i["true"]))
                                   for i in items])
    return {"summary": summary, "items": items, "usage": claude.stats}


def _similar(rows: list[dict[str, Any]], target: dict[str, Any], venue: str, category: str,
             limit: int = 15) -> list[dict[str, Any]]:
    """db.similar_priced_events'in çevrimdışı karşılığı: aynı mekân ya da aynı kategori,
    hedef etkinliğin kendisi (aynı başlık) hariç, en yeni tarihten geriye."""
    t = scoring.norm_text(target["title"])
    out = [r for r in rows
           if scoring.norm_text(r["title"]) != t and (r["venue"] == venue or r["category"] == category)]
    out.sort(key=lambda r: r["starts_at"], reverse=True)
    return [{"title": r["title"], "category": r["category"], "price_min": r["price_min"],
             "price_max": r["price_max"], "venue": r["venue"]} for r in out[:limit]]


# ----------------------------------------------------------------- dedup

# find_event_candidates (supabase/migrations/20261203120000_dedup_same_time_candidates.sql) ile aynı.
SQL_MIN_SIM = 0.25
SQL_SAME_TIME_MINUTES = 30

def run_dedup(*, limit: int | None, use_cache: bool) -> dict[str, Any]:
    """Her çift için iki karar ölçülür:
    - claude: Claude'un evet/hayır kararı (tüm çiftlerde, prompt kalitesi)
    - pipeline: üretimdeki akış (SQL: benzerlik >= 0.25 ya da başlangıç ±30 dk -> otomatik: aynı normalize başlık ya da >= 0.75 ve
      başlangıç farkı <= 30 dk -> Claude)
    Başlık benzerliği pg_trgm'nin Python yaklaşımıdır (scoring.trgm_similarity)."""
    from crawler.dedup.merge import DedupAgent, is_auto_match, start_gap_minutes
    from crawler.models import NormalizedEvent

    rows = _limit(read_jsonl(DATASETS / "dedup.jsonl"), limit)
    claude = make_claude("dedup", use_cache=use_cache)

    def one(row: dict[str, Any]) -> dict[str, Any]:
        a, b = row["a"], row["b"]
        sim = scoring.trgm_similarity(a["title"], b["title"])
        ev = NormalizedEvent(
            title=a["title"], description=a.get("description"),
            starts_at=datetime.fromisoformat(a["starts_at"]), ends_at=None,
            venue_name=a["venue"], address=None, category=a["category"],
            price_min=None, price_max=None,
        )
        cand = {"id": "b", "title": b["title"], "starts_at": b["starts_at"], "venue_name": b["venue"],
                "category": b["category"], "description": b.get("description"),
                "distance_m": b.get("distance_m", 0.0), "title_sim": round(sim, 3)}
        agent = DedupAgent(claude)
        try:
            said_same = agent._ask_claude(ev, cand)
            error = None
        except Exception as exc:
            said_same, error = None, f"{type(exc).__name__}: {exc}"
        gap = start_gap_minutes(a["starts_at"], b["starts_at"])
        auto = is_auto_match(a["title"], b["title"], sim, gap)
        gate = sim >= SQL_MIN_SIM or (gap is not None and gap <= SQL_SAME_TIME_MINUTES)
        stage = "sql_reject" if not gate else "auto" if auto else "claude"
        pipeline = False if stage == "sql_reject" else True if stage == "auto" else said_same
        return {"id": row["id"], "same": row["same"], "title_sim": round(sim, 3), "stage": stage,
                "claude": said_same, "pipeline": pipeline, "error": error,
                "a": a["title"], "b": b["title"]}

    items = _map(one, rows)
    asked = [i for i in items if i["stage"] == "claude"]
    summary = {
        "claude_all": scoring.score_binary([(i["claude"], i["same"]) for i in items]),
        "claude_ambiguous": scoring.score_binary([(i["claude"], i["same"]) for i in asked]),
        "pipeline": scoring.score_binary([(i["pipeline"], i["same"]) for i in items]),
        "stages": {s: sum(1 for i in items if i["stage"] == s) for s in ("sql_reject", "auto", "claude")},
        "positives": sum(1 for i in items if i["same"]),
        "negatives": sum(1 for i in items if not i["same"]),
    }
    return {"summary": summary, "items": items, "usage": claude.stats}


# --------------------------------------------------------------- geocoding

def run_geocoding(*, limit: int | None, use_cache: bool) -> dict[str, Any]:
    """Yeni mekânın konumu: crawler'ın kullandığı geocode_venue, OSM'den alınan gerçek konumla.

    Mapbox'ı gerçekten çağırır (önbellek yok; ~30-60 istek). Claude kullanılmaz.
    """
    if not os.getenv("MAPBOX_SECRET_TOKEN"):
        raise SkipComponent("MAPBOX_SECRET_TOKEN tanımlı değil; geocoding ölçümü atlandı")
    from crawler.geocode.mapbox import geocode_venue

    rows = _limit(read_jsonl(DATASETS / "geocoding.jsonl"), limit)
    stats = {"api_calls": 0, "cache_hits": 0, "input_tokens": 0, "output_tokens": 0}

    def one(row: dict[str, Any]) -> dict[str, Any]:
        base = {"id": row["id"], "name": row["name"], "address": row.get("address"),
                "tolerance_m": row["tolerance_m"]}
        try:
            point = geocode_venue(row["name"], row.get("address"))
        except Exception as exc:  # tek mekân hatası ölçümü durdurmaz
            return {**base, "error": f"{type(exc).__name__}: {exc}", "error_m": None}
        if point is None:
            return {**base, "error_m": None, "label": None}
        err = scoring.haversine_m(point.lat, point.lng, row["lat"], row["lng"])
        return {**base, "error_m": round(err), "label": point.label,
                "hit": err <= row["tolerance_m"]}

    items = _map(one, rows)
    summary = scoring.score_geocoding([(i["error_m"], i["tolerance_m"]) for i in items])
    return {"summary": summary, "items": items, "usage": stats}


COMPONENTS: dict[str, Callable[..., dict[str, Any]]] = {
    "extraction": run_extraction,
    "nlsearch": run_nlsearch,
    "price": run_price,
    "dedup": run_dedup,
    "geocoding": run_geocoding,
}
