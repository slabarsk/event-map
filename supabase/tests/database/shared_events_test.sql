-- submit_shared_event ve events_near'da bekleyen paylaşımların görünürlüğü.
-- Çalıştırma: `supabase test db`. Her şey tek transaction içinde, sonda geri alınır.
begin;
create extension if not exists pgtap with schema extensions;

select plan(17);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000d1', 'pay1@test.local', '{"full_name": "Paylaşan"}'),
  ('00000000-0000-0000-0000-0000000000d2', 'pay2@test.local', '{"full_name": "Başkası"}'),
  ('00000000-0000-0000-0000-0000000000d3', 'pay3@test.local', '{"full_name": "Çok Paylaşan"}'),
  ('00000000-0000-0000-0000-0000000000d9', 'adm@test.local',  '{"full_name": "Admin"}');
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0000-0000000000d9';

select public.upsert_venue('Paylaşım Test Sahnesi', 'Alsancak/İzmir', 38.4370, 27.1430) as venue_id \gset

-- ---------------------------------------------------------------- anon
set local role anon;
select throws_ok(
  format($$ select public.submit_shared_event('https://www.instagram.com/p/abc/', 'X',
           now() + interval '1 day', 'concert', p_venue_id => %L) $$, :'venue_id'),
  '42501', null, 'anon paylaşım gönderemez');

-- ---------------------------------------------------------------- paylaşan kullanıcı
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000d1", "role": "authenticated"}', true);

select public.submit_shared_event(
  'https://www.instagram.com/p/abc123/', 'Instagram Konseri', now() + interval '1 day', 'concert',
  p_venue_id => :'venue_id', p_price_min => 200, p_price_max => 350
) as sh1 \gset

select is(
  (select row(status, origin, created_by, price_min, price_max, price_status)::text
     from public.events where id = :'sh1'),
  row('pending', 'share', '00000000-0000-0000-0000-0000000000d1'::uuid,
      200::numeric(10,2), 350::numeric(10,2), 'listed')::text,
  'paylaşım pending, origin share ve paylaşana ait');
select is(
  (select es.url from public.event_sources es join public.sources s on s.id = es.source_id
    where es.event_id = :'sh1' and s.slug = 'user-share'),
  'https://www.instagram.com/p/abc123/', 'Instagram bağlantısı user-share kaynağına yazılır');

select public.submit_shared_event(
  null, 'Bağlantısız Sergi', now() + interval '2 days', 'exhibition',
  p_venue_name => 'Yeni Paylaşım Galerisi', p_lat => 38.4600, p_lng => 27.1000, p_is_free => true
) as sh2 \gset
select is(
  (select row(v.name, e.price_min, e.price_status)::text
     from public.events e join public.venues v on v.id = e.venue_id where e.id = :'sh2'),
  row('Yeni Paylaşım Galerisi', 0::numeric(10,2), 'listed')::text,
  'yeni mekân oluşturulur, ücretsiz etkinlik 0 ve listed');
select alike(
  (select es.url from public.event_sources es where es.event_id = :'sh2'),
  'share:%', 'bağlantı yoksa kaynak adresi share:<id> olur');

select throws_ok(
  format($$ select public.submit_shared_event('javascript:alert(1)', 'X',
           now() + interval '1 day', 'concert', p_venue_id => %L) $$, :'venue_id'),
  '22023', null, 'web bağlantısı olmayan kaynak reddedilir');
select throws_ok(
  format($$ select public.submit_shared_event('https://www.instagram.com/p/x/', 'Geçmiş',
           now() - interval '1 day', 'concert', p_venue_id => %L) $$, :'venue_id'),
  '22023', null, 'geçmiş tarihli paylaşım reddedilir');
select throws_ok(
  $$ select public.submit_shared_event('https://www.instagram.com/p/x/', 'Konumsuz',
       now() + interval '1 day', 'concert', p_venue_name => 'Bir Yer') $$,
  '22023', null, 'yeni mekân konumsuz gönderilemez');

select is(
  (select status from public.events_near() where id = :'sh1'),
  'pending', 'paylaşan kendi bekleyen paylaşımını haritada görür');
select is(
  (select count(*) from public.event_detail(:'sh1'))::int,
  1, 'paylaşan kendi bekleyen paylaşımının detayını açar');

-- ---------------------------------------------------------------- başka kullanıcı ve anon
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000d2", "role": "authenticated"}', true);
select is(
  (select count(*) from public.events_near() where id in (:'sh1', :'sh2'))::int,
  0, 'bekleyen paylaşım başka kullanıcının haritasına girmez');

set local role anon;
select set_config('request.jwt.claims', '', true);
select is(
  (select count(*) from public.events_near() where id in (:'sh1', :'sh2'))::int,
  0, 'bekleyen paylaşım anon haritasına girmez');

-- ---------------------------------------------------------------- admin onayı
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000d9", "role": "authenticated"}', true);
select lives_ok(format($$ select public.approve_event(%L) $$, :'sh1'), 'admin paylaşımı yayınlar');

select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000d2", "role": "authenticated"}', true);
select is(
  (select status from public.events_near() where id = :'sh1'),
  'published', 'onaydan sonra herkes görür');

-- ---------------------------------------------------------------- organizatörün bekleyenleri
-- Haritaya yalnızca bekleyen paylaşımlar girer, organizatör etkinlikleri değil.
reset role;
insert into public.events (title, starts_at, venue_id, category, status, origin, created_by)
values ('Org Bekleyen', now() + interval '1 day', :'venue_id', 'concert', 'pending', 'organizer',
        '00000000-0000-0000-0000-0000000000d1')
returning id as org_ev \gset
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000d1", "role": "authenticated"}', true);
select is(
  (select count(*) from public.events_near() where id = :'org_ev')::int,
  0, 'organizatörün bekleyen etkinliği haritaya girmez');

-- ---------------------------------------------------------------- günlük sınır
reset role;
insert into public.events (title, starts_at, venue_id, category, status, origin, created_by)
select 'Toplu ' || g, now() + interval '1 day', :'venue_id', 'concert', 'pending', 'share',
       '00000000-0000-0000-0000-0000000000d3'
  from generate_series(1, 20) g;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000d3", "role": "authenticated"}', true);
select throws_ok(
  format($$ select public.submit_shared_event('https://www.instagram.com/p/y/', 'Fazla',
           now() + interval '1 day', 'concert', p_venue_id => %L) $$, :'venue_id'),
  '54000', null, '24 saatte 20 paylaşımdan sonrası reddedilir');

select is(
  (select count(*) from public.events where origin = 'share'
     and created_by = '00000000-0000-0000-0000-0000000000d3')::int,
  20, 'sınırı aşan paylaşım yazılmaz');

select * from finish();
rollback;
