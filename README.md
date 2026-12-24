# Event Map

İzmir'deki etkinlikleri her gün web'den toplayıp tarih, mekân, kategori ve fiyat bilgisiyle konum tabanlı bir haritada gösteren mobil uygulama. Fiyat yoksa ajan arar; bulamazsa tahmin eder ve **"Tahmini"** olarak etiketler.

> Durum: **Stage 5 – Core MVP.** Fiyat ajanı, yönetim paneli, doğal dil araması (`nl-search`), organizatör paneli, kayıtlı etkinlikler, yedi kaynak adapter'ı (AASSM, Biletinial, Bornova, Karşıyaka, İzmir Kültür Sanat Fabrikası, İzmir Kültürsanat, Devlet Tiyatroları İzmir) ve kaynaklar arası duplicate merge hazır. [Kaynak kontrolü ve doğrulama](docs/sources.md), [roadmap](roadmap/ROADMAP.md), [mimari](roadmap/architecture.html).

## Demo Day hedefleri

- **a)** Bu hafta sonunun İzmir etkinlikleri, 5+ kaynaktan haritada
- **b)** "Bu akşam yakınımdaki ücretsiz konserler" doğal dil sorgusuyla cevaplanır
- **c)** Instagram'dan paylaşılan bir gönderi haritada pin olur

## MVP özellikleri

- İzmir için 5+ kaynaktan günlük toplama
- Yapılandırılmış çıkarım: ad, tarih, mekân, fiyat
- Harita pinleri, filtreler ve "near me tonight" araması
- Organizatör girişi ve etkinlik gönderme; kullanıcılar için kayıtlı etkinlikler
- Etkinlik detay sayfası (`/event/<id>`): tarih, mekân, fiyat, bilet ve kaynak bağlantıları; karta ya da listedeki etkinliğe dokununca açılır, veriyi `event_detail` RPC'siyle Supabase'den kimliğiyle okur
- Kaynaklar arası duplicate birleştirme

## Mimari

```
[Kaynaklar: API/RSS → Firecrawl → Playwright]
        │  (günlük cron, GitHub Actions)
        ▼
[Crawler worker – Python]  ── Claude (çıkarım, fiyat tahmini, dedup kararı)
        │  service_role ile yazar
        ▼
[Supabase] Auth · Postgres+PostGIS · RLS · Edge Functions
        ▲            (nl-search, ingest-share, lookup-price, delete-account)
        │
[Flutter app] harita (Mapbox) · filtreler · near me · kayıtlı etkinlikler · share intent
```

| Katman | Teknoloji |
|---|---|
| Frontend | Flutter (Android, iOS, web), `flutter_map` + Mapbox |
| Backend ve auth | Supabase: Auth, Postgres + PostGIS, RLS, Edge Functions |
| Crawl | Python worker: Firecrawl, Playwright; GitHub Actions cron |
| AI | Claude: çıkarım, fiyat arama/tahmini, doğal dil → filtre |
| Harita ve geocoding | Mapbox |

Detaylı diyagramlar (mimari, veri modeli, akışlar): [roadmap/architecture.html](roadmap/architecture.html)

## Repo yapısı

```
app/                    Flutter uygulaması (mobil + web)
supabase/
  migrations/           Şema, RLS politikaları, events_near ve event_detail RPC'leri
  functions/            Edge Functions: nl-search, ingest-share, lookup-price, delete-account
crawler/
  sources/              Kaynak başına bir adapter
  extract/              Claude ile yapılandırılmış çıkarım
  price/                Fiyat arama ve tahmini
  dedup/                Duplicate birleştirme
  geocode/              Mekân eşleştirme ve Mapbox geocoding
  requirements.txt
eval/
  datasets/             Elle etiketlenmiş test setleri (çıkarım, NL, fiyat, dedup)
  results/              Ölçüm sonuçları (JSON + markdown skor tablosu)
  run_eval.py           Tekrar çalıştırılabilir ölçüm (bkz. eval/README.md)
  requirements.txt
roadmap/                Yol haritası, mimari diyagramlar, wireframe
docs/                   Teknik rapor
.github/workflows/      Günlük crawl cron'u
.env.example            Gerekli anahtarların adları (değer yok)
```

## Kurulum

### Gereksinimler

- Flutter SDK (stable)
- Python 3.11+
- [Supabase CLI](https://supabase.com/docs/guides/cli)
- Anthropic, Firecrawl ve Mapbox hesapları (her birinde spending limit açık)

### Adımlar

```bash
git clone https://github.com/slabarsk/event-map.git
cd event-map
cp .env.example .env        # anahtarları doldurun, .env asla commit edilmez
```

**Backend (Supabase):**

```bash
supabase start
supabase db reset           # migration'lar + seed
```

**Veritabanı testleri** (RLS, `events_near`, `event_detail`):

```bash
supabase test db
```

**Crawler:**

```bash
python -m venv .venv && source .venv/bin/activate
pip install -r crawler/requirements.txt
python -m playwright install chromium      # Biletinial ve Bornova JS listeleri için

python -m crawler.run --discover --source bornova --limit 2  # anahtarsız, yalnızca detay URL'leri
python -m crawler.run --source aassm --dry-run --limit 2   # DB'ye yazmadan, 2 sayfayla dene
python -m crawler.run --source aassm             # Supabase'e yaz
python -m crawler.run                           # açık olan tüm kaynaklar
python -m crawler.run --dedup --limit 100       # mevcut etkinliklerde duplicate taraması
python -m pytest crawler                         # birim testleri
```

Zamanlanmış koşu `.github/workflows/crawl.yml` ile **Cuma 06:17'de** (İzmir), haftalık sunumdan önce çalışır; maliyeti düşük tutmak için diğer günlerde yalnızca elle tetiklenir (Actions → crawl → Run workflow; `limit` ve `refresh` seçenekleriyle). Daha önce işlenmiş sayfalar yeniden çekilmez, yalnızca yeni etkinlikler Firecrawl ve Claude'a gider. Günlük toplamaya geçmek için cron satırını `17 3 * * *` yapmak yeterli. Gerekli secret'lar dosyanın başında listelidir. Her koşu `crawl_runs` tablosuna token sayıları ve Claude maliyetiyle (`cost_usd`, fiyatlar workflow'daki `CLAUDE_PRICE_*` değerlerinden) yazılır. Haftalık Claude harcaması:

```sql
select date_trunc('week', started_at) as hafta, s.slug,
       sum(tokens_input) as girdi, sum(tokens_output) as cikti, sum(cost_usd) as usd
from crawl_runs r join sources s on s.id = r.source_id
group by 1, 2 order by 1 desc, 5 desc nulls last;
```

**Uygulama:**

```bash
cd app
flutter pub get
flutter run
```

**Telefona kurulum (demo / beta):** <https://slabarsk.github.io/event-map/indir/> sayfası telefona göre Android ya da iPhone kurulumunu gösterir; bilgisayarda açılınca iPhone (TestFlight), Android ve web için yan yana üç QR kod çıkar (`app/web/indir/`).

*Android:* `.github/workflows/android-apk.yml`, `main`'e gelen her `app/` değişikliğinde (ya da Actions → android-apk → Run workflow ile) canlı Supabase ve Mapbox ayarlarıyla release APK'sı derler ve [sabit adreste](https://github.com/slabarsk/event-map/releases/download/android/event-map.apk) yayınlar. APK kalıcı bir anahtarla imzalanır, böylece yeni sürüm eskisinin üstüne kurulur. Anahtar repoda yoktur: lokalde `app/android/event-map-release.jks` ve `app/android/key.properties` (ikisi de `.gitignore`'da), CI'da `ANDROID_KEYSTORE_BASE64` ve `ANDROID_KEYSTORE_PASSWORD` secret'ları. Anahtar kaybolursa kurulu uygulamalar güncellenemez; iki dosyanın yedeğini güvenli bir yerde tutun. Debug imzalı eski APK'yı kuranlar önce onu silmelidir.

*iPhone (TestFlight):* App Store Connect'te `com.slabarsk.eventmap` için uygulama kaydı açıldıktan sonra:

```bash
app/tool/testflight.sh            # yalnızca derle (.ipa)
app/tool/testflight.sh --upload   # derle ve TestFlight'a yükle
```

Betik `.env`'den yalnızca `SUPABASE_URL`, `SUPABASE_ANON_KEY` ve `MAPBOX_PUBLIC_TOKEN` değerlerini alır. Herkese açık bağlantı için TestFlight'ta dış test grubu oluşturulur; ilk derleme Apple'ın beta incelemesinden geçer. Onaydan sonra Public Link, `app/web/indir/index.html` içindeki `TESTFLIGHT_URL`'e yazılır. TestFlight derlemeleri 90 gün geçerlidir.

**Admin paneli (web):**

Organizatör başvuruları `/#/admin` adresindeki panelden onaylanır ya da reddedilir. Panel aynı Flutter uygulamasının parçasıdır (`app/lib/features/admin/`); yalnızca `role = 'admin'` olan hesaplar girebilir, diğerleri ana akışa yönlendirilir. Okuma `profiles_select_admin_organizers` RLS politikasıyla, karar `set_organizer_status` RPC'siyle yapılır. Admin organizatör profillerini ve organizatörlerin e-postasını (`admin_organizer_email`) görür. **Kullanıcılar** sayfası (`/#/admin/users`) kayıtlı normal kullanıcıları listeler; bu liste `admin_list_users` RPC'sinden gelir ve yalnızca ad, e-posta, kayıt tarihi ve onboarding durumunu içerir. `profiles` RLS'i admin için organizatör satırlarıyla sınırlı kalır; kullanıcı tercihleri, bildirim ayarları ve KVKK onay zamanı panele açılmaz. Organizatör ve admin hesapları bu listede yer almaz.

```bash
cd app
# Yalnızca SUPABASE_URL ve SUPABASE_ANON_KEY içeren geçici bir dosya; service role anahtarı ASLA eklenmez.
flutter run -d chrome --dart-define-from-file=/geçici/yol/defines.json
# Tarayıcıda: http://localhost:<port>/#/admin
```

**Yayın (GitHub Pages):** `.github/workflows/web-pages.yml`, `main`'e gelen her `app/` değişikliğinde uygulamanın web sürümünü canlı Supabase ve Mapbox ayarlarıyla yayınlar: kullanıcı uygulaması <https://slabarsk.github.io/event-map/>, yönetim paneli <https://slabarsk.github.io/event-map/#/admin>. Panel aynı derlemenin parçasıdır; admin olmayan hesap panele giremez, ana akışa yönlendirilir. Böylece Supabase → Authentication → URL Configuration → Redirect URLs listesindeki tek adres (`https://slabarsk.github.io/event-map/`) iki tarafın Google girişi için de yeter. İş yalnızca repo public iken çalışır; ilk yayın için Settings → Pages → Source: **GitHub Actions** seçilir. Web'de Instagram'dan doğrudan paylaşım yoktur; "Instagram'da bir etkinlik mi gördün?" kartı ekran görüntüsü ve açıklamayla aynı akışı açar. Yalnızca panelden oluşan derleme gerekirse `--dart-define=ADMIN_ONLY=true` hâlâ çalışır.

Anahtar verilmezse panel demo modunda örnek başvurularla açılır; giriş ekranında "Google ile devam et" bir demo admin hesabı oluşturur.

**Bir kullanıcıyı admin yapmak:** Kullanıcı önce uygulamadan normal hesap açar. Ardından Supabase Dashboard → SQL Editor'da (service role ile) çalıştırılır:

```sql
update public.profiles
   set role = 'admin', organizer_status = null, updated_at = now()
 where id = (select id from auth.users where email = 'admin@ornek.com');
```

Geri almak için aynı sorguda `role = 'user'` kullanılır. Rol, `authenticated` kullanıcılar tarafından değiştirilemez (kolon yetkisi yok), bu yüzden bu adım yalnızca Dashboard'dan ya da `service_role` ile yapılabilir.

**Instagram paylaşımı → pin:**

Kullanıcı Instagram'da gönderiyi "Paylaş → Event Map" ile uygulamaya gönderir (Android ve iOS) ya da ana sayfadaki "Instagram'da bir etkinlik mi gördün?" kartından `/share` ekranını açar. Instagram paylaşımı yalnızca bağlantı verir ve bağlantı sunucuda okunmaz (scraping yok), bu yüzden afişin / gönderinin ekran görüntüsü ya da açıklama metni eklenir. `ingest-share` Edge Function'ı Claude ile taslak çıkarır, mekânı kayıtlı mekânlarla eşleştirir, bulamazsa Mapbox ile konum önerir; veritabanına yazmaz, görseli saklamaz. Kullanıcı onay formunda düzeltip gönderince `submit_shared_event` etkinliği `pending` yazar: pin paylaşana hemen (bekliyor rozetiyle), herkese admin panelindeki **Etkinlik onayları**ndan yayınlandıktan sonra görünür.

iOS'ta paylaşımı `app/ios/Share Extension` hedefi alır (`receive_sharing_intent`, Swift Package Manager). Uzantı ile uygulama `group.com.slabarsk.eventmap` App Group'unu paylaşır; cihaza ilk kurulumda Xcode'da Runner'ı açıp Signing & Capabilities'te takımın seçili olduğunu görmek yeterli, otomatik imzalama App Group'u Apple Developer hesabına kaydeder. Uzantı paketi `receive_sharing_intent-1.9.0` yolundan bağladığı için paket `pubspec.yaml`'da sabit sürümdedir; yükseltilirse `Runner.xcodeproj`'daki yol da güncellenir.

```bash
supabase db push --remote                          # 20261207000000_shared_events.sql (bayraksız komut lokal stack'e gider)
supabase secrets set ANTHROPIC_API_KEY=... MAPBOX_SECRET_TOKEN=...
supabase functions deploy ingest-share
deno test supabase/functions                       # function testleri, ağ yok
```

`db push --remote` pooler'a bağlanırken "Initialising login role..."da takılır ya da zaman aşımına düşerse migration HTTPS üzerinden uygulanabilir: dosya `supabase db query --remote -f <dosya>.sql` ile çalıştırılır, ardından sürüm `supabase_migrations.schema_migrations` tablosuna aynı yoldan eklenir (`supabase migration list --remote` ile kontrol edilir).

**Eval:** (ayrıntı ve skor tablosu: [eval/README.md](eval/README.md))

```bash
pip install -r eval/requirements.txt
pytest eval                          # skorlama testleri, ağ yok
python -m eval.run_eval              # ölçüm (ANTHROPIC_API_KEY gerekir, yanıtlar önbelleğe alınır)
```

> Haritada tarih, kategori, ücretsiz/fiyat ve konuma göre mesafe filtreleri ile pin kümeleme hazır. Ana sayfa önizlemesi gerçek etkinlikleri gösterir; kategoriye dokununca filtrelenmiş harita açılır. Kaynakların uçtan uca canlı crawl kontrolü için [docs/sources.md](docs/sources.md).

## Güvenlik ve veri

- API anahtarları repoda tutulmaz; yalnızca `.env` (bkz. `.env.example`).
- `SUPABASE_SERVICE_ROLE_KEY` yalnızca crawler ve Edge Functions'ta kullanılır, uygulamaya girmez.
- **KVKK:** açık rıza ve aydınlatma metni, hesap silme seçeneği, kullanıcı konumu saklanmaz.
- Instagram scraping yapılmaz; yalnızca kullanıcının paylaştığı gönderiler işlenir. Paylaşılan görsel yalnızca taslak çıkarmak için Claude'a gider; saklanmaz ve loglanmaz.
- Kaynak sitelerin kullanım şartlarına ve robots.txt'ye uyulur; önce resmi API/RSS.

## Ekip

| Üye | Sorumluluk |
|---|---|
| A | Mobil: Flutter, harita, auth ekranları, share intent, organizatör formu |
| B | Backend/AI: Supabase şeması, crawler, Claude pipeline'ları, eval |
