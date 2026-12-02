-- Admin paneli: kayıtlı (normal) kullanıcıları listeleme.
--
-- 20261118120000_admin_profiles.sql admin'in normal kullanıcı profillerini
-- okumasını bilerek kapatmıştı (KVKK veri minimizasyonu). Panelde "Kullanıcılar"
-- sayfası için bu erişim yeniden açılıyor, ama profiles üzerindeki RLS
-- politikasını genişletmek yerine dar bir RPC ile: yalnızca ad, e-posta, kayıt
-- tarihi ve onboarding durumu döner. Tercihler (kategori, ilçe, bütçe),
-- bildirim ayarları ve KVKK onay zamanı admin'e AÇILMAZ. Organizatörler zaten
-- başvuru ekranından görülür; admin hesapları listelenmez.
create function public.admin_list_users(p_limit int default 200)
returns table (
  id                   uuid,
  full_name            text,
  email                text,
  onboarding_completed boolean,
  created_at           timestamptz,
  total_count          bigint
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'admin only' using errcode = '42501';
  end if;
  return query
    select p.id,
           p.full_name,
           u.email::text,
           p.onboarding_completed,
           p.created_at,
           count(*) over ()
      from public.profiles p
      join auth.users u on u.id = p.id
     where p.role = 'user'
     order by p.created_at desc
     limit greatest(1, least(coalesce(p_limit, 200), 500));
end;
$$;

revoke all on function public.admin_list_users(int) from public, anon;
grant execute on function public.admin_list_users(int) to authenticated;
