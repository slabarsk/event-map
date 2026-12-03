-- Admin paneli "Kullanıcılar" sayfası: admin_list_users yalnızca admin için,
-- yalnızca normal kullanıcıları ve yalnızca dar bir sütun kümesini döndürür.
-- Çalıştırma: `supabase test db`. Tek transaction, sonda geri alınır.
begin;
create extension if not exists pgtap with schema extensions;

select plan(12);

insert into auth.users (id, email, raw_user_meta_data) values
  ('30000000-0000-0000-0000-00000000000a', 'ayse@test.local',     '{"full_name": "Ayşe Yılmaz"}'),
  ('30000000-0000-0000-0000-00000000000b', 'mehmet@test.local',   '{"full_name": "Mehmet Demir"}'),
  ('30000000-0000-0000-0000-00000000000c', 'organizator@test.local', '{"full_name": "Organizatör", "role": "organizer", "org_name": "Sahne"}'),
  ('30000000-0000-0000-0000-00000000000d', 'admin@test.local',    '{"full_name": "Admin"}');

update public.profiles set role = 'admin' where id = '30000000-0000-0000-0000-00000000000d';
update public.profiles
   set onboarding_completed = true,
       preferences = '{"categories": ["concert"], "district": "Karşıyaka"}'::jsonb,
       created_at = now() - interval '1 day'
 where id = '30000000-0000-0000-0000-00000000000a';

-- Beklenen toplam, RLS devreye girmeden (admin normal profilleri göremez) alınır.
select set_config('test.total_users',
  (select count(*) from public.profiles where role = 'user')::text, true) as expected_total_users;

-- ---------------------------------------------------------------- normal kullanıcı
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "30000000-0000-0000-0000-00000000000a", "role": "authenticated"}', true);

select throws_ok($$ select * from public.admin_list_users() $$,
  '42501', null, 'normal kullanıcı kullanıcı listesini okuyamaz');

-- ---------------------------------------------------------------- organizatör
select set_config('request.jwt.claims', '{"sub": "30000000-0000-0000-0000-00000000000c", "role": "authenticated"}', true);

select throws_ok($$ select * from public.admin_list_users() $$,
  '42501', null, 'organizatör kullanıcı listesini okuyamaz');

-- ---------------------------------------------------------------- anon
set local role anon;
select throws_ok($$ select * from public.admin_list_users() $$,
  '42501', null, 'anon kullanıcı listesini çağıramaz');

-- ---------------------------------------------------------------- admin
set local role authenticated;
select set_config('request.jwt.claims', '{"sub": "30000000-0000-0000-0000-00000000000d", "role": "authenticated"}', true);

select is((select count(*) from public.admin_list_users() where id::text like '30000000-%')::int, 2,
  'admin yalnızca normal kullanıcıları listeler (organizatör ve admin hariç)');
select is((select count(*) from public.admin_list_users() where id = '30000000-0000-0000-0000-00000000000c')::int, 0,
  'organizatör hesabı listede yok');
select is((select count(*) from public.admin_list_users() where id = '30000000-0000-0000-0000-00000000000d')::int, 0,
  'admin hesabı listede yok');
select is((select email from public.admin_list_users() where id = '30000000-0000-0000-0000-00000000000a'),
  'ayse@test.local', 'e-posta auth.users''tan gelir');
select is((select full_name from public.admin_list_users() where id = '30000000-0000-0000-0000-00000000000a'),
  'Ayşe Yılmaz', 'ad profilden gelir');
select is((select onboarding_completed from public.admin_list_users() where id = '30000000-0000-0000-0000-00000000000a'),
  true, 'onboarding durumu döner');

-- Sonuç yalnızca bu sütunları içerir; tercihler ve KVKK zamanı sızmaz.
select is((
  select array_agg(k order by k)
    from (select jsonb_object_keys(to_jsonb(r)) as k from public.admin_list_users(1) r) s
), array['created_at', 'email', 'full_name', 'id', 'onboarding_completed', 'total_count'],
  'dönen sütunlar dar kümeyle sınırlı (preferences / kvkk_consent_at yok)');

select is((select max(total_count) from public.admin_list_users(1))::int,
  current_setting('test.total_users')::int,
  'total_count limit uygulansa da tüm normal kullanıcı sayısını verir');
select is((select count(*) from public.admin_list_users(1))::int, 1,
  'p_limit sonuç sayısını sınırlar');

select * from finish();
rollback;
