-- Hesap silme (KVKK). delete-account Edge Function'ı auth.admin.deleteUser ile
-- auth.users satırını siler; gerisi veritabanında zincirleme gider:
--
--   auth.users ─cascade→ profiles ─cascade→ saved_events (hatırlatıcılar dahil)
--                                  └─ set null → events.created_by
--
-- Organizatör etkinlikleri için kural "yayında olmayan her şey silinir":
--   - pending / rejected: yalnızca sahibi ve admin görür, kamuya açık bir kayıt
--     değildir; kullanıcının verisi sayılır ve silinir (event_sources ve olası
--     saved_events satırları events FK'leriyle birlikte gider).
--   - published: haritada herkese açık bir duyurudur, başka kullanıcılar
--     kaydetmiş ve hatırlatıcı kurmuş olabilir. Etkinlik kalır, created_by null
--     olur; hesaba ve kişiye bağı kalmaz. origin = 'organizer' korunduğu için
--     crawler ve merge_events onu organizatör kaydı saymaya devam eder.
--
-- Temizlik Edge Function yerine bu tetikleyicide: profil hangi yoldan silinirse
-- silinsin (function, Supabase paneli, SQL) aynı kural uygulanır.

create function public.delete_profile_unpublished_events()
returns trigger
language plpgsql
-- Silmeyi auth servisi (supabase_auth_admin) başlatır; public.events üzerinde
-- yetkisi yoktur.
security definer
set search_path = public
as $$
begin
  delete from public.events
   where created_by = old.id
     and status <> 'published';
  return old;
end;
$$;

revoke all on function public.delete_profile_unpublished_events() from public, anon, authenticated;

create trigger profiles_delete_unpublished_events
  before delete on public.profiles
  for each row execute function public.delete_profile_unpublished_events();
