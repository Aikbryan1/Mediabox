import hashlib
import io
import os
import re
import threading
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

from PIL import Image, ImageOps, UnidentifiedImageError

from database import get_db

ARTWORK_DIR = Path(__file__).parent / "cache" / "artwork"
ARTWORK_DIR.mkdir(parents=True, exist_ok=True)
MAX_IMAGE_BYTES = 15 * 1024 * 1024
_ALLOWED_HOSTS = {"image.tmdb.org"}
_IMAGE_LOCK = threading.Lock()


def _is_allowed_url(url: str) -> bool:
    parsed = urllib.parse.urlparse(url)
    host = (parsed.hostname or "").lower()
    return parsed.scheme == "https" and (
        host in _ALLOWED_HOSTS or host == "myanimelist.net" or host.endswith(".myanimelist.net")
    )


def _sized_url(url: str, kind: str) -> str:
    parsed = urllib.parse.urlparse(url)
    if parsed.hostname == "image.tmdb.org":
        size = "w780" if kind == "backdrop" else "w342"
        path = re.sub(r"^/t/p/[^/]+/", f"/t/p/{size}/", parsed.path)
        return urllib.parse.urlunparse(parsed._replace(path=path))
    return url


def _write_image(contents: bytes, filename_key: str, kind: str) -> tuple[str, str]:
    if not contents or len(contents) > MAX_IMAGE_BYTES:
        raise ValueError("Artwork is empty or exceeds 15 MB")

    max_width = 780 if kind == "backdrop" else 400
    try:
        with Image.open(io.BytesIO(contents)) as source:
            source.load()
            image = ImageOps.exif_transpose(source)
            image.thumbnail((max_width, 2400), Image.Resampling.LANCZOS)
            image = image.convert("RGB")
    except (UnidentifiedImageError, OSError, Image.DecompressionBombError) as exc:
        raise ValueError("Downloaded artwork is not a valid image") from exc

    digest = hashlib.sha256(f"{kind}:{filename_key}".encode("utf-8")).hexdigest()
    filename = f"{digest}.jpg"
    destination = ARTWORK_DIR / filename
    if not destination.exists():
        temporary = ARTWORK_DIR / f"{filename}.{threading.get_ident()}.tmp"
        try:
            image.save(temporary, format="JPEG", quality=88, optimize=True)
            with _IMAGE_LOCK:
                if destination.exists():
                    temporary.unlink(missing_ok=True)
                else:
                    os.replace(temporary, destination)
        finally:
            temporary.unlink(missing_ok=True)
    return str(destination), f"/artwork/{filename}"


def cache_artwork_bytes(
    contents: bytes, cache_key: str, kind: str = "poster"
) -> tuple[str, str]:
    return _write_image(contents, cache_key, kind)


def cache_artwork_url(url: str, kind: str = "poster") -> tuple[str, str]:
    if url.startswith("/artwork/"):
        filename = Path(url.removeprefix("/artwork/")).name
        path = ARTWORK_DIR / filename
        if path.is_file():
            return str(path), f"/artwork/{filename}"
        raise ValueError("Local artwork cache file does not exist")

    sized_url = _sized_url(url, kind)
    if not _is_allowed_url(sized_url):
        raise ValueError("Artwork URL host is not allowed")

    request = urllib.request.Request(
        sized_url, headers={"User-Agent": "Mediabox/2.0"}
    )
    with urllib.request.urlopen(request, timeout=20) as response:
        final_url = response.geturl()
        if not _is_allowed_url(final_url):
            raise ValueError("Artwork redirect host is not allowed")
        contents = response.read(MAX_IMAGE_BYTES + 1)
    if len(contents) > MAX_IMAGE_BYTES:
        raise ValueError("Artwork exceeds 15 MB")
    return _write_image(contents, sized_url, kind)


def cache_local_artwork(path: str | Path, kind: str = "poster") -> tuple[str, str]:
    source = Path(path)
    if not source.is_file():
        raise ValueError("Artwork source file does not exist")
    if source.stat().st_size > MAX_IMAGE_BYTES:
        raise ValueError("Artwork exceeds 15 MB")
    cache_key = f"{source.resolve()}:{source.stat().st_mtime_ns}:{source.stat().st_size}"
    return _write_image(source.read_bytes(), cache_key, kind)


def cache_database_artwork() -> dict[str, int]:
    ARTWORK_DIR.mkdir(parents=True, exist_ok=True)
    result = {"cached": 0, "failed": 0}
    with get_db() as conn:
        rows = conn.execute(
            """SELECT id, poster_url, backdrop_url, cover_path, backdrop_path,
                      anime_poster_path, anime_backdrop_path, poster_version
               FROM media_items
               WHERE poster_url LIKE 'http://%' OR poster_url LIKE 'https://%'
                  OR backdrop_url LIKE 'http://%' OR backdrop_url LIKE 'https://%'
                  OR cover_path IS NOT NULL OR backdrop_path IS NOT NULL"""
        ).fetchall()
        for row in rows:
            updates = {}
            for kind, url_key, path_key, anime_key in (
                ("poster", "poster_url", "cover_path", "anime_poster_path"),
                ("backdrop", "backdrop_url", "backdrop_path", "anime_backdrop_path"),
            ):
                url = row[url_key]
                local_path = row[path_key]
                anime_path = row[anime_key]
                try:
                    if url and url.startswith(("http://", "https://")):
                        cache_path, local_url = cache_artwork_url(url, kind)
                        updates[path_key] = cache_path
                        updates[url_key] = local_url
                        if anime_path:
                            updates[anime_key] = cache_path
                    elif url and url.startswith("/artwork/"):
                        cache_path, local_url = cache_artwork_url(url, kind)
                        updates[path_key] = cache_path
                        updates[url_key] = local_url
                    elif local_path and Path(local_path).is_file():
                        cache_path, local_url = cache_local_artwork(local_path, kind)
                        updates[path_key] = cache_path
                        updates[url_key] = local_url
                        if anime_path:
                            updates[anime_key] = cache_path
                    if updates.get(url_key) != url and updates.get(url_key):
                        result["cached"] += 1
                except (OSError, ValueError, urllib.error.URLError) as exc:
                    result["failed"] += 1
                    print(f"[artwork] Unable to cache {kind} for media {row['id']}: {exc}")

            if updates:
                assignments = ", ".join(f"{column} = ?" for column in updates)
                values = list(updates.values())
                if updates.get("poster_url") and updates["poster_url"] != row["poster_url"]:
                    assignments += ", poster_version = COALESCE(poster_version, 0) + 1"
                conn.execute(
                    f"UPDATE media_items SET {assignments} WHERE id = ?",
                    (*values, row["id"]),
                )
        conn.commit()
    return result
