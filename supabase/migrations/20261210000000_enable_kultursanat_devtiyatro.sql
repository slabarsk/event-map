-- İki kaynak açılır. Herkese açık liste sayfaları 10 Aralık 2026'da gerçek tarayıcıyla
-- doğrulandı; ikisi de JS ile çizildiği için liste Playwright, detay beklemeli Firecrawl.
-- kultursanat: robots.txt kısıt koymaz; ana sayfadaki "Tüm Etkinlikler" ızgarası okunur.
-- devtiyatro: robots.txt yalnızca /api/ yasaklar; İzmir bölge sayfası ve oyun sayfaları okunur.
-- passo kapalı kalır (HTTP 403).
insert into public.sources (slug, name, type, base_url, enabled, notes) values
  ('kultursanat', 'İzmir Kültürsanat', 'playwright', 'https://kultursanat.izmir.bel.tr', true,
   'Ana sayfa "Tüm Etkinlikler" ızgarası Playwright; /event/<slug>/<uuid> detayları beklemeli Firecrawl. Seans linkleri alınmaz.'),
  ('devtiyatro', 'Devlet Tiyatroları İzmir', 'playwright', 'https://devtiyatro.gov.tr', true,
   'İzmir bölge sayfasındaki oyun ızgarası Playwright; oyun takvimi beklemeli Firecrawl, yalnızca İzmir seansları. /api/ çağrılmaz.')
on conflict (slug) do update set
  name = excluded.name, type = excluded.type, base_url = excluded.base_url,
  enabled = excluded.enabled, notes = excluded.notes;
