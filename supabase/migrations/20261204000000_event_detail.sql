-- Etkinlik detay ekranı: tek bir etkinliği kimliğiyle okuma.
--
-- events_near liste/harita içindir (zaman penceresi, 500 satır sınırı, yalnızca
-- yayınlanmış). Detay sayfası ise bir kimlikle açılır (kayıtlı, paylaşılan ya da
-- tarayıcıda yenilenen adres) ve geçmiş etkinliği de göstermelidir. Satır
-- şekli events_near ile aynıdır (istemcide aynı MapEvent çözümleyicisi), sonuna
-- etkinliğin geldiği kaynakların adı ve bağlantısı eklenir.
--
-- security invoker: görünürlüğü events RLS'i belirler. Yayınlanmış etkinliği
-- herkes, bekleyen etkinliği yalnızca sahibi (organizatör) ve admin görür;
-- görünmeyen ya da olmayan kimlik boş sonuç döner. Devre dışı bırakılmış
-- kaynaklar sources RLS'i yüzünden listeye girmez.
create function public.event_detail(p_event_id uuid)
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
  sources          jsonb
)
language sql
stable
security invoker
set search_path = public, extensions
as $$
  select
    e.id, e.title, e.description, e.starts_at, e.ends_at, e.category::text,
    e.price_min, e.price_max, e.price_status, e.price_source_url, e.image_url, e.ticket_url,
    v.id, v.name, v.address,
    st_y(v.location::geometry), st_x(v.location::geometry),
    null::double precision,
    (select count(*) from public.event_sources es where es.event_id = e.id),
    e.requires_registration,
    coalesce((
      select jsonb_agg(jsonb_build_object('name', x.name, 'url', x.url) order by x.name, x.url)
        from (select distinct s.name, es.url
                from public.event_sources es
                join public.sources s on s.id = es.source_id
               where es.event_id = e.id) x
    ), '[]'::jsonb)
  from public.events e
  join public.venues v on v.id = e.venue_id
  where e.id = p_event_id
    and v.location is not null;
$$;

grant execute on function public.event_detail(uuid) to anon, authenticated, service_role;
