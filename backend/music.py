import re
import unicodedata


_FEATURED_RE = re.compile(r"\b(?:featuring|feat\.?|ft\.?)\s*", re.IGNORECASE)
_ARTIST_SEPARATOR_RE = re.compile(r"\s*(?:,|&)\s*|\s+[xX]\s+")
_KNOWN_DUOS = (
    "Simon & Garfunkel",
    "Hall & Oates",
    "Daryl Hall & John Oates",
    "Earth, Wind & Fire",
    "Mumford & Sons",
    "Brooks & Dunn",
    "Crosby, Stills & Nash",
    "Crosby, Stills, Nash & Young",
    "Florence & the Machine",
    "Dan + Shay",
)


def normalize_artist(value: str) -> str:
    normalized = unicodedata.normalize("NFKD", value or "")
    return "".join(
        char.lower()
        for char in normalized
        if char.isalnum() and not unicodedata.combining(char)
    )


def split_artist_credit(credit: str | None) -> tuple[str, list[str]]:
    text = (credit or "").strip()
    protected: dict[str, str] = {}
    for index, band in enumerate(_KNOWN_DUOS):
        token = f"__KNOWN_BAND_{index}__"
        replaced, count = re.subn(re.escape(band), token, text, flags=re.IGNORECASE)
        if count:
            text = replaced
            protected[token] = band

    featured_match = _FEATURED_RE.search(text)
    if featured_match:
        primary_text = text[: featured_match.start()]
        featured_text = text[featured_match.end() :]
        featured = _ARTIST_SEPARATOR_RE.split(featured_text)
    else:
        artists = _ARTIST_SEPARATOR_RE.split(text)
        primary_text = artists[0]
        featured = artists[1:]

    primary = primary_text.strip()
    for token, band in protected.items():
        primary = primary.replace(token, band)
        featured = [artist.replace(token, band) for artist in featured]

    unique_features = []
    seen = {normalize_artist(primary)}
    for artist in featured:
        name = artist.strip()
        key = normalize_artist(name)
        if name and key not in seen:
            seen.add(key)
            unique_features.append(name)
    return primary or "Unknown Artist", unique_features


def artist_credit_display(primary: str, featured: list[str]) -> str:
    return f"{primary} ft. {', '.join(featured)}" if featured else primary


def music_dedupe_key(
    primary_artist: str,
    title: str,
    duration_sec: float | int | None,
    file_size: int | None,
) -> tuple[str, str, str]:
    duration = float(duration_sec or 0)
    identity = f"duration:{round(duration)}" if duration > 0 else f"size:{file_size or 0}"
    return normalize_artist(primary_artist), normalize_artist(title), identity
