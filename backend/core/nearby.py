"""Байрны ойр байрлах нийтийн газруудыг OpenStreetMap-оос хайх.

Байрны latitude/longitude-гоор сургууль, цэцэрлэг, эмийн сан, автобусны
буудал, дэлгүүр/худалдааны төвийг Overpass API-аас хайж, зайг туулайгаар
тооцно. Үр дүнг Django cache-д түр хадгалж давтан хүсэлтээс сэргийлнэ.
"""
import logging
import math
import threading
from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta

import requests
from django.core.cache import cache
from django.db import close_old_connections
from django.utils import timezone

logger = logging.getLogger(__name__)

# Нийтийн Overpass mirror-үүд. Нэг нь унасан/хязгаарлагдсан ч бусдаар
# оролдох боломжтой. Дараалал: хамгийн найдвартай нь эхэнд.
OVERPASS_URLS = [
    "https://overpass-api.de/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]
CACHE_TTL = 60 * 60 * 24 * 7
SNAPSHOT_MAX_AGE = timedelta(days=7)
DEFAULT_RADIUS = 1500  # метр
PER_CATEGORY = 3
OVERPASS_TIMEOUT = 10
REQUESTS_TIMEOUT = 6
_REFRESH_POOL = ThreadPoolExecutor(max_workers=4, thread_name_prefix="nearby")
_REFRESH_LOCK = threading.Lock()
_REFRESHING = set()


class NearbyUnavailable(Exception):
    """Overpass API болон сүлжээний алдааг илэрхийлэх."""


# Ангилал: key -> (харуулах нэр, Overpass-ийн шүүлтүүр).
CATEGORIES = {
    "school": ("Сургууль", 'nwr["amenity"="school"]'),
    "kindergarten": ("Цэцэрлэг", 'nwr["amenity"="kindergarten"]'),
    "pharmacy": ("Эмийн сан", 'nwr["amenity"="pharmacy"]'),
    "bus_stop": ("Автобусны буудал", 'nwr["highway"="bus_stop"]'),
    "shop": (
        "Дэлгүүр / худалдааны төв",
        'nwr["shop"~"^(supermarket|mall|convenience|department_store)$"]',
    ),
}

_SHOP_TYPES = {"supermarket", "mall", "convenience", "department_store"}


def haversine(lat1, lon1, lat2, lon2):
    """Хоёр координатын хоорондох зай метрээр."""
    radius = 6371000.0
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    d_phi = math.radians(lat2 - lat1)
    d_lambda = math.radians(lon2 - lon1)
    a = (
        math.sin(d_phi / 2) ** 2
        + math.cos(phi1) * math.cos(phi2) * math.sin(d_lambda / 2) ** 2
    )
    return 2 * radius * math.asin(math.sqrt(a))


def _classify(tags):
    amenity = tags.get("amenity")
    if amenity == "school":
        return "school"
    if amenity == "kindergarten":
        return "kindergarten"
    if amenity == "pharmacy":
        return "pharmacy"
    if tags.get("highway") == "bus_stop":
        return "bus_stop"
    if tags.get("shop") in _SHOP_TYPES:
        return "shop"
    return None


def _place_name(tags, category):
    for key in ("name:mn", "name", "name:en"):
        value = tags.get(key)
        if value:
            return value
    return CATEGORIES[category][0]


def _element_point(element):
    if "lat" in element and "lon" in element:
        return element["lat"], element["lon"]
    center = element.get("center") or {}
    if "lat" in center and "lon" in center:
        return center["lat"], center["lon"]
    return None


def _build_query(latitude, longitude, radius):
    parts = []
    for _label, node_filter in CATEGORIES.values():
        parts.append(f"{node_filter}(around:{radius},{latitude},{longitude});")
    return "[out:json][timeout:%d];(" % OVERPASS_TIMEOUT + "".join(parts) + ");out center;"


def _fetch(latitude, longitude, radius):
    query = _build_query(latitude, longitude, radius)
    errors = []
    for url in OVERPASS_URLS:
        try:
            response = requests.get(
                url,
                params={"data": query},
                timeout=REQUESTS_TIMEOUT,
                headers={"User-Agent": "UgeuBairApp/1.0 (nearby lookup)"},
            )
            response.raise_for_status()
            payload = response.json()
            elements = payload.get("elements", [])
            logger.info("Nearby Overpass ok via %s (%d elements)", url, len(elements))
            return elements
        except Exception as error:  # сүлжээ, timeout, буруу JSON
            errors.append(f"{url}: {error}")
            logger.warning("Nearby Overpass failed via %s: %s", url, error)
    raise NearbyUnavailable("; ".join(errors))


def _group_elements(latitude, longitude, elements, radius, per_category):
    grouped = {key: [] for key in CATEGORIES}
    for element in elements:
        category = _classify(element.get("tags") or {})
        point = _element_point(element)
        if category is None or point is None:
            continue
        lat, lon = point
        grouped[category].append({
            "name": _place_name(element.get("tags") or {}, category),
            "distance": int(round(haversine(latitude, longitude, lat, lon))),
            "latitude": lat,
            "longitude": lon,
        })
    return {
        "latitude": latitude,
        "longitude": longitude,
        "radius": radius,
        "categories": [
            {
                "key": key,
                "label": label,
                "places": sorted(grouped[key], key=lambda item: item["distance"])[
                    :per_category
                ],
            }
            for key, (label, _query) in CATEGORIES.items()
        ],
    }


def _refresh_snapshot(cache_key, property_id, latitude, longitude, radius, per_category):
    with _REFRESH_LOCK:
        if cache_key in _REFRESHING:
            return
        _REFRESHING.add(cache_key)

    def refresh():
        failure_key = f"{cache_key}:failure"
        close_old_connections()
        try:
            result = _group_elements(
                latitude,
                longitude,
                _fetch(latitude, longitude, radius),
                radius,
                per_category,
            )
            from .models import NearbySnapshot

            NearbySnapshot.objects.update_or_create(
                property_id=property_id,
                defaults={"latitude": latitude, "longitude": longitude, "result": result},
            )
            cache.delete(failure_key)
            cache.set(cache_key, result, CACHE_TTL)
        except Exception as error:
            cache.set(failure_key, True, 60)
            logger.warning(
                "Nearby background refresh failed for property %s: %s",
                property_id,
                error,
            )
        finally:
            close_old_connections()
            with _REFRESH_LOCK:
                _REFRESHING.discard(cache_key)

    _REFRESH_POOL.submit(refresh)


def nearby_amenities(
    latitude,
    longitude,
    radius=DEFAULT_RADIUS,
    per_category=PER_CATEGORY,
    property_id=None,
    asynchronous=False,
    retry=False,
):
    """Nearest amenities; persisted snapshots are served while revalidating."""
    cache_key = f"nearby:{round(latitude, 5)}:{round(longitude, 5)}:{radius}:{per_category}"
    cached = cache.get(cache_key)
    if cached is not None:
        if property_id is not None:
            from .models import NearbySnapshot

            snapshot = NearbySnapshot.objects.filter(property_id=property_id).first()
            same_location = snapshot and (
                round(snapshot.latitude, 5) == round(latitude, 5)
                and round(snapshot.longitude, 5) == round(longitude, 5)
            )
            if not same_location:
                NearbySnapshot.objects.update_or_create(
                    property_id=property_id,
                    defaults={
                        "latitude": latitude,
                        "longitude": longitude,
                        "result": cached,
                    },
                )
        return cached

    if property_id is not None:
        from .models import NearbySnapshot

        snapshot = NearbySnapshot.objects.filter(property_id=property_id).first()
        same_location = snapshot and (
            round(snapshot.latitude, 5) == round(latitude, 5)
            and round(snapshot.longitude, 5) == round(longitude, 5)
        )
        if same_location:
            result = dict(snapshot.result)
            fresh = snapshot.updated_at >= timezone.now() - SNAPSHOT_MAX_AGE
            result["stale"] = not fresh
            cache.set(cache_key, result, CACHE_TTL if fresh else 60)
            if not fresh:
                _refresh_snapshot(
                    cache_key, property_id, latitude, longitude, radius, per_category
                )
            return result

        if asynchronous:
            failure_key = f"{cache_key}:failure"
            if retry:
                cache.delete(failure_key)
            elif cache.get(failure_key):
                return {
                    "available": False,
                    "reason": "unavailable",
                    "latitude": latitude,
                    "longitude": longitude,
                    "radius": radius,
                    "categories": [],
                }
            _refresh_snapshot(
                cache_key, property_id, latitude, longitude, radius, per_category
            )
            return {
                "available": False,
                "reason": "loading",
                "latitude": latitude,
                "longitude": longitude,
                "radius": radius,
                "categories": [],
            }

    result = _group_elements(
        latitude,
        longitude,
        _fetch(latitude, longitude, radius),
        radius,
        per_category,
    )
    cache.set(cache_key, result, CACHE_TTL)
    if property_id is not None:
        from .models import NearbySnapshot

        NearbySnapshot.objects.update_or_create(
            property_id=property_id,
            defaults={"latitude": latitude, "longitude": longitude, "result": result},
        )
    return result
