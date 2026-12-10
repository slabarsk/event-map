"""İzmir Büyükşehir Kültürsanat: React uygulaması, liste JS ile çizilir.

Ana sayfadaki "Tüm Etkinlikler" ızgarası güncel etkinliklerin tamamını sayfalamadan
gösterir. Öne çıkanlar kaydırıcısındaki seans linkleri aynı etkinliklerin tek
seanslarıdır; ızgaradaki etkinlik sayfası tüm seansları içerdiği için alınmaz.
"""
from .base import DynamicListingAdapter


class KultursanatAdapter(DynamicListingAdapter):
    slug = "kultursanat"
    allowed_hosts = frozenset({"kultursanat.izmir.bel.tr"})
    listing_urls = ["https://kultursanat.izmir.bel.tr/"]
    link_pattern = r"^https://kultursanat\.izmir\.bel\.tr/event/(?!session/)[^/]+/[0-9a-f-]{36}$"
    # Sınıf adları CSS modülünden gelir (_eventGrid_<hash>_<n>); önek kararlıdır.
    link_selector = '[class*="_eventGrid_"] a[href*="/event/"]'
    ready_selector = '[class*="_eventGrid_"] a[href*="/event/"]'
    # Detay da JS ile dolar; beklemeden Firecrawl yalnızca boş kabuğu döndürür.
    detail_wait_ms = 4000
    hint = {"only_city": "İzmir"}
