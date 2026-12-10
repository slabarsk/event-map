"""Mapbox ile konum, İzmir ile sınırlı.

Mekân adları önce Search Box API'de POI olarak aranır: Geocoding v6 POI (mekân)
döndürmez, mekân adında geçen sokak ya da semte düşer (eval: %13 isabet). POI
bulunamazsa adres için Geocoding v6 kullanılır.
"""
from __future__ import annotations

import unicodedata
from dataclasses import dataclass

import httpx
from tenacity import retry, stop_after_attempt, wait_exponential

from ..config import env

IZMIR_BBOX = "26.2,37.8,27.9,39.1"  # minLng,minLat,maxLng,maxLat
IZMIR_CENTER = "27.1428,38.4237"  # lng,lat


@dataclass
class GeoPoint:
    lat: float
    lng: float
    label: str


@retry(stop=stop_after_attempt(3), wait=wait_exponential(multiplier=1, min=1, max=8), reraise=True)
def geocode(query: str) -> GeoPoint | None:
    q = query if "izmir" in _fold(query) else f"{query}, İzmir"
    res = httpx.get(
        "https://api.mapbox.com/search/geocode/v6/forward",
        params={
            "q": q, "country": "tr", "bbox": IZMIR_BBOX, "proximity": IZMIR_CENTER,
            "language": "tr", "limit": 1, "access_token": env("MAPBOX_SECRET_TOKEN", required=True),
        },
        timeout=20,
    )
    if res.status_code == 429 or res.status_code >= 500:
        res.raise_for_status()  # tenacity yeniden dener
    if res.status_code != 200:
        return None
    features = res.json().get("features") or []
    if not features:
        return None
    lng, lat = features[0]["geometry"]["coordinates"]
    props = features[0].get("properties", {})
    return GeoPoint(lat=lat, lng=lng, label=props.get("full_address") or props.get("name") or q)


def _fold(text: str) -> str:
    return "".join(c for c in unicodedata.normalize("NFKD", text) if not unicodedata.combining(c)).lower()


@retry(stop=stop_after_attempt(3), wait=wait_exponential(multiplier=1, min=1, max=8), reraise=True)
def search_poi(query: str) -> GeoPoint | None:
    """Search Box API forward, yalnızca POI. Bulunamazsa None."""
    res = httpx.get(
        "https://api.mapbox.com/search/searchbox/v1/forward",
        params={
            "q": query, "types": "poi", "country": "tr", "bbox": IZMIR_BBOX, "proximity": IZMIR_CENTER,
            "language": "tr", "limit": 1, "access_token": env("MAPBOX_SECRET_TOKEN", required=True),
        },
        timeout=20,
    )
    if res.status_code == 429 or res.status_code >= 500:
        res.raise_for_status()
    if res.status_code != 200:
        return None
    features = res.json().get("features") or []
    if not features:
        return None
    lng, lat = features[0]["geometry"]["coordinates"]
    props = features[0].get("properties", {})
    name = props.get("name") or query
    address = props.get("full_address") or props.get("place_formatted")
    return GeoPoint(lat=lat, lng=lng, label=f"{name}, {address}" if address else name)


def geocode_venue(name: str, address: str | None) -> GeoPoint | None:
    """Mekân konumu: önce POI (ad + adres), sonra adres/ad için Geocoding v6."""
    query = f"{name}, {address}" if address else name
    point = search_poi(query)
    if point is None and address:
        point = search_poi(name)
    if point is None:
        point = geocode(query)
    if point is None and address:
        point = geocode(address)
    return point
