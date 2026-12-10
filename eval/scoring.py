"""Skorlama fonksiyonları (ağ gerektirmez; eval/tests altında birim testleri var).

Her bileşen için tahmin ile elle etiketlenmiş beklenen çıktıyı karşılaştırır.
"""
from __future__ import annotations

import math
import re
import statistics
from datetime import datetime, timedelta, timezone
from typing import Any, Iterable

_TR_MAP = str.maketrans("İIıŞşĞğÜüÖöÇçÂâÎîÛû", "iiissgguuooccaaiiuu")
IST = timezone(timedelta(hours=3))


# --------------------------------------------------------------------- metin

def norm_text(text: str | None) -> str:
    """Küçük harf, Türkçe harf sadeleştirme, noktalama yerine boşluk."""
    t = (text or "").translate(_TR_MAP).lower()
    return re.sub(r"[^a-z0-9]+", " ", t).strip()


def _tokens(text: str | None) -> set[str]:
    return set(norm_text(text).split())


def text_match(pred: str | None, gold: str | None, alts: Iterable[str] = (), *, jaccard: float = 0.6) -> bool:
    """Ad/mekân eşleşmesi: normalize eşitlik, biri diğerini içeriyor ya da kelime Jaccard >= eşik."""
    p = norm_text(pred)
    if not p:
        return not norm_text(gold) and not list(alts)
    for g in [gold, *alts]:
        g = norm_text(g)
        if not g:
            continue
        if p == g or f" {g} " in f" {p} " or f" {p} " in f" {g} ":
            return True
        a, b = set(p.split()), set(g.split())
        if len(a & b) / len(a | b) >= jaccard:
            return True
    return False


# ---------------------------------------------------------------- pg_trgm

def trigrams(text: str) -> set[str]:
    """pg_trgm'nin kelime trigramları: her kelime '  kelime ' biçiminde doldurulur."""
    out: set[str] = set()
    for word in norm_text(text).split():
        padded = f"  {word} "
        out.update(padded[i:i + 3] for i in range(len(padded) - 2))
    return out


def trgm_similarity(a: str, b: str) -> float:
    """pg_trgm similarity() yaklaşımı (normalize_text + trigram Jaccard)."""
    ta, tb = trigrams(a), trigrams(b)
    if not ta or not tb:
        return 0.0
    return len(ta & tb) / len(ta | tb)


# ------------------------------------------------------------------ zaman

def parse_dt(value: str | None) -> datetime | None:
    if not value:
        return None
    try:
        dt = datetime.fromisoformat(str(value).strip())
    except ValueError:
        return None
    return dt if dt.tzinfo else dt.replace(tzinfo=IST)


def same_instant(pred: str | None, gold: str | None) -> bool:
    p, g = parse_dt(pred), parse_dt(gold)
    if g is None:
        return p is None
    return p is not None and p == g


def _num_eq(a: float | None, b: float | None, tol: float = 0.5) -> bool:
    if a is None or b is None:
        return a is None and b is None
    return abs(float(a) - float(b)) <= tol


def price_match(pred: dict[str, Any], gold: dict[str, Any]) -> bool:
    """price_min ve price_max birlikte doğru mu (TL, 0.5 tolerans). Ücretsizde fiyatlar null ya da 0 olabilir."""
    if gold.get("is_free"):
        return all(pred.get(k) in (None, 0, 0.0) for k in ("price_min", "price_max"))
    return _num_eq(pred.get("price_min"), gold.get("price_min")) and _num_eq(pred.get("price_max"), gold.get("price_max"))


# ------------------------------------------------------------- çıkarım

EXTRACTION_FIELDS = ("title", "starts_at", "venue", "price", "is_free", "requires_registration", "category")


def field_scored(field: str, gold: dict[str, Any]) -> bool:
    """Beklenen kayıtta bulunmayan alan skorlanmaz (ör. tek mekânlı kaynakta venue)."""
    return ("price_min" in gold) if field == "price" else field in gold


def field_correct(field: str, pred: dict[str, Any], gold: dict[str, Any]) -> bool:
    """Alan doğru mu. Belirsiz durumlar için beklenen kayıtta `<alan>_alts` kabul edilen alternatifleri verir."""
    if field == "title":
        return text_match(pred.get("title"), gold["title"], gold.get("title_alts", ()))
    if field == "venue":
        return text_match(pred.get("venue_name"), gold["venue"], gold.get("venue_alts", ()))
    if field == "price":
        return price_match(pred, gold)
    accepted = [gold[field], *gold.get(f"{field}_alts", ())]
    if field == "starts_at":
        return any(same_instant(pred.get("starts_at"), g) for g in accepted)
    return pred.get(field) in accepted


def _pair_score(pred: dict[str, Any], gold: dict[str, Any]) -> float:
    """Eşleştirme için benzerlik: başlık + başlangıç zamanı (+ mekân)."""
    s = 0.0
    if text_match(pred.get("title"), gold["title"], gold.get("title_alts", ())):
        s += 2
    if "starts_at" in gold:
        p, g = parse_dt(pred.get("starts_at")), parse_dt(gold["starts_at"])
        if p and g and p == g:
            s += 2
        elif p and g and p.date() == g.date():
            s += 1
    if "venue" in gold and text_match(pred.get("venue_name"), gold["venue"], gold.get("venue_alts", ())):
        s += 0.5
    return s


def match_events(preds: list[dict[str, Any]], golds: list[dict[str, Any]]) -> list[tuple[int, int]]:
    """Açgözlü eşleştirme: en yüksek skorlu (tahmin, beklenen) çiftlerden başlayarak.
    Skoru 2'den küçük (ne başlık ne zaman tutan) çiftler eşleşmez."""
    cands = sorted(
        ((_pair_score(p, g), i, j) for i, p in enumerate(preds) for j, g in enumerate(golds)),
        reverse=True,
    )
    used_p: set[int] = set()
    used_g: set[int] = set()
    pairs = []
    for s, i, j in cands:
        if s < 2 or i in used_p or j in used_g:
            continue
        used_p.add(i)
        used_g.add(j)
        pairs.append((i, j))
    return pairs


def score_extraction_page(preds: list[dict[str, Any]], golds: list[dict[str, Any]]) -> dict[str, Any]:
    """Bir sayfanın skoru. Yalnızca in_izmir=true tahminler sayılır (pipeline diğerlerini atar).
    Alan doğruluğu beklenen etkinlik başına: eşleşmeyen beklenen etkinlikte tüm alanlar yanlış sayılır.
    Beklenen kayıtta bulunmayan alan (ör. tek mekânlı kaynakta venue) skorlanmaz."""
    preds = [p for p in preds if p.get("in_izmir", True)]
    pairs = match_events(preds, golds)
    matched = {j: i for i, j in pairs}
    fields: dict[str, list[int]] = {f: [0, 0] for f in EXTRACTION_FIELDS}  # [doğru, toplam]
    errors = []
    for j, gold in enumerate(golds):
        i = matched.get(j)
        for f in EXTRACTION_FIELDS:
            if not field_scored(f, gold):
                continue
            fields[f][1] += 1
            ok = i is not None and field_correct(f, preds[i], gold)
            fields[f][0] += int(ok)
            if not ok and i is not None:
                errors.append({"field": f, "expected": _gold_value(f, gold), "got": _pred_value(f, preds[i]),
                               "title": gold["title"]})
        if i is None:
            errors.append({"field": "event", "expected": gold["title"], "got": None})
    for i, p in enumerate(preds):
        if i not in {a for a, _ in pairs}:
            errors.append({"field": "event", "expected": None, "got": p.get("title")})
    return {
        "tp": len(pairs),
        "fp": len(preds) - len(pairs),
        "fn": len(golds) - len(pairs),
        "fields": fields,
        "errors": errors,
    }


def _gold_value(field: str, gold: dict[str, Any]) -> Any:
    if field == "price":
        return [gold.get("price_min"), gold.get("price_max")] if not gold.get("is_free") else "ücretsiz"
    return gold.get("venue" if field == "venue" else field)


def _pred_value(field: str, pred: dict[str, Any]) -> Any:
    if field == "price":
        return [pred.get("price_min"), pred.get("price_max")]
    return pred.get("venue_name" if field == "venue" else field)


def prf(tp: int, fp: int, fn: int) -> dict[str, float | None]:
    p = tp / (tp + fp) if tp + fp else None
    r = tp / (tp + fn) if tp + fn else None
    f1 = 2 * p * r / (p + r) if p and r else (0.0 if p is not None and r is not None else None)
    return {"precision": p, "recall": r, "f1": f1}


def aggregate_extraction(pages: list[dict[str, Any]]) -> dict[str, Any]:
    tp = sum(p["tp"] for p in pages)
    fp = sum(p["fp"] for p in pages)
    fn = sum(p["fn"] for p in pages)
    fields = {}
    for f in EXTRACTION_FIELDS:
        ok = sum(p["fields"][f][0] for p in pages)
        n = sum(p["fields"][f][1] for p in pages)
        fields[f] = {"correct": ok, "total": n, "accuracy": ok / n if n else None}
    return {"events": {"tp": tp, "fp": fp, "fn": fn, **prf(tp, fp, fn)}, "fields": fields,
            "pages": len(pages)}


# ------------------------------------------------------------- NL arama

NL_FIELDS = ("categories", "free_only", "max_price", "time_window", "near_me", "radius_m")


def nl_field_correct(field: str, pred: dict[str, Any], gold: dict[str, Any]) -> bool:
    if field == "categories":
        return set(pred.get("categories") or []) == set(gold.get("categories") or [])
    if field in ("max_price", "radius_m"):
        return _num_eq(pred.get(field), gold.get(field))
    return pred.get(field) == gold.get(field)


def score_nl(pairs: list[tuple[dict[str, Any] | None, dict[str, Any]]]) -> dict[str, Any]:
    """pairs: (tahmin ya da None (hata), beklenen). Alan doğruluğu ve tam eşleşme oranı."""
    fields = {f: 0 for f in NL_FIELDS}
    exact = 0
    for pred, gold in pairs:
        if pred is None:
            continue
        oks = [nl_field_correct(f, pred, gold) for f in NL_FIELDS]
        for f, ok in zip(NL_FIELDS, oks):
            fields[f] += int(ok)
        exact += int(all(oks))
    n = len(pairs)
    return {
        "n": n,
        "exact_match": exact / n if n else None,
        "fields": {f: (c / n if n else None) for f, c in fields.items()},
    }


# ------------------------------------------------------------- fiyat

def score_price(rows: list[tuple[tuple[float, float] | None, tuple[float, float]]]) -> dict[str, Any]:
    """rows: (tahmin (min, max) ya da None, gerçek (min, max)).

    - mae_mid: aralık orta noktaları arasındaki ortalama mutlak hata (TL)
    - mape_mid / median_ape_mid: orta noktada göreli hata
    - mid_in_range: gerçek orta nokta tahmin aralığına düşüyor mu
    - overlap: gerçek fiyat aralığı ile tahmin aralığı kesişiyor mu (en az bir bilet kategorisi aralıkta)
    - width_ratio: ortalama max/min oranı (tahmin ve gerçek); aralığı genişleterek isabet "kazanmayı" gösterir
    """
    abs_err, rel_err, mid_hit, overlap, n_ok = [], [], 0, 0, 0
    est_w, true_w = [], []
    for est, true in rows:
        if est is None:
            continue
        n_ok += 1
        emid, tmid = (est[0] + est[1]) / 2, (true[0] + true[1]) / 2
        abs_err.append(abs(emid - tmid))
        rel_err.append(abs(emid - tmid) / tmid if tmid else 0.0)
        mid_hit += int(est[0] <= tmid <= est[1])
        overlap += int(est[0] <= true[1] and true[0] <= est[1])
        if est[0] > 0 and true[0] > 0:
            est_w.append(est[1] / est[0])
            true_w.append(true[1] / true[0])
    n = len(rows)
    return {
        "n": n,
        "answered": n_ok,
        "mae_mid": statistics.fmean(abs_err) if abs_err else None,
        "mape_mid": statistics.fmean(rel_err) if rel_err else None,
        "median_ape_mid": statistics.median(rel_err) if rel_err else None,
        "mid_in_range": mid_hit / n if n else None,
        "overlap": overlap / n if n else None,
        "width_ratio_est": statistics.fmean(est_w) if est_w else None,
        "width_ratio_true": statistics.fmean(true_w) if true_w else None,
    }


# ------------------------------------------------------------- dedup

def score_binary(rows: list[tuple[bool | None, bool]]) -> dict[str, Any]:
    """rows: (tahmin ya da None (hata/atlandı), gerçek). None tahmin 'farklı' sayılır."""
    tp = sum(1 for p, g in rows if p and g)
    fp = sum(1 for p, g in rows if p and not g)
    fn = sum(1 for p, g in rows if not p and g)
    tn = sum(1 for p, g in rows if not p and not g)
    n = len(rows)
    errors = sum(1 for p, _ in rows if p is None)
    return {"n": n, "tp": tp, "fp": fp, "fn": fn, "tn": tn, "errors": errors,
            "accuracy": (tp + tn) / n if n else None, **prf(tp, fp, fn)}


# ------------------------------------------------------------- geocoding

def haversine_m(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    r = 6_371_000.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp, dl = p2 - p1, math.radians(lng2 - lng1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))


def score_geocoding(rows: list[tuple[float | None, float]]) -> dict[str, Any]:
    """rows: (hata metre ya da None (konum yok / API hatası), kabul eşiği metre).

    - hit: konum eşik içinde (mekânın kendisi ya da hemen yanı)
    - within_1km: 1 km içinde (en azından doğru semt)
    - missing: konum dönmedi (pipeline etkinliği atlar)
    - median_m / p90_m: dönen konumlarda hata
    """
    n = len(rows)
    errs = sorted(e for e, _ in rows if e is not None)
    hits = sum(1 for e, tol in rows if e is not None and e <= tol)
    near = sum(1 for e, _ in rows if e is not None and e <= 1000)

    def q(p: float) -> float | None:
        return errs[min(len(errs) - 1, int(round(p * (len(errs) - 1))))] if errs else None

    return {
        "n": n,
        "hit": hits / n if n else None,
        "within_1km": near / n if n else None,
        "missing": (n - len(errs)) / n if n else None,
        "median_m": statistics.median(errs) if errs else None,
        "p90_m": q(0.9),
    }
