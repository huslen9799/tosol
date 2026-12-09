"""Grounded, Mongolian-language property search for the in-app advisor."""
import re
from decimal import Decimal

from rest_framework.exceptions import ValidationError

from .models import District


DISTRICT_ALIASES = {
    "Баянзүрх": ("бзд", "bzd", "bayanzurkh", "bayanzurh", "baynzurkh", "bayanzurkh district"),
    "Хан-Уул": ("худ", "hud", "хан уул", "khan uul", "khanuul", "khan-uul", "hanuul", "han uul"),
    "Сүхбаатар": ("сбд", "sbd", "sukhbaatar", "sukhbaatar district", "suhbaatar", "suhbaatar"),
    "Баянгол": ("бгд", "bgd", "bayangol", "bayangol district", "bayn gol"),
    "Чингэлтэй": ("чд", "chd", "chingeltei", "chingeltei district", "chingeltei"),
    "Сонгинохайрхан": (
        "схд", "shd", "songino khairkhan", "songinokhairkhan", "songinohairhan", "songino khairhan", "songinkhairkhan",
    ),
    "Налайх": ("нал дүүрэг", "нал", "nd", "nld", "nalaikh", "nalaih", "nalai"),
    "Багануур": ("бн", "бнд", "bn", "bnd", "bgn", "baganuur", "baganur"),
    "Багахангай": ("бхд", "bhd", "bagakhangai", "bagahangai"),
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


def _number_value(raw):
    value = re.sub(r"\s", "", raw)
    for separator in (",", "."):
        chunks = value.split(separator)
        if len(chunks) > 1 and all(len(chunk) == 3 for chunk in chunks[1:]):
            value = "".join(chunks)
            break
    else:
        value = value.replace(",", ".")
    try:
        number = Decimal(value)
        return number if number.is_finite() and number > 0 else None
    except Exception:
        return None


def _price_constraint(text):
    match = re.search(
        r"(\d[\d,.\s]*)\s*(тэрбум|тэрб|terbum|сая|say|million|mln|мянга|мян|myanga|billion|bn|mn|[mbk])\b",
        text,
        re.I,
    )
    has_price_label = re.search(
        r"(?:үнэ|үнийн|доод|хамгийн бага|minimum|min|price|une)", text, re.I
    ) is not None
    if match:
        amount = _number_value(match.group(1))
        if amount is None:
            return None
        unit = match.group(2).lower()
        if unit.startswith(("тэр", "ter", "billion", "bn")) or unit == "b":
            amount *= Decimal(1_000_000_000)
        elif unit in ("сая", "say", "million", "mln", "mn", "m"):
            amount *= Decimal(1_000_000)
        else:
            amount *= Decimal(1_000)
    else:
        raw_match = re.search(
            r"(?:доод\s*үнэ|хамгийн\s*(?:бага|доод)\s*үнэ|үнийн\s*доод|үнэ|үнийн|price|une)\s*[:=]?\s*(\d[\d,.\s]*\d|\d)",
            text,
            re.I,
        )
        if not raw_match:
            return None
        amount = _number_value(raw_match.group(1))
        if amount is None:
            return None

    max_markers = ("хүртэл", "доош", "дотор", "hurtel", "doosh", "under", "below", "max")
    min_markers = ("дээш", "аас дээш", "ээс дээш", "deesh", "aas deesh", "from", "over", "min")
    if any(marker in text for marker in max_markers):
        key = "max_price"
    elif has_price_label or any(marker in text for marker in min_markers):
        key = "min_price"
    else:
        key = "max_price"
    return key, amount


def _mentions(text, terms):
    for term in terms:
        if re.fullmatch(r"[a-z ]+", term):
            phrase = r"\s+".join(re.escape(part) for part in term.split())
            pattern = r"(?<![a-z])" + phrase + r"(?![a-z])"
            if re.search(pattern, text, re.I):
                return True
        elif term in text:
            return True
    return False


def _listing_intent(text):
    rental = _mentions(text, (
        "түрээс", "түрээсл", "түрээслүүл", "сараар", "turees", "tureesleh",
        "tureesluul", "tureesnii", "rent", "rental", "renting", "lease",
    ))
    sale = _mentions(text, (
        "зарах", "зарна", "худалдах", "худалдаж авах", "худалдан авах", "авна", "авах",
        "zarah", "zarna", "hudaldah", "hudaldaj avah", "hudaldan avah",
        "avna", "avah", "buy", "buying", "sale", "sell", "purchase",
    ))
    if rental:
        explicit_sale = _mentions(text, (
            "зарах", "зарна", "худалдах", "худалдан авах", "zarah", "zarna",
            "hudaldah", "sale", "sell",
        ))
        if explicit_sale:
            return "ambiguous"
        return "rent"
    if sale:
        return "sale"
    return None


def advise_about_properties(message, view):
    if not isinstance(message, str) or not message.strip():
        raise ValidationError({"message": "Байрны хүсэлтээ бичнэ үү."})
    if len(message) > 1000:
        raise ValidationError({"message": "Хүсэлт 1000 тэмдэгтээс бага байна."})

    text = message.strip().lower()
    filters = {}
    listing_intent = _listing_intent(text)
    if listing_intent in ("sale", "rent"):
        filters["listing_type"] = listing_intent

    price_constraint = _price_constraint(text)
    if price_constraint is not None:
        price_key, price_value = price_constraint
        filters[price_key] = price_value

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

    if listing_intent == "ambiguous":
        return {
            "answer": "Худалдах байр хайж байна уу, түрээсийн байр уу? Нэгийг нь тодруулж бичээрэй.",
            "filters": {},
            "results": [],
            "count": 0,
        }

    if listing_intent is None:
        location = f" {', '.join(matched_districts)} дүүргийн" if matched_districts else ""
        return {
            "answer": f"{location} байр хайхдаа худалдах уу, түрээслэх үү гэдгээ тодруулна уу. Жишээ: “ХУД-д 2 өрөө зарна” эсвэл “БЗД-д 2 өрөө түрээслүүлнэ.”",
            "filters": {key: str(value) for key, value in filters.items()},
            "results": [],
            "count": 0,
        }

    if len(filters) == 1:
        return {
            "answer": "Нарийвчлан хайхын тулд дүүрэг, төсөв, өрөөний тоо эсвэл талбайгаа нэмнэ үү. Жишээ: “ХУД-д 2 өрөө зарна, үнэ 170,000,000-аас дээш.”",
            "filters": {key: str(value) for key, value in filters.items()},
            "results": [],
            "count": 0,
        }

    query_filters = {
        key: value for key, value in filters.items()
        if key not in ("max_price", "min_price", "min_area", "districts")
    }
    queryset = view.get_queryset().filter(**query_filters)
    if matched_districts:
        queryset = queryset.filter(district__in=matched_districts)
    if filters.get("min_price") is not None:
        queryset = queryset.filter(price__gte=filters["min_price"])
    if filters.get("max_price") is not None:
        queryset = queryset.filter(price__lte=filters["max_price"])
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
    if filters.get("min_price") is not None:
        summary.append(f"{filters['min_price']:,.0f}₮-с дээш")
    if filters.get("max_price") is not None:
        summary.append(f"{filters['max_price']:,.0f}₮ хүртэл")
    if filters["listing_type"] == "rent":
        summary.append("түрээс")
    answer = (
        f"{' · '.join(summary)} нөхцөлөөр {count} зар олдлоо. Үр дүнг үнэ өсөхөөр эрэмбэллээ."
        if count
        else "Эдгээр нөхцөлд тохирох зар одоогоор алга. Төсөв, дүүрэг эсвэл өрөөний тоогоо өөрчлөөд дахин хайгаарай."
    )
    return {
        "answer": answer,
        "filters": {
            key: [str(item) for item in value] if isinstance(value, list) else str(value)
            for key, value in filters.items()
        },
        "results": view.get_serializer(results, many=True).data,
        "count": count,
    }
