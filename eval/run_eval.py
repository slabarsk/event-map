"""AI kalite ölçümü (Stage 6).

    python -m eval.run_eval                       # tüm bileşenler
    python -m eval.run_eval --only extraction     # tek bileşen (tekrarlanabilir)
    python -m eval.run_eval --only nlsearch --only dedup --limit 5
    python -m eval.run_eval --no-cache            # önbelleği yok say, API'yi yeniden çağır

Sonuçlar eval/results/<tarih>[-etiket].json ve .md olarak yazılır. Anahtarlar .env'den
(ya da --env-file) okunur; ANTHROPIC_API_KEY yoksa Claude gerektiren ölçümler atlanır.
"""
from __future__ import annotations

import argparse
import json
import sys
import time
from datetime import date, datetime
from pathlib import Path
from typing import Any

from dotenv import load_dotenv

from .common import REPO_DIR, RESULTS_DIR, SkipComponent, num, pct

ORDER = ("extraction", "nlsearch", "price", "dedup", "geocoding")


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Event Map AI kalite ölçümü")
    ap.add_argument("--only", action="append", choices=ORDER, help="yalnızca bu bileşen (tekrarlanabilir)")
    ap.add_argument("--limit", type=int, help="bileşen başına en fazla örnek")
    ap.add_argument("--no-cache", action="store_true", help="önbelleği kullanma (her istek yeniden ücretlendirilir)")
    ap.add_argument("--label", help="sonuç dosyası etiketi (ör. once, sonra)")
    ap.add_argument("--env-file", type=Path, help="anahtar dosyası (varsayılan: repo kökündeki .env)")
    args = ap.parse_args(argv)

    load_dotenv(args.env_file or REPO_DIR / ".env")
    from .components import COMPONENTS  # .env yüklendikten sonra (crawler.config okur)

    run: dict[str, Any] = {
        "date": datetime.now().isoformat(timespec="seconds"),
        "label": args.label,
        "limit": args.limit,
        "components": {},
    }
    for name in args.only or ORDER:
        t0 = time.monotonic()
        print(f"[{name}] çalışıyor...", file=sys.stderr)
        try:
            res = COMPONENTS[name](limit=args.limit, use_cache=not args.no_cache)
        except SkipComponent as exc:
            print(f"[{name}] ATLANDI: {exc}", file=sys.stderr)
            run["components"][name] = {"skipped": str(exc)}
            continue
        res["seconds"] = round(time.monotonic() - t0, 1)
        run["components"][name] = res
        print(f"[{name}] bitti ({res['seconds']} sn, {res.get('usage')})", file=sys.stderr)

    import crawler.config as cfg

    run["model"] = cfg.MODEL_FAST
    RESULTS_DIR.mkdir(parents=True, exist_ok=True)
    stem = date.today().isoformat() + (f"-{args.label}" if args.label else "")
    (RESULTS_DIR / f"{stem}.json").write_text(json.dumps(run, ensure_ascii=False, indent=1), encoding="utf-8")
    md = render_markdown(run)
    (RESULTS_DIR / f"{stem}.md").write_text(md, encoding="utf-8")
    print(md)
    print(f"\nYazıldı: eval/results/{stem}.json, eval/results/{stem}.md", file=sys.stderr)
    return 0


# ------------------------------------------------------------------ markdown

FIELD_LABELS = {
    "title": "Ad", "starts_at": "Tarih/saat", "venue": "Mekân", "price": "Fiyat",
    "is_free": "Ücretsiz mi", "requires_registration": "Başvuru ile", "category": "Kategori",
    "categories": "Kategori", "free_only": "Ücretsiz", "max_price": "Üst fiyat",
    "time_window": "Zaman", "near_me": "Yakınımda", "radius_m": "Yarıçap",
}


def render_markdown(run: dict[str, Any]) -> str:
    out = [f"# AI eval sonuçları ({run['date'][:10]}{' · ' + run['label'] if run.get('label') else ''})", "",
           f"Model: `{run.get('model')}`" + (f" · limit: {run['limit']}" if run.get("limit") else ""), ""]
    comps = run["components"]
    for name in ORDER:
        if name not in comps:
            continue
        c = comps[name]
        if "skipped" in c:
            out += [f"## {name}", "", f"Atlandı: {c['skipped']}", ""]
            continue
        out += RENDER[name](c)
        u = c.get("usage") or {}
        out += [f"_API çağrısı: {u.get('api_calls', 0)}, önbellekten: {u.get('cache_hits', 0)}, "
                f"token (yeni): {u.get('input_tokens', 0)} girdi / {u.get('output_tokens', 0)} çıktı_", ""]
    return "\n".join(out)


def _extraction(c: dict[str, Any]) -> list[str]:
    s = c["summary"]
    ev = s["events"]
    lines = ["## Çıkarım", "",
             f"{s['pages']} sayfa, {ev['tp'] + ev['fn']} beklenen etkinlik. "
             f"Etkinlik bulma: precision {pct(ev['precision'])}, recall {pct(ev['recall'])} "
             f"(TP {ev['tp']}, FP {ev['fp']}, FN {ev['fn']}).", "",
             "| Alan | Doğru / Toplam | Doğruluk |", "|---|---|---|"]
    for f, v in s["fields"].items():
        lines.append(f"| {FIELD_LABELS[f]} | {v['correct']} / {v['total']} | {pct(v['accuracy'])} |")
    errs = [(i["id"], e) for i in c["items"] for e in i.get("errors", [])]
    if errs:
        lines += ["", "<details><summary>Hatalar</summary>", "", "| Sayfa | Alan | Beklenen | Çıkan |", "|---|---|---|---|"]
        lines += [f"| {pid} | {e['field']} | {_cell(e['expected'])} | {_cell(e['got'])} |" for pid, e in errs]
        lines += ["", "</details>"]
    lines += [f"- {i['id']}: {i['error']}" for i in c["items"] if i.get("error")]
    return lines + [""]


def _nlsearch(c: dict[str, Any]) -> list[str]:
    s = c["summary"]
    modes = list(s)
    lines = ["## NL arama", "", f"{next(iter(s.values()))['n']} soru.", "",
             "| Metrik | " + " | ".join({"rules": "Kural tabanlı", "claude": "Claude"}[m] for m in modes) + " |",
             "|---|" + "---|" * len(modes),
             "| **Tam eşleşme** | " + " | ".join(f"**{pct(s[m]['exact_match'])}**" for m in modes) + " |"]
    for f in s[modes[0]]["fields"]:
        lines.append(f"| {FIELD_LABELS[f]} | " + " | ".join(pct(s[m]["fields"][f]) for m in modes) + " |")
    lines += [f"\n{x}" for x in c.get("skipped", [])]
    wrong = [i for i in c["items"] if any(i.get(f"{m}_wrong") or i.get(m) is None for m in modes)]
    if wrong:
        lines += ["", "<details><summary>Yanlış alanlar</summary>", "", "| Soru | " + " | ".join(modes) + " |",
                  "|---|" + "---|" * len(modes)]
        for i in wrong:
            cells = [("HATA" if i.get(m) is None else ", ".join(i[f"{m}_wrong"]) or "✓") for m in modes]
            lines.append(f"| {_cell(i['query'])} | " + " | ".join(cells) + " |")
        lines += ["", "</details>"]
    return lines + [""]


def _price(c: dict[str, Any]) -> list[str]:
    s = c["summary"]
    lines = ["## Fiyat tahmini", "",
             f"Fiyatı bilinen {s['n']} etkinlik (fiyat gizlendi, {s['answered']} tahmin döndü).", "",
             "| Metrik | Değer |", "|---|---|",
             f"| Orta nokta ortalama mutlak hata | {num(s['mae_mid'])} TL |",
             f"| Orta nokta ortalama göreli hata | {pct(s['mape_mid'])} |",
             f"| Orta nokta medyan göreli hata | {pct(s['median_ape_mid'])} |",
             f"| Gerçek orta nokta tahmin aralığında | {pct(s['mid_in_range'])} |",
             f"| Aralıklar kesişiyor | {pct(s['overlap'])} |",
             f"| Ortalama aralık genişliği (max/min): tahmin / gerçek | {num(s.get('width_ratio_est'), 2)} / "
             f"{num(s.get('width_ratio_true'), 2)} |",
             "", "<details><summary>Etkinlikler</summary>", "", "| Etkinlik | Gerçek | Tahmin |", "|---|---|---|"]
    for i in c["items"]:
        est = "HATA" if not i.get("estimate") else f"{num(i['estimate'][0])}–{num(i['estimate'][1])}"
        lines.append(f"| {_cell(i.get('title', i['id']))} | {num(i['true'][0])}–{num(i['true'][1])} | {est} |")
    return lines + ["", "</details>", ""]


def _dedup(c: dict[str, Any]) -> list[str]:
    s = c["summary"]
    lines = ["## Duplicate kararı", "",
             f"{s['positives'] + s['negatives']} çift ({s['positives']} aynı, {s['negatives']} farklı). "
             f"Akışta: SQL eşiğinin altında {s['stages']['sql_reject']}, otomatik {s['stages']['auto']}, "
             f"Claude'a giden {s['stages']['claude']}.", "",
             "| Karar | Precision | Recall | F1 | Doğruluk | TP/FP/FN/TN | Hata |", "|---|---|---|---|---|---|---|"]
    for key, label in (("claude_all", "Claude (tüm çiftler)"), ("claude_ambiguous", "Claude (yalnızca belirsizler)"),
                       ("pipeline", "Üretim akışı (eşik + otomatik + Claude)")):
        m = s[key]
        lines.append(f"| {label} | {pct(m['precision'])} | {pct(m['recall'])} | {pct(m['f1'])} | "
                     f"{pct(m['accuracy'])} | {m['tp']}/{m['fp']}/{m['fn']}/{m['tn']} | {m['errors']} |")
    wrong = [i for i in c["items"] if i["claude"] != i["same"] or i["pipeline"] != i["same"]]
    if wrong:
        lines += ["", "<details><summary>Yanlış kararlar</summary>", "",
                  "| A | B | Gerçek | Claude | Akış (aşama, benzerlik) |", "|---|---|---|---|---|"]
        for i in wrong:
            lines.append(f"| {_cell(i['a'])} | {_cell(i['b'])} | {_yn(i['same'])} | {_yn(i['claude'])} | "
                         f"{_yn(i['pipeline'])} ({i['stage']}, {i['title_sim']}) |")
        lines += ["", "</details>"]
    lines.append("\n_Hata: API/şema hatası; karar 'farklı' sayılır (üretimde de birleştirme yapılmaz)._")
    return lines + [""]


def _geocoding(c: dict[str, Any]) -> list[str]:
    s = c["summary"]
    lines = ["## Geocoding (yeni mekân konumu)", "",
             f"{s['n']} mekân; gerçek konum OpenStreetMap'ten, mekân başına kabul eşiği (300–2500 m).", "",
             "| Metrik | Değer |", "|---|---|",
             f"| Eşik içinde (doğru yer) | {pct(s['hit'])} |",
             f"| 1 km içinde | {pct(s['within_1km'])} |",
             f"| Konum dönmedi | {pct(s['missing'])} |",
             f"| Medyan hata | {num(s['median_m'])} m |",
             f"| 90. yüzdelik hata | {num(s['p90_m'])} m |",
             "", "<details><summary>Mekânlar</summary>", "",
             "| Mekân | Hata (m) | Eşik | Mapbox sonucu |", "|---|---|---|---|"]
    for i in c["items"]:
        err = "HATA" if i.get("error") else ("—" if i["error_m"] is None else num(i["error_m"]))
        lines.append(f"| {_cell(i['name'])} | {err} | {i['tolerance_m']} | {_cell(i.get('label') or i.get('error') or '')} |")
    return lines + ["", "</details>", ""]


RENDER = {"extraction": _extraction, "nlsearch": _nlsearch, "price": _price, "dedup": _dedup,
          "geocoding": _geocoding}


def _yn(v: bool | None) -> str:
    return "HATA" if v is None else ("aynı" if v else "farklı")


def _cell(v: Any) -> str:
    return str(v).replace("|", "\\|").replace("\n", " ")[:90]


if __name__ == "__main__":
    raise SystemExit(main())
