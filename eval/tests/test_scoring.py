"""Skorlama fonksiyonları ve veri setleri için ağ gerektirmeyen testler."""
from __future__ import annotations

import json
from types import SimpleNamespace

import pytest
from pydantic import BaseModel

from eval import common, scoring
from eval.common import DATASETS, read_jsonl

# ------------------------------------------------------------------ metin


def test_text_match_turkce_ve_kapsama():
    assert scoring.text_match("Ballı Süt - Tiyatro Oyunu", "Ballı Süt")
    assert scoring.text_match("İÇİMİZDEKİ ŞEYTAN", "İçimizdeki Şeytan")
    assert scoring.text_match("İstinyeArt", "İstinyeArt %100 Performans Arena")
    assert not scoring.text_match("Kirli Sepeti", "Ballı Süt")
    assert scoring.text_match("Yüzeyin Ötesi Sergisi", "Bambaşka", alts=["Yüzeyin Ötesi"])


def test_text_match_bos_tahmin():
    assert not scoring.text_match(None, "Ballı Süt")
    assert not scoring.text_match("", "Ballı Süt")


def test_trgm_benzerligi_pg_trgm_gibi():
    assert scoring.trgm_similarity("Ballı Süt", "ballı süt") == 1.0
    assert scoring.trgm_similarity("Ballı Süt", "Kaç Baba Kaç") < 0.25  # yalnızca "  b" ortak
    mid = scoring.trgm_similarity("Ballı Süt", "Ballı Süt - Tiyatro Oyunu")
    assert 0.25 <= mid < 0.75


# ------------------------------------------------------------------ çıkarım

GOLD = {
    "title": "Ballı Süt", "starts_at": "2026-12-01T20:00:00+03:00", "venue": "İstinyeArt %100 Performans Arena",
    "venue_alts": ["İstinyeArt"], "price_min": 1041, "price_max": 2795, "is_free": False,
    "requires_registration": False, "category": "theatre",
}


def _pred(**kw):
    base = {"title": "Ballı Süt", "starts_at": "2026-12-01T17:00:00+00:00", "venue_name": "İstinyeArt",
            "price_min": 1041.0, "price_max": 2795.0, "is_free": False, "requires_registration": False,
            "category": "theatre", "in_izmir": True}
    return {**base, **kw}


def test_cikarim_tam_dogru_ve_saat_dilimi_esdegerligi():
    s = scoring.score_extraction_page([_pred()], [GOLD])
    assert (s["tp"], s["fp"], s["fn"]) == (1, 0, 0)
    assert all(ok == total == 1 for ok, total in s["fields"].values())
    assert s["errors"] == []


def test_cikarim_yanlis_alanlar_ve_binlik_ayirici_hatasi():
    s = scoring.score_extraction_page([_pred(price_min=1.041, starts_at="2026-12-01T21:00:00+03:00")], [GOLD])
    assert s["tp"] == 1
    assert s["fields"]["price"] == [0, 1]
    assert s["fields"]["starts_at"] == [0, 1]
    assert {e["field"] for e in s["errors"]} == {"price", "starts_at"}


def test_cikarim_izmir_disi_sayilmaz_fazla_tahmin_fp():
    preds = [_pred(), _pred(title="Ballı Süt", starts_at="2026-12-12T20:30:00+03:00", in_izmir=False),
             _pred(title="Pınar Fidan Stand Up", starts_at="2026-12-01T20:30:00+03:00")]
    s = scoring.score_extraction_page(preds, [GOLD])
    assert (s["tp"], s["fp"], s["fn"]) == (1, 1, 0)


def test_cikarim_eksik_etkinlik_tum_alanlari_yanlis():
    s = scoring.score_extraction_page([], [GOLD])
    assert (s["tp"], s["fn"]) == (0, 1)
    assert all(ok == 0 and total == 1 for ok, total in s["fields"].values())


def test_cikarim_bos_beklenen_bos_tahmin():
    s = scoring.score_extraction_page([], [])
    assert (s["tp"], s["fp"], s["fn"]) == (0, 0, 0)


def test_cikarim_seanslar_saate_gore_eslesir():
    g1 = {**GOLD, "starts_at": "2026-12-07T20:30:00+03:00"}
    g2 = {**GOLD, "starts_at": "2026-12-09T20:30:00+03:00", "venue": "Hikmet Şimşek Sanat Merkezi", "venue_alts": []}
    p1 = _pred(starts_at="2026-12-09T20:30:00+03:00", venue_name="Hikmet Şimşek Sanat Merkezi")
    p2 = _pred(starts_at="2026-12-07T20:30:00+03:00")
    s = scoring.score_extraction_page([p1, p2], [g1, g2])
    assert s["tp"] == 2 and s["fields"]["venue"] == [2, 2]


def test_cikarim_skorlanmayan_alan_ve_alternatifler():
    gold = {"title": "Siretler", "starts_at": "2026-11-16T08:30:00+03:00",
            "starts_at_alts": ["2026-11-16T14:00:00+03:00"], "is_free": False, "is_free_alts": [None],
            "category": "exhibition"}
    pred = _pred(title="Siretler", starts_at="2026-11-16T14:00:00+03:00", is_free=None, category="exhibition")
    s = scoring.score_extraction_page([pred], [gold])
    assert s["fields"]["venue"] == [0, 0]  # mekân beklenen kayıtta yok: skorlanmaz
    assert s["fields"]["price"] == [0, 0]
    assert s["fields"]["starts_at"] == [1, 1]
    assert s["fields"]["is_free"] == [1, 1]


def test_ucretsiz_fiyat_null_ya_da_sifir():
    gold = {"is_free": True, "price_min": None, "price_max": None}
    assert scoring.price_match({"price_min": None, "price_max": None}, gold)
    assert scoring.price_match({"price_min": 0.0, "price_max": 0}, gold)
    assert not scoring.price_match({"price_min": 50, "price_max": 50}, gold)


def test_starts_at_null_beklenirken_saat_verilmesi_yanlis():
    assert scoring.same_instant(None, None)
    assert not scoring.same_instant("2026-12-04T00:00:00+03:00", None)


def test_aggregate_extraction():
    pages = [scoring.score_extraction_page([_pred()], [GOLD]), scoring.score_extraction_page([], [GOLD])]
    agg = scoring.aggregate_extraction(pages)
    assert agg["events"]["recall"] == 0.5 and agg["events"]["precision"] == 1.0
    assert agg["fields"]["title"]["accuracy"] == 0.5


# ------------------------------------------------------------------ NL arama

NL_GOLD = {"categories": ["concert"], "free_only": True, "max_price": 0, "time_window": "tonight",
           "near_me": True, "radius_m": None}


def test_nl_kategori_sirasi_onemsiz_tam_eslesme():
    pred = {**NL_GOLD}
    other = {**NL_GOLD, "categories": ["theatre", "standup"]}
    gold2 = {**NL_GOLD, "categories": ["standup", "theatre"]}
    s = scoring.score_nl([(pred, NL_GOLD), (other, gold2), ({**NL_GOLD, "time_window": "today"}, NL_GOLD), (None, NL_GOLD)])
    assert s["n"] == 4
    assert s["exact_match"] == 0.5
    assert s["fields"]["time_window"] == 0.5  # hata (None) yanlış sayılır
    assert s["fields"]["categories"] == 0.75


# ------------------------------------------------------------------ fiyat


def test_fiyat_metrikleri():
    s = scoring.score_price([((200, 400), (250, 250)), ((1000, 2000), (2000, 4000)), (None, (100, 100))])
    assert s["n"] == 3 and s["answered"] == 2
    assert s["mae_mid"] == pytest.approx((50 + 1500) / 2)
    assert s["mid_in_range"] == pytest.approx(1 / 3)
    assert s["overlap"] == pytest.approx(2 / 3)
    assert s["median_ape_mid"] == pytest.approx((0.2 + 0.5) / 2)
    assert s["width_ratio_est"] == pytest.approx(2.0)
    assert s["width_ratio_true"] == pytest.approx(1.5)


# ------------------------------------------------------------------ dedup


def test_binary_precision_recall():
    s = scoring.score_binary([(True, True), (True, False), (False, True), (None, True), (False, False)])
    assert (s["tp"], s["fp"], s["fn"], s["tn"], s["errors"]) == (1, 1, 2, 1, 1)
    assert s["precision"] == 0.5 and s["recall"] == pytest.approx(1 / 3)


# ------------------------------------------------------------------ önbellek


class _Out(BaseModel):
    value: int


class _FakeAnthropic:
    def __init__(self):
        self.calls = 0
        self.messages = self

    def parse(self, **kwargs):
        self.calls += 1
        return SimpleNamespace(parsed_output=_Out(value=7), stop_reason="end_turn",
                               usage=SimpleNamespace(input_tokens=10, output_tokens=2))


def test_onbellek_ayni_istegi_tekrar_cagirmaz(tmp_path, monkeypatch):
    monkeypatch.setattr(common, "CACHE_DIR", tmp_path)
    fake = _FakeAnthropic()
    c = common.CachingClaude(fake, "test")
    kw = dict(model="m", max_tokens=10, system="s", messages=[{"role": "user", "content": "x"}], output_format=_Out)
    assert c.messages.parse(**kw).parsed_output.value == 7
    assert c.messages.parse(**kw).parsed_output.value == 7
    assert fake.calls == 1 and c.stats["cache_hits"] == 1 and c.stats["api_calls"] == 1
    c.messages.parse(**{**kw, "system": "yeni prompt"})
    assert fake.calls == 2  # prompt değişince yeni çağrı
    nocache = common.CachingClaude(fake, "test", use_cache=False)
    nocache.messages.parse(**kw)
    assert fake.calls == 3


def test_anahtar_yoksa_atlanir(monkeypatch):
    monkeypatch.delenv("ANTHROPIC_API_KEY", raising=False)
    with pytest.raises(common.SkipComponent):
        common.make_claude("x", use_cache=True)


# ------------------------------------------------------------------ veri setleri

CATEGORIES = {"concert", "theatre", "exhibition", "festival", "standup", "workshop", "cinema", "talk",
              "sports", "family", "party", "other"}


def test_cikarim_veri_seti_gecerli():
    rows = read_jsonl(DATASETS / "extraction.jsonl")
    assert len(rows) >= 20
    assert len({r["id"] for r in rows}) == len(rows)
    for r in rows:
        assert (DATASETS / "extraction" / r["page"]).exists(), r["id"]
        assert r["hint"].get("detail_page") is True
        for ev in r["expected"]:
            assert ev["category"] in CATEGORIES
            assert ev["starts_at"] is None or scoring.parse_dt(ev["starts_at"]) is not None
            for f in ("is_free", "requires_registration", "price_min", "price_max"):
                assert f in ev, (r["id"], f)
            if ev["is_free"]:
                assert ev["price_min"] is None and ev["price_max"] is None


def test_nl_veri_seti_gecerli():
    rows = read_jsonl(DATASETS / "nlsearch.jsonl")
    assert len(rows) >= 30
    windows = {"tonight", "today", "tomorrow", "this_weekend", "this_week", "upcoming"}
    for r in rows:
        e = r["expected"]
        assert set(e) == set(scoring.NL_FIELDS)
        assert set(e["categories"]) <= CATEGORIES and e["time_window"] in windows
        assert not e["free_only"] or e["max_price"] == 0
        assert e["radius_m"] is None or e["near_me"]


def test_fiyat_ve_dedup_veri_seti_gecerli():
    price = read_jsonl(DATASETS / "price.jsonl")
    assert sum(r["eval"] for r in price) >= 15
    assert all(0 < r["price_min"] <= r["price_max"] for r in price)
    dedup = read_jsonl(DATASETS / "dedup.jsonl")
    assert len(dedup) >= 30
    assert {True, False} == {r["same"] for r in dedup}
    for r in dedup:
        a, b = scoring.parse_dt(r["a"]["starts_at"]), scoring.parse_dt(r["b"]["starts_at"])
        # Aday çiftler SQL'de ±2 saat ve 200 m içinde seçilir.
        assert abs((a - b).total_seconds()) <= 2 * 3600, r["id"]
        assert r["b"].get("distance_m", 0) <= 200, r["id"]


def test_haversine_ve_geocoding_metrikleri():
    # AASSM ile Kültürpark arası kuş uçuşu ~3,6 km.
    assert 3400 < scoring.haversine_m(38.3986, 27.0787, 38.4290, 27.1399) < 6500
    s = scoring.score_geocoding([(50, 400), (900, 400), (None, 400), (3000, 2500)])
    assert s["n"] == 4
    assert s["hit"] == 0.25  # yalnızca 50 m eşik içinde
    assert s["within_1km"] == 0.5
    assert s["missing"] == 0.25
    assert s["median_m"] == 900


def test_geocoding_veri_seti_gecerli():
    rows = read_jsonl(DATASETS / "geocoding.jsonl")
    assert len(rows) >= 25
    assert len({r["id"] for r in rows}) == len(rows)
    for r in rows:
        # İzmir il sınırı kabaca (bbox ile aynı).
        assert 37.8 <= r["lat"] <= 39.1 and 26.2 <= r["lng"] <= 27.9, r["id"]
        assert 200 <= r["tolerance_m"] <= 3000, r["id"]
        assert r["gold"].startswith("osm:"), r["id"]


def test_markdown_raporu_bilesen_atlandiginda_da_yazilir():
    from eval.run_eval import render_markdown

    md = render_markdown({"date": "2026-12-03T10:00:00", "model": "m", "limit": None,
                          "components": {"extraction": {"skipped": "anahtar yok"}}})
    assert "Atlandı: anahtar yok" in md
    json.dumps(md)
