# Eval: AI kalite ölçümü (Stage 6)

Projedeki dört Claude bileşenini ve mekân geocoding'ini elle etiketlenmiş test setleriyle ölçer. Ölçüm **üretimdeki kodu** çağırır
(prompt'lar tek yerde durur): `crawler/extract/extractor.py`, `crawler/price/agent.py` (tahmin adımı),
`crawler/dedup/merge.py` (Claude kararı) ve `supabase/functions/nl-search/` (`filter.ts` kural tabanlı yol,
`claude.ts` Claude yolu). Model: `claude-haiku-5-5` (`CLAUDE_MODEL_FAST`).

## Çalıştırma

```bash
pip install -r eval/requirements.txt
python -m eval.run_eval                                  # tüm bileşenler
python -m eval.run_eval --only extraction                # tek bileşen (tekrarlanabilir: --only a --only b)
python -m eval.run_eval --only dedup --limit 10          # ilk 10 örnek
python -m eval.run_eval --label sonra                    # sonuç dosyası etiketi
python -m eval.run_eval --no-cache                       # önbelleği yok say, her isteği yeniden çağır
python -m eval.run_eval --env-file ../event-map/.env     # .env başka yerdeyse (ör. git worktree)
pytest eval                                              # skorlama ve veri seti testleri (ağ yok)
```

- Sonuçlar `eval/results/<tarih>[-etiket].json` (örnek bazında ayrıntı) ve `.md` (skor tablosu) olarak yazılır.
- Anahtarlar `.env`'den okunur. `ANTHROPIC_API_KEY` yoksa Claude ölçümleri atlanır ve raporda nedeni yazar;
  NL aramanın kural tabanlı yolu yine ölçülür. NL arama `deno` ister (yoksa atlanır).
- **Önbellek:** Claude yanıtları `eval/cache/` altında (gitignore) isteğin özetiyle saklanır. Aynı prompt +
  aynı girdi tekrar ücretlendirilmez; prompt değişince yeni çağrı yapılır. Önbelleksiz tam koşu yaklaşık
  170 çağrı, ~125 bin girdi / ~30 bin çıktı token'ıdır.
- Firecrawl ve canlı DB çağrılmaz: sayfalar kayıtlı, fiyat örnekleri veri setinden gelir. Mapbox yalnızca
  geocoding ölçümünde ve önbelleksiz çağrılır (~30-60 istek, `MAPBOX_SECRET_TOKEN` yoksa atlanır).
- Ağ zaman aşımı gibi hatalar örnek bazında kaydedilir ve o örnek yanlış sayılır; tekrar çalıştırınca yalnızca
  önbellekte olmayanlar çağrılır.

## Veri setleri

| Set | Dosya | Boyut (roadmap hedefi) | Nasıl hazırlandı |
|---|---|---|---|
| Çıkarım | `datasets/extraction.jsonl` + `datasets/extraction/*.md` | 32 sayfa, 33 etkinlik (~50) | Beş kaynağın (AASSM, Biletinial, Bornova, Karşıyaka, Fabrika) Firecrawl markdown yapısını örnekleyen, canlı DB'deki etkinliklere dayanan elle yazılmış sayfalar. İpuçları (`hint`) adapter'ların gönderdiğiyle aynı. |
| NL arama | `datasets/nlsearch.jsonl` | 45 soru (30–50) | Beklenen `SearchFilter` JSON'u, `claude.ts`'teki alan tanımlarına göre etiketlendi. "Şu an" sabit: 26 Kasım 2026 Perşembe 14:05. |
| Fiyat | `datasets/price.jsonl` | 37 ölçülen etkinlik, 43 kayıt (~30) | Canlı DB anlık görüntüsü (3 Aralık 2026): fiyatı `listed`/`looked_up` olan ücretli etkinlikler, organizatör demo kayıtları hariç. Aynı oyunun başka mekândaki kaydı yalnızca örnek havuzunda (`eval: false`). |
| Duplicate | `datasets/dedup.jsonl` | 53 çift: 31 aynı, 22 farklı (~60) | Canlı etkinliklerden kaynaklar arası farklı yazımlar (pozitif) ve aynı mekânda seri/seans/oturum ayrımları (negatif). Tüm çiftler SQL aday koşullarını (±2 saat, ≤200 m) sağlar. |
| Geocoding | `datasets/geocoding.jsonl` | 30 mekân (~30) | Canlı DB'deki mekân adları ve İzmir'in bilinen kültür mekânları; gerçek konum OpenStreetMap'ten (Nominatim, `gold` alanında OSM kimliği). Her mekânın kabul eşiği türüne göre: bina 300–400 m, park/kampüs/fuar 500–1000 m, köy 2500 m. |
| Instagram | – | – | Henüz yok: gerçek gönderi ekran görüntüleri gerekiyor (sunucu tarafında Instagram'dan veri çekilmez). |

Çıkarımdaki zor vakalar: çok şehirli seanslar (yalnızca İzmir), İzmir ilçesi (Çeşme) ile komşu il (Manisa),
yılsız tarih ve Aralık→Ocak geçişi, kapı açılış saati, `1.041 ₺` / `₺1.096,00` ayırıcıları, ücretsiz davetiye,
başvuru/rezervasyon, iptal ve ertelenmiş etkinlik, haber/duyuru sayfası, "diğer etkinlikler" kenar listeleri,
sayfa içi prompt enjeksiyonu. Belirsiz durumlarda beklenen kayıtta `<alan>_alts` kabul edilen alternatifleri
verir (ör. sergide ilk gün saati ya da açılış saati); tek mekânlı kaynaklarda mekân skorlanmaz (pipeline
adapter'ın mekânını kullanır).

## Metrikler

- **Çıkarım:** Tahminler beklenen etkinliklerle başlık + başlangıç zamanına göre eşleştirilir; `in_izmir=false`
  tahminler sayılmaz (pipeline onları atar). Etkinlik bulma precision/recall; alan doğruluğu beklenen etkinlik
  başına (bulunamayan etkinlikte tüm alanlar yanlış). Ad ve mekân: Türkçe normalize eşitlik, kapsama ya da
  kelime Jaccard ≥ 0,6. Tarih: aynı an (saat dilimi dahil). Fiyat: min ve max birlikte (±0,5 TL).
- **NL arama:** Alan bazlı doğruluk ve tam eşleşme (altı alanın hepsi doğru). Kategoriler küme olarak karşılaştırılır.
- **Fiyat:** Orta nokta mutlak/göreli hata, gerçek orta noktanın tahmin aralığına düşme oranı, aralıkların
  kesişme oranı ve ortalama aralık genişliği (aralığı genişleterek isabet "kazanılmadığını" görmek için).
- **Duplicate:** Precision/recall üç ayrı karar için: Claude'un tüm çiftlerdeki kararı (prompt kalitesi),
  yalnızca Claude'a gerçekten giden belirsiz çiftler ve üretim akışının tamamı (SQL: benzerlik ≥ 0,25 ya da
  başlangıç ±30 dk → otomatik
  birleşme: aynı normalize başlık ya da ≥ 0,75 **ve** başlangıç farkı ≤ 30 dk → Claude). Akış kararı
  üretimdeki `is_auto_match` fonksiyonuyla hesaplanır. Başlık benzerliği `pg_trgm`'nin Python yaklaşımıdır.
- **Geocoding:** Crawler'ın yeni mekân için kullandığı `geocode_venue` çağrılır; dönen konumla OSM konumu
  arasındaki kuş uçuşu mesafe. Eşik içinde oranı (doğru yer), 1 km içinde oranı, konum dönmeyen oranı,
  medyan ve 90. yüzdelik hata.

## Skor tablosu (3 Aralık 2026, son durum)

Tam rapor: [results/2026-12-03-sonra.md](results/2026-12-03-sonra.md); duplicate akışı için saat kontrolü
sonrası [results/2026-12-03-saat-kontrolu.md](results/2026-12-03-saat-kontrolu.md), SQL aday eşiği sonrası
[results/2026-12-03-sql-esigi.md](results/2026-12-03-sql-esigi.md).

| Bileşen | Metrik | Sonuç |
|---|---|---|
| Çıkarım (32 sayfa) | Etkinlik bulma precision / recall | %100 / %100 |
| | Ad, tarih/saat, mekân, fiyat, başvuru, kategori | %100 |
| | Ücretsiz mi | %97 (Çeşme sayfasında fiyat varken `is_free=null`) |
| NL arama (45 soru) | Tam eşleşme: Claude / kural tabanlı | **%100 / %82** |
| | Kural tabanlıda en zayıf alan | kategori %87 ("gösterim" → stand-up, İngilizce kelimeler, "çocuğumla") |
| Fiyat tahmini (37) | Orta nokta medyan / ortalama göreli hata | %23 / %46 (3 koşu aralığı %32–46) |
| | Gerçek orta nokta aralıkta / aralıklar kesişiyor | %57 / %81 |
| Duplicate (53 çift) | Claude kararı precision / recall | %100 / %100, şema hatası 0 |
| | Üretim akışı precision / recall | %100 / %100 (ilk ölçüm %93 / %81) |

## Prompt değişiklikleri: önce / sonra

Her satır, aynı veri setinde önbelleksiz üç koşunun aralığıdır (`once`, `once-r2`, `once-r3` ve
`deneme1`, `deneme1-r2`, `deneme1-r3` dosyaları). Claude çıktısı koşudan koşuya değiştiği için tek koşuluk
farklar anlamlı sayılmadı.

### İşe yarayan: dedup kararında kısa gerekçe ve seans kuralı (`crawler/dedup/merge.py`)

Eklenen iki kural: `reasoning` en fazla 20 kelimelik tek cümle; aynı gösterinin aynı gün farklı saatteki
seansları ("2. seans", "matine", >1,5 saat fark) ayrı etkinliktir.

| Metrik (53 çift) | Önce | Sonra |
|---|---|---|
| Şema hatası (JSON yarıda kesildi) | 3 koşunun 2'sinde 1 | 3 koşunun 3'ünde 0 |
| Çağrı başına çıktı token'ı | 147–158 | 67–70 (−%55) |
| Claude kararı doğruluğu | %100 (hata hariç) | %100 |

Neyi düzeltti: `max_tokens=400` ile uzun gerekçe JSON'u yarıda kesiyordu; `messages.parse` bu durumda
`stop_reason` kontrolüne gelmeden `ValidationError` fırlatıyordu. Üretimde bu, `_find_duplicate_safe`
tarafından hata olarak sayılıp etkinliğin yeni kayıt olarak yazılmasına (olası duplicate) yol açıyordu.
Hatanın görüldüğü çift tam da seans vakasıydı ("Doğu Demirkol Stand Up" / "… (2. Seans)"); yeni kuralla
Claude bunu "farklı" diye karar veriyor.

### İşe yaramayan: fiyat tahmininde "örneklerin ortancası + ucuz/pahalı ipuçları" (geri alındı)

Denenen prompt: [results/fiyat-prompt-denemesi.diff](results/fiyat-prompt-denemesi.diff). Aynı mekân +
kategori örneklerinin ortancasını temel almasını, belediye/devlet/oda müziği için aşağı, ünlü sanatçı/gala/
büyük prodüksiyon için yukarı ayarlamasını istiyordu.

| Metrik (37 etkinlik) | Önce | Deneme |
|---|---|---|
| Orta nokta medyan göreli hata | %21–23 | %21–24 |
| Orta nokta ortalama göreli hata | %32–46 | %49–54 |
| Gerçek orta nokta aralıkta | %57–62 | %54–59 |
| Aralıklar kesişiyor | %76–84 | %81 |
| Çağrı başına çıktı token'ı | 193–202 | 433–453 |
| Şema hatası (JSON kesildi) | 0 | 3 koşunun 2'sinde 1 |

Sonuç: kalite gürültü aralığında kaldı, maliyet iki katına çıktı ve uzun gerekçe `max_tokens=1000`'i aşıp
şema hatası üretti. Hatalar veri kaynaklı: en büyük sapmalar örnek havuzunda benzeri olmayan etkinlikler
(yemekli gala 9.800 TL → ~2.500, Burak Yeter 1.096–15.344, AASSM oda müziği 250 TL → 800–2.000; belediye
salonlarındaki 700–850 TL'lik gösteriler ~1.000–2.000). Örnekler bu sinyali taşımadığı için prompt tek başına
düzeltemiyor. Prompt geri alındı.

### Kod düzeltmesi: otomatik birleşmede saat kontrolü (`crawler/dedup/merge.py`)

Başlığı aynı ya da çok benzer (≥ 0,75) iki kayıt, artık yalnızca başlangıç saatleri en fazla 30 dk farklıysa
Claude'a sorulmadan birleşir (`DEDUP_AUTO_MERGE_MAX_MINUTES`, varsayılan 30). Daha büyük farkta karar
Claude'a gider; seans kuralı aynı gösterinin ayrı seanslarını ayrı tutar, kapı açılışı gibi ≤ 1 saatlik
kaymaları aynı etkinlik sayar. Aday saati okunamazsa otomatik birleşme yapılmaz. Claude kararlarının koşu içi
önbelleği de artık saati içerir: aynı başlıklı farklı seans çiftleri birbirinin kararını kullanmaz.

| Akış (53 çift) | Önce | Sonra |
|---|---|---|
| Otomatik / Claude'a giden | 3 / 37 | 1 / 39 |
| Yanlış birleşme (FP) | 2 (Pinokyo 11:00 / 13:00, "2. Seans") | 0 |
| Precision / recall | %93 / %81 | %100 / %81 |

Maliyet: aynı başlıklı farklı saatli adaylarda çift başına bir Haiku çağrısı daha.

### Kod düzeltmesi: SQL aday eşiği (`supabase/migrations/20261203120000_dedup_same_time_candidates.sql`)

`find_event_candidates` başlık benzerliği < 0,25 olan adayları hiç döndürmüyordu; farklı yazılmış gerçek
duplicate'ler ("İDSO - Florian Uhlig" ↔ "İzmir Devlet Senfoni Orkestrası 27 Kasım 2026 Konseri", 0,01) Claude'a
ulaşmıyordu. Artık aynı mekân / 200 m içinde ve başlangıcı **±30 dk** içindeki kayıtlar benzerlikten bağımsız
aday olur (±2 saat + ≥ 0,25 kuralı aynen duruyor). Bu adaylar otomatik birleşmez; kararı Claude verir.
Sıralama değişmedi: benzer başlıklar önce, en fazla 5 aday.

| Akış (53 çift) | Önce | Sonra |
|---|---|---|
| SQL'de elenen / otomatik / Claude'a giden | 13 / 1 / 39 | 4 / 1 / 48 |
| Kaçırılan duplicate (FN) | 6 | 0 |
| Precision / recall | %100 / %81 | %100 / %100 |

Maliyet: aynı mekânda aynı saatte başka etkinlik varsa (AASSM'nin iki salonu, Fabrika'daki eş zamanlı
atölyeler) yeni kayıt başına bir Haiku çağrısı daha; bu sette çağrı sayısı +%23. Yeni adayların hepsi
(ör. aynı saatte Büyük ve Küçük Salon konserleri, eş zamanlı iki atölye) Claude tarafından doğru ayrıldı.
Migration canlıya `supabase db push` ile uygulanmalı; yerelde Docker olmadığı için pgTAP testi
(`duplicate_merge_test.sql`) CI'daki `database` job'unda çalışacak.

### Değişiklik gerekmeyenler

- **Çıkarım:** Zor vakalar (iptal, erteleme, yıl geçişi, ilçe/komşu il, enjeksiyon) dahil tüm etkinlikler ve
  alanlar doğru; tek hata `is_free=null` (fiyat varken). Pipeline fiyatı kullandığı için etkisiz.
- **NL arama (Claude):** 45/45 tam eşleşme. Kural tabanlı yedek %82; hatalar prompt değil regex kaynaklı.

### Geocoding (10 Aralık 2026)

Tam rapor: [önce](results/2026-12-10-geocoding-v6.md) / [sonra](results/2026-12-10-geocoding-poi.md).

| Yöntem | Eşik içinde | 1 km içinde | Medyan hata | 90. yüzdelik |
|---|---|---|---|---|
| Geocoding v6 (önce) | %13 | %27 | 3.950 m | 16.001 m |
| Search Box POI, yoksa v6 (sonra) | **%87** | **%87** | **66 m** | 1.084 m |

Geocoding v6 mekân (POI) döndürmüyor; "Ahmet Adnan Saygun Sanat Merkezi" Narlıdere'deki Ahmet Adnan Saygun
Sokak'a, "Bademler Sanat Köyü" Bornova'daki Sanat Caddesi'ne, "Karşıyaka Çarşı" Manisa'ya düşüyordu. Crawler
(`crawler/geocode/mapbox.py`) ve `ingest-share` artık önce Search Box API'de POI arıyor. Kalan 4 hata: Ege
Üniversitesi AKM'nin POI kaydı yok (semt merkezine düşüyor), "Bayraklı Atatürk Kültür Merkezi" Gaziemir'deki
aynı adlı merkeze, "Buca Kültür Merkezi" adı benzeyen bir kurs merkezine gidiyor; Tarih ve Sanat Müzesi
eşiğin biraz dışında (1,1 km, Kültürpark içi).

## Bulgular ve sonraki adımlar

Prompt dışı, ölçümle görünen ve henüz açık sorunlar (otomatik birleşmedeki saat sorunu ve SQL aday eşiği
yukarıda düzeltildi):

1. **Kural tabanlı NL yedeği:** "gösterim"/"gösterisi" stand-up'a düşüyor, İngilizce kategori kelimeleri
   (concert, theatre), "çocuğumla" ve "liradan" gibi ekler tanınmıyor, "gece kulübü" bu akşam sayılıyor.
2. **Fiyat tahmini:** Daha iyi sonuç için prompt yerine veri: örneklerde açıklama/organizatör bilgisi, mekân
   bazlı fiyat ortancası, gala/VIP gibi işaretler. Tahmin aralığı "Tahmini" rozetiyle gösterildiği için mevcut
   medyan %23 hata kabul edilebilir.
3. **Veri seti:** Duplicate akışı bu sette artık %100; set büyütülmeden bu sonuç genellenmemeli. Tek kişi etiketledi; çıkarım sayfaları gerçek sayfaların kopyası değil, yapılarını örnekleyen
   el yazımı sayfalar. Prompt değişiklikleri aynı setle değerlendirildi (ayrı tutma seti yok); yeni vaka
   eklendikçe set büyütülmeli. Instagram seti (15–20 gönderi) henüz yok.

## Yeni örnek eklemek

- **Çıkarım:** `datasets/extraction/<id>.md` sayfası + `extraction.jsonl`'a satır (`id`, `url`, `page`, `hint`,
  `now`, `expected`). Beklenen kayıtta skorlanmasını istemediğin alanı yazma; belirsizlikte `<alan>_alts`.
- **NL:** `nlsearch.jsonl`'a `{"id", "query", "expected": {categories, free_only, max_price, time_window, near_me, radius_m}}`.
- **Fiyat:** `price.jsonl`'a fiyatı bilinen etkinlik; `eval: false` yalnızca örnek havuzuna ekler.
- **Duplicate:** `dedup.jsonl`'a `{"id", "same", "a": {...}, "b": {..., "distance_m"}}`; çift ±2 saat ve ≤ 200 m içinde olmalı.

`pytest eval` veri setlerinin biçimini de kontrol eder.
