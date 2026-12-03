-- Hesap silme: auth.users satırı silinince kullanıcının verisi gider, başkalarının
-- verisi bozulmaz. delete-account Edge Function'ı auth.admin.deleteUser ile aynı
-- silmeyi yapar.
begin;
create extension if not exists pgtap with schema extensions;

select plan(17);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000d1', 'silinecek@test.local', '{"full_name": "Silinecek"}'),
  ('00000000-0000-0000-0000-0000000000d2', 'kalan@test.local',     '{"full_name": "Kalan"}'),
  ('00000000-0000-0000-0000-0000000000d3', 'org-sil@test.local',   '{"full_name": "Org", "role": "organizer", "org_name": "Silinen Sahne"}');

update public.profiles set organizer_status = 'approved' where id = '00000000-0000-0000-0000-0000000000d3';

select public.upsert_venue('Silme Testi Sahnesi', 'Konak', 38.4210, 27.1390) as v_id \gset

insert into public.events (id, title, starts_at, venue_id, category, price_status, status, origin, created_by) values
  ('50000000-0000-0000-0000-000000000001', 'Taranan Konser',    now() + interval '5 days', :'v_id', 'concert',  'unknown', 'published', 'crawl',     null),
  ('50000000-0000-0000-0000-000000000002', 'Yayındaki Atölye',  now() + interval '6 days', :'v_id', 'workshop', 'unknown', 'published', 'organizer', '00000000-0000-0000-0000-0000000000d3'),
  ('50000000-0000-0000-0000-000000000003', 'Bekleyen Söyleşi',  now() + interval '7 days', :'v_id', 'talk',     'unknown', 'pending',   'organizer', '00000000-0000-0000-0000-0000000000d3'),
  ('50000000-0000-0000-0000-000000000004', 'Reddedilen Parti',  now() + interval '8 days', :'v_id', 'party',    'unknown', 'rejected',  'organizer', '00000000-0000-0000-0000-0000000000d3');

insert into public.event_sources (event_id, source_id, url, external_id)
select '50000000-0000-0000-0000-000000000003', id, 'organizer:bekleyen', 'bekleyen'
  from public.sources where slug = 'organizer-form';

insert into public.saved_events (user_id, event_id, remind_at) values
  ('00000000-0000-0000-0000-0000000000d1', '50000000-0000-0000-0000-000000000001', now() + interval '4 days'),
  ('00000000-0000-0000-0000-0000000000d1', '50000000-0000-0000-0000-000000000002', null),
  ('00000000-0000-0000-0000-0000000000d2', '50000000-0000-0000-0000-000000000001', null),
  ('00000000-0000-0000-0000-0000000000d2', '50000000-0000-0000-0000-000000000002', now() + interval '5 days');

-- ---------------------------------------------------------------- tetikleyici
select ok(
  (select prosecdef from pg_proc where proname = 'delete_profile_unpublished_events'),
  'temizlik fonksiyonu security definer (silmeyi auth servisi başlatır)');
select ok(
  not has_function_privilege('anon', 'public.delete_profile_unpublished_events()', 'execute')
  and not has_function_privilege('authenticated', 'public.delete_profile_unpublished_events()', 'execute'),
  'temizlik fonksiyonu istemcilere açık değil');

-- ---------------------------------------------------------------- normal kullanıcı
delete from auth.users where id = '00000000-0000-0000-0000-0000000000d1';

select is(
  (select count(*) from public.profiles where id = '00000000-0000-0000-0000-0000000000d1')::int,
  0, 'kullanıcı silinince profili gider');
select is(
  (select count(*) from public.saved_events where user_id = '00000000-0000-0000-0000-0000000000d1')::int,
  0, 'kayıtlı etkinlikleri ve hatırlatıcıları gider');
select is(
  (select count(*) from public.saved_events where user_id = '00000000-0000-0000-0000-0000000000d2')::int,
  2, 'başka kullanıcının kayıtları kalır');
select is(
  (select count(*) from public.events
    where id in ('50000000-0000-0000-0000-000000000001', '50000000-0000-0000-0000-000000000002'))::int,
  2, 'kullanıcının kaydettiği etkinlikler silinmez');

-- ---------------------------------------------------------------- organizatör
delete from auth.users where id = '00000000-0000-0000-0000-0000000000d3';

select is(
  (select count(*) from public.profiles where id = '00000000-0000-0000-0000-0000000000d3')::int,
  0, 'organizatör silinince profili (organizasyon bilgileri dahil) gider');
select is(
  (select count(*) from public.events where id = '50000000-0000-0000-0000-000000000003')::int,
  0, 'bekleyen etkinliği silinir');
select is(
  (select count(*) from public.events where id = '50000000-0000-0000-0000-000000000004')::int,
  0, 'reddedilen etkinliği silinir');
select is(
  (select count(*) from public.event_sources where event_id = '50000000-0000-0000-0000-000000000003')::int,
  0, 'silinen etkinliğin kaynak eşlemesi de gider');
select is(
  (select count(*) from public.events where created_by = '00000000-0000-0000-0000-0000000000d3')::int,
  0, 'hesaba bağlı etkinlik kalmaz');
select is(
  (select row(status, origin, created_by)::text from public.events
    where id = '50000000-0000-0000-0000-000000000002'),
  row('published', 'organizer', null::uuid)::text,
  'yayındaki etkinlik kalır, sahibi null olur, organizatör kaydı sayılmaya devam eder');
select is(
  (select remind_at is not null from public.saved_events
    where user_id = '00000000-0000-0000-0000-0000000000d2'
      and event_id = '50000000-0000-0000-0000-000000000002'),
  true, 'başkasının yayındaki etkinliğe kurduğu hatırlatıcı korunur');
select is(
  (select count(*) from public.events where id = '50000000-0000-0000-0000-000000000001')::int,
  1, 'organizatörle ilgisi olmayan etkinlik etkilenmez');

-- ---------------------------------------------------------------- RLS
-- Sahipsiz yayındaki etkinlik herkese görünür, kimse tarafından düzenlenemez.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000d2", "role": "authenticated"}', true);

select is(
  (select count(*) from public.events where id = '50000000-0000-0000-0000-000000000002')::int,
  1, 'sahipsiz yayındaki etkinlik haritada görünmeye devam eder');
select is_empty(
  $$ update public.events set title = 'Ele geçirildi'
      where id = '50000000-0000-0000-0000-000000000002' returning id $$,
  'sahipsiz etkinliği başka kullanıcı düzenleyemez');

reset role;

select is(
  (select count(*) from public.profiles where id = '00000000-0000-0000-0000-0000000000d2')::int,
  1, 'başka kullanıcının profili kalır');

select * from finish();
rollback;
