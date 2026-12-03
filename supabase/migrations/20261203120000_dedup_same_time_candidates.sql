-- Stage 6: duplicate aday eşiği (eval bulgusu).
--
-- find_event_candidates başlık benzerliği >= 0.25 olmayan adayları hiç döndürmüyordu. Ölçümde
-- (eval/datasets/dedup.jsonl) gerçek duplicate'lerin %19'u bu yüzden Claude'a hiç ulaşmadı:
-- "İDSO - Florian Uhlig" ile "İzmir Devlet Senfoni Orkestrası 27 Kasım 2026 Konseri" (0.01),
-- topluluk adı yerine üyelerin adları (0.18) gibi.
--
-- Yeni kural: aynı mekân ya da 200 m içinde ve
--   * başlangıç ±2 saat ve başlık benzerliği >= 0.25 (eskisi gibi), YA DA
--   * başlangıç ±30 dakika (başlık benzerliğinden bağımsız).
-- Benzerliği düşük aynı saatli adaylar otomatik birleşmez (crawler/dedup: >= 0.75 gerekir);
-- kararı Claude verir. Sıralama değişmedi: benzer başlıklar önce, en fazla 5 aday.

create or replace function public.find_event_candidates(
  p_title     text,
  p_starts_at timestamptz,
  p_venue_id  uuid,
  p_exclude   uuid default null
)
returns table (
  id          uuid,
  title       text,
  description text,
  starts_at   timestamptz,
  venue_id    uuid,
  venue_name  text,
  category    text,
  title_sim   real,
  distance_m  double precision,
  same_venue  boolean
)
language sql
stable
security definer
set search_path = public, extensions
as $$
  with me as (
    select location, public.normalize_text(p_title) as norm_title
      from public.venues where id = p_venue_id
  ),
  cand as (
    select
      e.id, e.title, e.description, e.starts_at, e.venue_id, v.name as venue_name,
      e.category::text as category, e.created_at,
      greatest(
        similarity(public.normalize_text(e.title), me.norm_title),
        similarity(lower(e.title), lower(coalesce(p_title, '')))
      )::real as title_sim,
      case when me.location is null or v.location is null then null
           else st_distance(v.location, me.location) end as distance_m,
      (e.venue_id = p_venue_id) as same_venue,
      (public.normalize_text(e.title) = me.norm_title) as same_title
    from public.events e
    join public.venues v on v.id = e.venue_id
    cross join me
    where e.status = 'published'
      and me.norm_title <> ''
      and (p_exclude is null or e.id <> p_exclude)
      and e.starts_at between p_starts_at - interval '2 hours' and p_starts_at + interval '2 hours'
      and (
        e.venue_id = p_venue_id
        or (me.location is not null and v.location is not null and st_dwithin(v.location, me.location, 200))
      )
  )
  select c.id, c.title, c.description, c.starts_at, c.venue_id, c.venue_name, c.category,
         c.title_sim, c.distance_m, c.same_venue
    from cand c
   where c.title_sim >= 0.25
      or c.starts_at between p_starts_at - interval '30 minutes' and p_starts_at + interval '30 minutes'
   order by c.same_title desc, c.title_sim desc, c.same_venue desc, c.created_at asc
   limit 5;
$$;

revoke all on function public.find_event_candidates(text, timestamptz, uuid, uuid) from public, anon, authenticated;
grant execute on function public.find_event_candidates(text, timestamptz, uuid, uuid) to service_role;
