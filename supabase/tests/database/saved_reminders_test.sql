-- saved_events.remind_at: yalnızca sahibi değiştirir, merge_events taşır.
begin;
create extension if not exists pgtap with schema extensions;

select plan(8);

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000f1', 'ayse-hatirlat@test.local', '{"full_name": "Ayşe"}'),
  ('00000000-0000-0000-0000-0000000000f2', 'burak-hatirlat@test.local', '{"full_name": "Burak"}');

select public.upsert_venue('Hatırlatıcı Sahnesi', 'Konak', 38.4200, 27.1400) as v_id \gset

insert into public.events (id, title, starts_at, venue_id, category, price_status, status, origin) values
  ('40000000-0000-0000-0000-000000000001', 'Caz Gecesi', '2026-12-20 21:00:00+03', :'v_id', 'concert', 'unknown', 'published', 'crawl'),
  ('40000000-0000-0000-0000-000000000002', 'Caz Gecesi', '2026-12-20 21:00:00+03', :'v_id', 'concert', 'unknown', 'published', 'crawl'),
  ('40000000-0000-0000-0000-000000000003', 'Başka Etkinlik', '2026-12-21 20:00:00+03', :'v_id', 'theatre', 'unknown', 'published', 'crawl');

insert into public.saved_events (user_id, event_id) values
  ('00000000-0000-0000-0000-0000000000f1', '40000000-0000-0000-0000-000000000002');

-- ---------------------------------------------------------------- Ayşe
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000f1", "role": "authenticated"}', true);

select lives_ok(
  $$ update public.saved_events set remind_at = '2026-12-20 19:00:00+03'
     where event_id = '40000000-0000-0000-0000-000000000002' $$,
  'Ayşe kendi kaydına hatırlatıcı kurar'
);
select is(
  (select remind_at from public.saved_events where event_id = '40000000-0000-0000-0000-000000000002'),
  '2026-12-20 19:00:00+03'::timestamptz,
  'hatırlatıcı zamanı saklanır'
);
select throws_ok(
  $$ update public.saved_events set event_id = '40000000-0000-0000-0000-000000000003'
     where event_id = '40000000-0000-0000-0000-000000000002' $$,
  '42501', null, 'güncellemeyle kaydın etkinliği değiştirilemez'
);

-- ---------------------------------------------------------------- Burak
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000f2", "role": "authenticated"}', true);
update public.saved_events set remind_at = '2026-12-01 10:00:00+03'
  where event_id = '40000000-0000-0000-0000-000000000002';

-- ---------------------------------------------------------------- anon
set local role anon;
select set_config('request.jwt.claims', '{"role": "anon"}', true);
select throws_ok(
  $$ update public.saved_events set remind_at = now() $$,
  '42501', null, 'anon hatırlatıcı değiştiremez'
);

reset role;

select is(
  (select remind_at from public.saved_events
    where user_id = '00000000-0000-0000-0000-0000000000f1'
      and event_id = '40000000-0000-0000-0000-000000000002'),
  '2026-12-20 19:00:00+03'::timestamptz,
  'Burak, Ayşe''nin hatırlatıcısını değiştiremez'
);

-- ---------------------------------------------------------------- merge_events
select is(
  public.merge_events('40000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000002'),
  '40000000-0000-0000-0000-000000000002'::uuid,
  'merge_events kopya kaydı siler'
);
select is(
  (select remind_at from public.saved_events
    where user_id = '00000000-0000-0000-0000-0000000000f1'
      and event_id = '40000000-0000-0000-0000-000000000001'),
  '2026-12-20 19:00:00+03'::timestamptz,
  'merge_events hatırlatıcıyı korunan kayda taşır'
);
select is(
  (select count(*) from public.saved_events
    where event_id = '40000000-0000-0000-0000-000000000002')::int,
  0,
  'silinen kopyada kayıt kalmaz'
);

select * from finish();
rollback;
