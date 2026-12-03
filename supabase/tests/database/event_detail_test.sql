-- Etkinlik detay ekranı: event_detail(uuid) tek etkinliği, kaynaklarıyla birlikte
-- döndürür; görünürlüğü events RLS'i belirler.
-- Çalıştırma: `supabase test db`. Tek transaction, sonda geri alınır.
begin;
create extension if not exists pgtap with schema extensions;

select plan(14);

insert into auth.users (id, email, raw_user_meta_data) values
  ('40000000-0000-0000-0000-00000000000a', 'ayse@test.local',  '{"full_name": "Ayşe"}'),
  ('40000000-0000-0000-0000-00000000000c', 'org@test.local',   '{"full_name": "Org", "role": "organizer", "org_name": "Sahne"}'),
  ('40000000-0000-0000-0000-00000000000d', 'org2@test.local',  '{"full_name": "Org2", "role": "organizer", "org_name": "Başka Sahne"}'),
  ('40000000-0000-0000-0000-00000000000e', 'admin@test.local', '{"full_name": "Admin"}');

update public.profiles set organizer_status = 'approved'
 where id in ('40000000-0000-0000-0000-00000000000c', '40000000-0000-0000-0000-00000000000d');
update public.profiles set role = 'admin' where id = '40000000-0000-0000-0000-00000000000e';

select public.upsert_venue('Detay Test Sahnesi', 'Konak/İzmir', 38.4230, 27.1387) as venue_id \gset

insert into public.events
  (id, title, description, starts_at, ends_at, venue_id, category, price_min, price_max,
   price_status, image_url, ticket_url, status, origin, created_by, requires_registration) values
  ('40000000-0000-0000-0000-000000000001', 'Yayında Konser', 'Açıklama', now() + interval '2 days',
   now() + interval '2 days 2 hours', :'venue_id', 'concert', 250, 450, 'listed',
   'https://example.org/afis.jpg', 'https://example.org/bilet', 'published', 'crawl', null, true),
  ('40000000-0000-0000-0000-000000000002', 'Geçmiş Oyun', null, now() - interval '10 days',
   null, :'venue_id', 'theatre', 0, 0, 'listed', null, null, 'published', 'crawl', null, false),
  ('40000000-0000-0000-0000-000000000003', 'Bekleyen Atölye', null, now() + interval '3 days',
   null, :'venue_id', 'workshop', null, null, 'unknown', null, null, 'pending', 'organizer',
   '40000000-0000-0000-0000-00000000000c', false);

insert into public.sources (id, slug, name, type, base_url, enabled) values
  ('41000000-0000-0000-0000-000000000001', 'detay-test-a', 'Kaynak A', 'api', null, true),
  ('41000000-0000-0000-0000-000000000002', 'detay-test-b', 'Kaynak B', 'api', null, true),
  ('41000000-0000-0000-0000-000000000003', 'detay-test-kapali', 'Kapalı Kaynak', 'api', null, false);

insert into public.event_sources (event_id, source_id, url, external_id, idx) values
  ('40000000-0000-0000-0000-000000000001', '41000000-0000-0000-0000-000000000001', 'https://a.example/1', 'x1', 0),
  -- Aynı sayfadan çıkan ikinci etkinlik satırı: listede tek görünür.
  ('40000000-0000-0000-0000-000000000001', '41000000-0000-0000-0000-000000000001', 'https://a.example/1', 'x1', 1),
  ('40000000-0000-0000-0000-000000000001', '41000000-0000-0000-0000-000000000002', 'https://b.example/9', 'y9', 0),
  ('40000000-0000-0000-0000-000000000001', '41000000-0000-0000-0000-000000000003', 'https://kapali.example/3', 'z3', 0);

-- ---------------------------------------------------------------- anon
set local role anon;
select set_config('request.jwt.claims', '{"role": "anon"}', true);

select is((select title from public.event_detail('40000000-0000-0000-0000-000000000001')),
  'Yayında Konser', 'anon yayınlanmış etkinliği kimliğiyle okur');
select is((select venue_name from public.event_detail('40000000-0000-0000-0000-000000000001')),
  'Detay Test Sahnesi', 'mekân adı gelir');
select ok((select lat between 38.42 and 38.43 and lng between 27.13 and 27.14
             from public.event_detail('40000000-0000-0000-0000-000000000001')),
  'mekân koordinatı enlem/boylam olarak gelir');
select is((select requires_registration from public.event_detail('40000000-0000-0000-0000-000000000001')),
  true, 'başvuru ile katılım bilgisi gelir');
select is((select jsonb_array_length(sources) from public.event_detail('40000000-0000-0000-0000-000000000001')),
  2, 'kaynaklar tekilleşir ve devre dışı kaynak listede yok');
select is((select sources -> 0 ->> 'name' from public.event_detail('40000000-0000-0000-0000-000000000001')),
  'Kaynak A', 'kaynak adı ve bağlantısı ada göre sıralı döner');
select is((select source_count from public.event_detail('40000000-0000-0000-0000-000000000001')),
  4::bigint, 'source_count events_near ile aynı şekilde satırları sayar');
select is((select count(*) from public.event_detail('40000000-0000-0000-0000-000000000002'))::int, 1,
  'geçmiş etkinlik de açılır (zaman penceresi yok)');
select is((select jsonb_array_length(sources) from public.event_detail('40000000-0000-0000-0000-000000000002')),
  0, 'kaynağı olmayan etkinlikte boş liste döner');
select is((select count(*) from public.event_detail('40000000-0000-0000-0000-000000000003'))::int, 0,
  'anon bekleyen etkinliği göremez');
select is((select count(*) from public.event_detail('40000000-0000-0000-0000-0000000000ff'))::int, 0,
  'olmayan kimlik boş sonuç döner');

-- ---------------------------------------------------------------- organizatör
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "40000000-0000-0000-0000-00000000000c", "role": "authenticated"}', true);
select is((select count(*) from public.event_detail('40000000-0000-0000-0000-000000000003'))::int, 1,
  'organizatör kendi bekleyen etkinliğini görür');

select set_config('request.jwt.claims', '{"sub": "40000000-0000-0000-0000-00000000000d", "role": "authenticated"}', true);
select is((select count(*) from public.event_detail('40000000-0000-0000-0000-000000000003'))::int, 0,
  'başka organizatör bekleyen etkinliği göremez');

-- ---------------------------------------------------------------- admin
select set_config('request.jwt.claims', '{"sub": "40000000-0000-0000-0000-00000000000e", "role": "authenticated"}', true);
select is((select count(*) from public.event_detail('40000000-0000-0000-0000-000000000003'))::int, 1,
  'admin bekleyen etkinliği görür');

select * from finish();
rollback;
