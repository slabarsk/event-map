"""Devlet Tiyatroları, İzmir bölgesi: bölge sayfasındaki oyun ızgarası JS ile çizilir.

robots.txt yalnızca /api/ yolunu yasaklar; site API'si çağrılmaz, herkese açık sayfalar
okunur. Oyun sayfasındaki takvim seansları ve sahneyi gösterir. Turne seansları başka
şehirlerde olabileceği için yalnızca İzmir seansları çıkarılır.
"""
from .base import DynamicListingAdapter


class DevtiyatroAdapter(DynamicListingAdapter):
    slug = "devtiyatro"
    allowed_hosts = frozenset({"devtiyatro.gov.tr"})
    listing_urls = ["https://devtiyatro.gov.tr/bolgeler/izmir-devlet-tiyatrosu"]
    link_pattern = r"^https://devtiyatro\.gov\.tr/tr/oyunlar/[^/]+$"
    link_selector = 'main section .grid a[href*="/oyunlar/"]'
    ready_selector = 'main section .grid a[href*="/oyunlar/"]'
    # Detay da JS ile dolar; beklemeden Firecrawl yalnızca boş kabuğu döndürür.
    detail_wait_ms = 4000
    hint = {"only_city": "İzmir"}
