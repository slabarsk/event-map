-- Instagram paylaşımı → pin (Demo Day c).
--
-- Kullanıcı bir gönderiyi uygulamaya paylaşır, ingest-share Edge Function'ı
-- Claude ile taslak çıkarır, kullanıcı onay formunda düzeltip gönderir. Bu
-- migration gönderme adımıdır:
--
--   submit_shared_event : giriş yapmış her kullanıcı paylaşılan etkinliği
--                         gönderir. Etkinlik 'pending' ve origin = 'share'
--                         olarak yazılır; Instagram bağlantısı user-share
--                         kaynağı altında event_sources'a girer.
--   events_near         : yayınlanmışlara ek olarak çağıranın kendi bekleyen
--                         paylaşımlarını döndürür (yeni `status` sütunu ile).
--                         Paylaşan kişi pinini hemen görür; herkes admin
--                         onayından (approve_event) sonra görür.
--
-- Instagram'dan hiçbir şey sunucu tarafında çekilmez (scraping yok); bağlantı
-- yalnızca kaynak adresi olarak saklanır.

-- ---------------------------------------------------------------------------
-- submit_shared_event
-- Mekân ve fiyat kuralları submit_event ile aynı. Kötüye kullanıma karşı bir
-- kullanıcının 24 saatte gönderebileceği paylaşım sayısı sınırlıdır.
-- ---------------------------------------------------------------------------
create function public.submit_shared_event(
  p_source_url            text,
  p_title                 text,
  p_starts_at             timestamptz,
  p_category              text,
  p_description           text default null,
  p_ends_at               timestamptz default null,
  p_venue_id              uuid default null,
  p_venue_name            text default null,
  p_venue_address         text default null,
  p_lat                   double precision default null,
  p_lng                   double precision default null,
  p_is_free               boolean default false,
  p_price_min             numeric default null,
  p_price_max             numeric default null,
  p_ticket_url            text default null,
  p_requires_registration boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid    uuid := auth.uid();
  v_url    text := nullif(trim(coalesce(p_source_url, '')), '');
  v_venue  uuid := p_venue_id;
  v_event  uuid;
  v_min    numeric := case when p_is_free then 0 else p_price_min end;
  v_max    numeric := case when p_is_free then 0 else coalesce(p_price_max, p_price_min) end;
  v_source uuid;
begin
  if v_uid is null then
    raise exception 'sign in required' using errcode = '42501';
  end if;
  if (select count(*) from public.events
       where created_by = v_uid and origin = 'share'
         and created_at > now() - interval '24 hours') >= 20 then
    raise exception 'too many shares today' using errcode = '54000';
  end if;
  if v_url is not null and v_url !~* '^https?://[^\s/]+\.[^\s]+$' then
    raise exception 'source url must be a web link' using errcode = '22023';
  end if;
  if length(trim(coalesce(p_title, ''))) = 0 then
    raise exception 'title is required' using errcode = '22023';
  end if;
  if p_starts_at is null or p_starts_at < now() - interval '1 hour' then
    raise exception 'start time must be in the future' using errcode = '22023';
  end if;
  if v_min is null and v_max is not null then
    v_min := v_max;
  end if;

  if v_venue is null then
    if length(trim(coalesce(p_venue_name, ''))) = 0 or p_lat is null or p_lng is null then
      raise exception 'venue name and location are required' using errcode = '22023';
    end if;
    if p_lat not between 35 and 43 or p_lng not between 25 and 45 then
      raise exception 'venue location is outside Turkey' using errcode = '22023';
    end if;
    v_venue := public.upsert_venue(p_venue_name, nullif(trim(coalesce(p_venue_address, '')), ''), p_lat, p_lng);
  elsif not exists (select 1 from public.venues where id = v_venue) then
    raise exception 'venue not found' using errcode = '22023';
  end if;

  insert into public.events (
    title, description, starts_at, ends_at, venue_id, category,
    price_min, price_max, price_status, ticket_url,
    requires_registration, status, origin, created_by
  ) values (
    trim(p_title), nullif(trim(coalesce(p_description, '')), ''), p_starts_at, p_ends_at, v_venue,
    coalesce(p_category, 'other'),
    v_min, v_max,
    case when v_min is null and v_max is null then 'unknown' else 'listed' end,
    nullif(trim(coalesce(p_ticket_url, '')), ''),
    coalesce(p_requires_registration, false), 'pending', 'share', v_uid
  )
  returning id into v_event;

  select id into v_source from public.sources where slug = 'user-share';
  if v_source is not null then
    insert into public.event_sources (event_id, source_id, url, external_id)
    values (v_event, v_source, coalesce(v_url, 'share:' || v_event), v_event::text);
  end if;

  return v_event;
end;
$$;

revoke all on function public.submit_shared_event(text, text, timestamptz, text, text, timestamptz,
  uuid, text, text, double precision, double precision, boolean, numeric, numeric, text, boolean)
  from public, anon;
grant execute on function public.submit_shared_event(text, text, timestamptz, text, text, timestamptz,
  uuid, text, text, double precision, double precision, boolean, numeric, numeric, text, boolean)
  to authenticated;

-- ---------------------------------------------------------------------------
-- events_near: çağıranın bekleyen paylaşımları da gelir.
-- Gövde 20261118130000_requires_registration.sql ile aynı; değişenler WHERE'deki
-- durum koşulu ve sondaki `status` sütunu. Organizatörün bekleyen etkinlikleri
-- haritaya girmez (organizatör paneli onları ayrıca listeler).
-- ---------------------------------------------------------------------------
drop function public.events_near(double precision, double precision, integer,
  timestamptz, timestamptz, text[], numeric);

create function public.events_near(
  p_lat        double precision default null,
  p_lng        double precision default null,
  p_radius_m   integer default 5000,
  p_from       timestamptz default now(),
  p_to         timestamptz default null,
  p_categories text[] default null,
  p_max_price  numeric default null
)
returns table (
  id               uuid,
  title            text,
  description      text,
  starts_at        timestamptz,
  ends_at          timestamptz,
  category         text,
  price_min        numeric,
  price_max        numeric,
  price_status     text,
  price_source_url text,
  image_url        text,
  ticket_url       text,
  venue_id         uuid,
  venue_name       text,
  venue_address    text,
  lat              double precision,
  lng              double precision,
  distance_m       double precision,
  source_count     bigint,
  requires_registration boolean,
  status           text
)
language sql
stable
security invoker
set search_path = public, extensions
as $$
  with origin as (
    select case when p_lat is null or p_lng is null then null
                else st_setsrid(st_makepoint(p_lng, p_lat), 4326)::geography end as g
  )
  select
    e.id, e.title, e.description, e.starts_at, e.ends_at, e.category::text,
    e.price_min, e.price_max, e.price_status, e.price_source_url, e.image_url, e.ticket_url,
    v.id, v.name, v.address,
    st_y(v.location::geometry), st_x(v.location::geometry),
    case when o.g is null then null else st_distance(v.location, o.g) end,
    (select count(*) from public.event_sources es where es.event_id = e.id),
    e.requires_registration,
    e.status
  from public.events e
  join public.venues v on v.id = e.venue_id
  cross join origin o
  where (
          e.status = 'published'
          or (e.status = 'pending' and e.origin = 'share'
              and e.created_by is not null and e.created_by = auth.uid())
        )
    and v.location is not null
    and coalesce(e.ends_at, e.starts_at + interval '3 hours') >= coalesce(p_from, now())
    and (p_to is null or e.starts_at <= p_to)
    and (p_categories is null or cardinality(p_categories) = 0 or e.category = any (p_categories))
    and (p_max_price is null or coalesce(e.price_min, e.price_max) <= p_max_price)
    and (o.g is null or st_dwithin(v.location, o.g, greatest(coalesce(p_radius_m, 5000), 0)))
  order by
    case when o.g is null then null else st_distance(v.location, o.g) end nulls last,
    e.starts_at
  limit 500;
$$;

grant execute on function public.events_near(double precision, double precision, integer,
  timestamptz, timestamptz, text[], numeric) to anon, authenticated, service_role;

-- ingest-share Edge Function'ı taslaktaki mekânı bilinen mekânlarla eşleştirir.
-- match_venue yalnızca service_role'a açık kalır (function service-role ile çağırır).
