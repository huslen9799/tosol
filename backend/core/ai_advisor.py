"""Grounded, Mongolian-language property search for the in-app advisor."""
import re
from decimal import Decimal

from rest_framework.exceptions import ValidationError

from .models import District


DISTRICT_ALIASES = {
    "Баянзүрх": ("бзд", "bayanzurkh", "bayanzurh", "baynzurkh", "bzd"),
    "Хан-Уул": ("худ", "хан уул", "khan uul", "khanuul", "khan-uul", "hanuul", "hud"),
    "Сүхбаатар": ("сбд", "sukhbaatar", "sukhbaatar district", "suhbaatar", "sbd"),
    "Баянгол": ("бгд", "bayangol", "bayangol district", "bgd"),
    "Чингэлтэй": ("чд", "chingeltei", "chingeltei district", "chingeltei", "chd"),
    "Сонгинохайрхан": (
        "схд", "сонгино хайрхан", "songino khairkhan", "songinokhairkhan", "songinohairhan", "shd",
    ),
    "Налайх": ("нал дүүрэг", "nalaikh", "nalaih", "nalai", "nd"),
    "Багануур": ("бн дүүрэг", "baganuur", "bgn", "bn"),
    "Багахангай": ("бхд", "bagakhangai", "bagahangai", "bhd"),
}


def _normalize_name(value):
    return re.sub(r"[\W_]", "", value.casefold(), flags=re.UNICODE)


def _district_name_matches(text, name):
    normalized_name = _normalize_name(name)
    if len(normalized_name) <= 3:
        return re.search(
            rf"(?<!\w){re.escape(name)}(?!\w)", text, flags=re.IGNORECASE
        ) is not None
    return normalized_name in _normalize_name(text)


def _budget(text):
    match = re.search(
        r"(\d[\d,.\s]*)\s*(тэрбум|тэрб|terbum|тэрб|сая|say|million|mln|мянга|мян|myanga|billion|bn|mn|[mbk])\b",
        text,
        re.I,
    )
    if not match:
        return None
    raw_amount = match.group(1).replace(" ", "")
    if "," in raw_amount and len(raw_amount.rsplit(",", 1)[1]) == 3:
        raw_amount = raw_amount.replace(",", "")
    else:
        raw_amount = raw_amount.replace(",", ".")
    amount = Decimal(raw_amount)
    unit = match.group(2).lower()
    if unit.startswith(("тэр", "ter", "billion", "bn")) or unit == "b":
        multiplier = Decimal(1_000_000_000)
    elif unit in ("сая", "say", "million", "mln", "mn", "m"):
        multiplier = Decimal(1_000_000)
    else:
        multiplier = Decimal(1_000)
    return amount * multiplier


def advise_about_properties(message, view):
    if not isinstance(message, str) or not message.strip():
        raise ValidationError({"message": "Байрны хүсэлтээ бичнэ үү."})
    if len(message) > 1000:
        raise ValidationError({"message": "Хүсэлт 1000 тэмдэгтээс бага байна."})

    text = message.strip().lower()
    filters = {}
    if any(word in text for word in (
        "түрээс", "түрээсл", "сар бүр", "сараар", "turees", "tureesleh",
        "tureesnii", "rent", "rental", "lease",
    )):
        filters["listing_type"] = "rent"
    else:
        filters["listing_type"] = "sale"

    budget = _budget(text)
    if budget is not None:
        filters["max_price"] = budget

    room = re.search(
        r"(\d+)\s*(?:өрөөтэй|өрөө|oroo|oruu|uru|ur(?![A-Za-z])|room|rooms|rm|br|r(?![A-Za-z])|bed(?:room)?s?)",
        text,
        re.I,
    )
    if room:
        filters["rooms"] = int(room.group(1))

    area = re.search(
        r"(\d+(?:[.,]\d+)?)\s*(?:м2|м²|кв\.?м|квадрат|sqm|sq\.?m|m2|m²|kv)",
        text,
        re.I,
    )
    if area:
        filters["min_area"] = Decimal(area.group(1).replace(",", "."))

    # Listing rows may have district names even when the discovery District
    # table has not been seeded. Recognize canonical UB districts independently.
    district_names = set(DISTRICT_ALIASES)
    district_names.update(District.objects.values_list("name", flat=True))
    matched_districts = []
    for district_name in sorted(district_names, key=len, reverse=True):
        aliases = DISTRICT_ALIASES.get(district_name, ())
        if any(_district_name_matches(text, name) for name in (district_name, *aliases)):
            matched_districts.append(district_name)
    if matched_districts:
        filters["districts"] = matched_districts

    property_types = {
        "house": ("хаус", "хашаа байшин", "байшин", "house", "hashaa", "baishin"),
        "office": ("оффис", "ажлын байр", "office", "offis"),
        "land": ("газар", "эзэмших газар", "land", "gazar"),
    }
    for property_type, words in property_types.items():
        if any(word in text for word in words):
            filters["property_type"] = property_type
            break

    if len(filters) == 1:
        return {
            "answer": "Танд тохирох заруудыг нарийвчлан хайхын тулд дүүрэг, төсөв, өрөөний тоо эсвэл талбайгаа хэлээрэй. Жишээ: “Хан-Уулд 2 өрөө, 200 сая хүртэл байр авна.”",
            "filters": {},
            "results": [],
            "count": 0,
        }

    query_filters = {
        key: value for key, value in filters.items()
        if key not in ("max_price", "min_area", "districts")
    }
    queryset = view.get_queryset().filter(**query_filters)
    if matched_districts:
        queryset = queryset.filter(district__in=matched_districts)
    if budget is not None:
        queryset = queryset.filter(price__lte=budget)
    if filters.get("min_area") is not None:
        queryset = queryset.filter(area__gte=filters["min_area"])
    queryset = queryset.order_by("price", "-created_at")
    count = queryset.count()
    results = list(queryset[:8])
    summary = []
    if matched_districts:
        summary.append(", ".join(matched_districts))
    if filters.get("rooms"):
        summary.append(f"{filters['rooms']} өрөө")
    if budget is not None:
        summary.append(f"{budget:,.0f}₮ хүртэл")
    if filters["listing_type"] == "rent":
        summary.append("түрээс")
    answer = (
        f"{' · '.join(summary)} нөхцөлөөр {count} зар олдлоо. Үр дүнг үнэ өсөхөөр эрэмбэллээ."
        if count
        else "Эдгээр нөхцөлд тохирох зар одоогоор алга. Төсөв, дүүрэг эсвэл өрөөний тоогоо өөрчлөөд дахин хайгаарай."
    )
    return {
        "answer": answer,
        "filters": {key: str(value) for key, value in filters.items()},
        "results": view.get_serializer(results, many=True).data,
        "count": count,
    }
