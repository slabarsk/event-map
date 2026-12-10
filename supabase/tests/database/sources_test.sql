-- Migration + seed birlikte yedi adapter'ı açar, desteklenmeyen adayları kapalı tutar.
begin;
create extension if not exists pgtap with schema extensions;
select plan(3);

select is((select count(*)::int from public.sources
  where enabled and slug in ('aassm', 'biletinial', 'bornova', 'karsiyaka', 'izmirkultur', 'kultursanat', 'devtiyatro')), 7,
  'yedi desteklenen kaynak migration ve seed sonrası açık');
select is((select count(*)::int from public.sources
  where enabled and type = 'playwright' and slug in ('biletinial', 'bornova', 'kultursanat', 'devtiyatro')), 4,
  'JS kaynakları Playwright olarak işaretli');
select is((select count(*)::int from public.sources
  where enabled and slug = 'passo'), 0,
  'erişimi engelleyen passo açılmaz');

select * from finish();
rollback;
