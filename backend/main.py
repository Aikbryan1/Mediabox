import json
import mimetypes
import os
import random
import re
import shutil
import sqlite3
import subprocess
import threading
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from io import BytesIO
from fastapi import FastAPI, HTTPException, Body, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, PlainTextResponse, StreamingResponse
from PIL import Image, UnidentifiedImageError
from database import get_db, init_db
from artwork import (
    ARTWORK_DIR,
    cache_artwork_bytes,
    cache_artwork_url,
    cache_database_artwork,
    cache_local_artwork,
)
from metadata import (
    POSTERS_DIR,
    enrich_video_item,
    sync_metadata,
    sync_state,
    tmdb_search,
    tmdb_search_results,
)
from music import artist_credit_display, music_dedupe_key, normalize_artist, split_artist_credit

# Settings persisted by the Settings screen (OpenSubtitles key, theme prefs, etc.)
CONFIG_PATH = Path(__file__).parent / "config.json"
CONFIG_LOCK = threading.Lock()
CUSTOM_FRANCHISES_PATH = Path(__file__).parent / "data" / "custom_franchises.json"
CUSTOM_FRANCHISES_EXAMPLE_PATH = (
    Path(__file__).parent / "data" / "custom_franchises.example.json"
)
CUSTOM_FRANCHISES_LOCK = threading.Lock()
ARTWORK_CACHE_LOCK = threading.Lock()
ARTWORK_CACHE_STATE = {"running": False, "cached": 0, "failed": 0}


def _configured_cors_origins() -> list[str]:
    configured = os.getenv("MEDIABOX_CORS_ORIGINS", "")
    origins = [origin.strip() for origin in re.split(r"[,;]", configured) if origin.strip()]
    try:
        config = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
        origins.extend(
            origin.strip()
            for origin in config.get("lan_origins", [])
            if isinstance(origin, str) and origin.strip()
        )
    except (OSError, json.JSONDecodeError):
        pass
    return list(dict.fromkeys(origins))


app = FastAPI(title="Mediabox API")
app.add_middleware(
    CORSMiddleware,
    allow_origins=_configured_cors_origins(),
    allow_origin_regex=r"^https?://(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$",
    allow_methods=["*"],
    allow_headers=["*"],
    expose_headers=["Accept-Ranges", "Content-Range", "Content-Length"],
)


def _read_custom_franchises_unlocked() -> list[dict]:
    source_path = (
        CUSTOM_FRANCHISES_PATH
        if CUSTOM_FRANCHISES_PATH.exists()
        else CUSTOM_FRANCHISES_EXAMPLE_PATH
    )
    return json.loads(source_path.read_text(encoding="utf-8"))


def _read_custom_franchises() -> list[dict]:
    with CUSTOM_FRANCHISES_LOCK:
        return _read_custom_franchises_unlocked()


def _write_custom_franchises(franchises: list[dict]) -> None:
    CUSTOM_FRANCHISES_PATH.parent.mkdir(parents=True, exist_ok=True)
    temporary_path = CUSTOM_FRANCHISES_PATH.with_suffix(".json.tmp")
    with CUSTOM_FRANCHISES_LOCK:
        temporary_path.write_text(
            json.dumps(franchises, ensure_ascii=False, indent=2), encoding="utf-8"
        )
        os.replace(temporary_path, CUSTOM_FRANCHISES_PATH)


def _cache_custom_franchise_posters() -> dict[str, int]:
    franchises = _read_custom_franchises()
    with get_db() as conn:
        items = [
            serialize_item(row)
            for row in conn.execute(
                """SELECT * FROM media_items
                   WHERE media_type IN ('movie', 'series')"""
            ).fetchall()
        ]
    stats = {"cached": 0, "failed": 0}
    for franchise in franchises:
        for entry_index, entry in enumerate(franchise.get("entries", [])):
            if entry.get("poster_url"):
                continue
            match = _match_custom_entry(entry, items) if entry.get("owned") else None
            if match:
                poster_url = _local_item_artwork(match, "poster")
                tmdb_id = match.get("tmdb_id")
            if not match or not poster_url:
                media_type = entry.get("media_type", "movie")
                year = entry.get("year")
                matches = tmdb_search_results(
                    entry.get("title", ""),
                    "tv" if media_type == "tv" else "movie",
                    year if isinstance(year, int) else None,
                )
                candidate = next(
                    (result for result in matches if result.get("poster_path")), None
                )
                if not candidate:
                    continue
                remote_url = (
                    "https://image.tmdb.org/t/p/w342"
                    f"{candidate['poster_path']}"
                )
                try:
                    _, poster_url = cache_artwork_url(remote_url, "poster")
                except (OSError, ValueError, urllib.error.URLError) as exc:
                    stats["failed"] += 1
                    print(
                        f"[artwork] Unable to cache franchise poster "
                        f"{franchise['title']} / {entry['title']}: {exc}"
                    )
                    continue
                tmdb_id = candidate.get("id")

            with CUSTOM_FRANCHISES_LOCK:
                current = _read_custom_franchises_unlocked()
                current_franchise = next(
                    (item for item in current if item.get("id") == franchise.get("id")),
                    None,
                )
                if current_franchise and entry_index < len(current_franchise["entries"]):
                    current_entry = current_franchise["entries"][entry_index]
                    if (
                        current_entry.get("title") == entry.get("title")
                        and not current_entry.get("poster_url")
                    ):
                        current_entry["poster_url"] = poster_url
                        if tmdb_id:
                            current_entry["tmdb_id"] = tmdb_id
                        temp = CUSTOM_FRANCHISES_PATH.with_suffix(".json.tmp")
                        temp.write_text(
                            json.dumps(current, ensure_ascii=False, indent=2),
                            encoding="utf-8",
                        )
                        os.replace(temp, CUSTOM_FRANCHISES_PATH)
                        stats["cached"] += 1
    return stats


def _run_artwork_cache() -> None:
    try:
        stats = cache_database_artwork()
        custom_stats = _cache_custom_franchise_posters()
        with ARTWORK_CACHE_LOCK:
            ARTWORK_CACHE_STATE.update(
                running=False,
                cached=stats["cached"] + custom_stats["cached"],
                failed=stats["failed"] + custom_stats["failed"],
            )
    except Exception:
        with ARTWORK_CACHE_LOCK:
            ARTWORK_CACHE_STATE["running"] = False
        raise


def _start_artwork_cache() -> dict:
    with ARTWORK_CACHE_LOCK:
        if ARTWORK_CACHE_STATE["running"]:
            return {**ARTWORK_CACHE_STATE, "already_running": True}
        ARTWORK_CACHE_STATE.update(running=True, cached=0, failed=0)
    threading.Thread(target=_run_artwork_cache, daemon=True).start()
    return {**ARTWORK_CACHE_STATE, "already_running": False}


@app.on_event("startup")
def initialize_database():
    init_db()
    _start_artwork_cache()


@app.get("/artwork/{filename}")
def get_cached_artwork(filename: str):
    if not re.fullmatch(r"[a-f0-9]{64}\.jpg", filename):
        raise HTTPException(status_code=404, detail="Artwork not found")
    artwork_root = ARTWORK_DIR.resolve()
    path = (artwork_root / filename).resolve()
    if not path.is_relative_to(artwork_root) or not path.is_file():
        raise HTTPException(status_code=404, detail="Artwork not found")
    return FileResponse(
        path,
        media_type="image/jpeg",
        headers={"Cache-Control": "public, max-age=31536000, immutable"},
    )


def _read_config() -> dict:
    try:
        return json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
    except Exception:
        return {}


def _write_config(update: dict) -> dict:
    with CONFIG_LOCK:
        cfg = _read_config()
        cfg.update(update)
        CONFIG_PATH.write_text(json.dumps(cfg, indent=2), encoding="utf-8")
    return cfg


def os_api_key() -> str:
    """OpenSubtitles key: env var wins, then the Settings-screen config.json value."""
    return os.getenv("OPENSUBTITLES_API_KEY") or _read_config().get("opensubtitles_api_key", "")

def serialize_item(r) -> dict:
    item = dict(r)
    # Music group keys look like 'C:\\...\\Music::Artist'; check the real base folder
    base_path = item["folder_path"].split("::")[0]
    item["is_online"] = os.path.exists(base_path)
    poster_path = item.get("cover_path") or item.get("anime_poster_path")
    backdrop_path = item.get("backdrop_path") or item.get("anime_backdrop_path")
    item["has_poster"] = bool(poster_path and os.path.exists(poster_path))
    item["has_backdrop"] = bool(backdrop_path and os.path.exists(backdrop_path))
    
    # v7: Add anime-specific poster/backdrop checks
    if item.get("category") == "Anime":
        item["has_anime_poster"] = bool(item.get("anime_poster_path") and os.path.exists(item.get("anime_poster_path")))
        item["has_anime_backdrop"] = bool(item.get("anime_backdrop_path") and os.path.exists(item.get("anime_backdrop_path")))
    
    # v7: Parse new JSON fields
    for json_col in ("genres", "tags", "studios", "cast_json", "recommendations_json", "season_posters_json", "collection_parts_json", "completion_flag", "missing_episodes_json"):
        raw = item.get(json_col)
        item[json_col] = (
            raw
            if isinstance(raw, (list, dict))
            else json.loads(raw) if raw else ({} if "season" in json_col else [])
        )
    
    if item.get("music_kind") is None and item.get("media_type") == "music":
        item["music_kind"] = "single" if (item.get("total_tracks") or 0) == 1 else "album"
    
    # v7: Add collection_id for real franchise grouping
    if item.get("collection_id"):
        item["collection_id"] = int(item["collection_id"])

    return item


# ------------------------- v6: Franchise helpers -------------------------

def _norm_title(s: str) -> str:
    normalized = unicodedata.normalize("NFKD", s or "")
    return "".join(
        char.lower()
        for char in normalized
        if char.isalnum() and not unicodedata.combining(char)
    ).strip()


def _match_custom_entry(entry: dict, items: list[dict]) -> dict | None:
    if not entry.get("owned"):
        return None
    expected_type = "movie" if entry.get("media_type", "movie") == "movie" else "series"
    expected_tmdb_id = entry.get("tmdb_id")
    if expected_tmdb_id is not None:
        by_tmdb_id = next(
            (
                item
                for item in items
                if item.get("media_type") == expected_type
                and item.get("tmdb_id") == expected_tmdb_id
            ),
            None,
        )
        if by_tmdb_id:
            return by_tmdb_id
    expected_year = entry.get("year")
    names = {
        _norm_title(entry.get("title", "")),
        *(_norm_title(alias) for alias in entry.get("aliases", [])),
    }
    candidates = []
    for item in items:
        if item.get("media_type") != expected_type:
            continue
        item_year = item.get("year")
        if item_year is None:
            release_date = str(item.get("release_date") or "")
            item_year = int(release_date[:4]) if release_date[:4].isdigit() else None
        if expected_year is not None and item_year != expected_year:
            continue
        item_title = str(item.get("title", ""))
        item_names = {
            _norm_title(item_title),
            _norm_title(re.sub(r"^\d+\s+", "", item_title)),
        }
        if names & item_names:
            candidates.append(item)
    return candidates[0] if candidates else None


def _local_item_artwork(item: dict, kind: str) -> str | None:
    url_key = "poster_url" if kind == "poster" else "backdrop_url"
    path_keys = (
        ("cover_path", "anime_poster_path")
        if kind == "poster"
        else ("backdrop_path", "anime_backdrop_path")
    )
    existing_url = item.get(url_key)
    try:
        if existing_url and existing_url.startswith(("/artwork/", "https://", "http://")):
            try:
                cached_path, local_url = cache_artwork_url(existing_url, kind)
            except ValueError:
                cached_path = local_url = None
        if not existing_url or not existing_url.startswith("/artwork/") or not cached_path:
            source = next(
                (item.get(key) for key in path_keys if item.get(key) and Path(item[key]).is_file()),
                None,
            )
            if source:
                cached_path, local_url = cache_local_artwork(source, kind)
            elif existing_url and existing_url.startswith(("https://", "http://")):
                raise ValueError("Remote artwork could not be cached")
            else:
                return None
    except (OSError, ValueError, urllib.error.URLError) as exc:
        print(f"[artwork] Unable to cache media {item['id']} {kind}: {exc}")
        return None

    with get_db() as conn:
        if kind == "poster":
            conn.execute(
                """UPDATE media_items
                   SET poster_url = ?, cover_path = ?,
                       anime_poster_path = CASE WHEN anime_poster_path IS NULL
                           THEN anime_poster_path ELSE ? END
                   WHERE id = ?""",
                (local_url, cached_path, cached_path, item["id"]),
            )
        else:
            conn.execute(
                """UPDATE media_items
                   SET backdrop_url = ?, backdrop_path = ?,
                       anime_backdrop_path = CASE WHEN anime_backdrop_path IS NULL
                           THEN anime_backdrop_path ELSE ? END
                   WHERE id = ?""",
                (local_url, cached_path, cached_path, item["id"]),
            )
    item[url_key] = local_url
    item[path_keys[0]] = cached_path
    return local_url


def _annotate_franchises(items: list[dict]) -> list[dict]:
    """Annotate items only from the explicitly curated franchise file."""
    with get_db() as conn:
        all_library = [
            serialize_item(row)
            for row in conn.execute(
                "SELECT * FROM media_items WHERE media_type IN ('movie', 'series')"
            ).fetchall()
        ]
        id_list = ",".join(str(i["id"]) for i in items) or "0"
        season_rows = conn.execute(
            f"""SELECT media_id, COUNT(DISTINCT season) AS n,
                       GROUP_CONCAT(DISTINCT season) AS seasons
                FROM media_files WHERE media_id IN ({id_list}) AND season >= 1
                GROUP BY media_id"""
        ).fetchall()
    seasons_map = {
        r["media_id"]: (r["n"], [int(s) for s in (r["seasons"] or "").split(",") if s])
        for r in season_rows
    }

    memberships: dict[int, list[dict]] = {}
    for franchise in _read_custom_franchises():
        matched_entries = []
        matched_ids = set()
        missing_titles = []
        for entry in franchise.get("entries", []):
            match = _match_custom_entry(entry, all_library)
            if entry.get("owned") is True and match:
                matched_entries.append((entry, match))
                matched_ids.add(match["id"])
                item_memberships = memberships.setdefault(match["id"], [])
                if franchise not in item_memberships:
                    item_memberships.append(franchise)
            else:
                missing_titles.append(entry.get("title", "Untitled"))
        summary = (
            f"{len(matched_entries)} of {len(franchise.get('entries', []))} owned"
        )
        if missing_titles:
            summary += f" • Missing: {', '.join(missing_titles)}"
        franchise["_matched_ids"] = matched_ids
        franchise["_status"] = summary

    for it in items:
        n, nums = seasons_map.get(it["id"], (0, []))
        it["seasons_in_library"] = n
        it["season_numbers"] = nums

        associated = memberships.get(it["id"], [])
        franchise_names = [franchise["title"] for franchise in associated]
        it["curated_franchises"] = franchise_names
        it["collection_name"] = franchise_names[0] if franchise_names else None
        it["collection_id"] = None
        it["franchise_key"] = associated[0]["id"] if associated else None
        it["related_universe"] = None
        if associated:
            it["franchise_status"] = associated[0]["_status"]
            missing_companions = []
            for franchise in associated:
                franchise_types = {
                    "series" if entry.get("media_type") == "tv" else "movie"
                    for entry in franchise.get("entries", [])
                }
                present_types = {
                    media.get("media_type")
                    for media in all_library
                    if media["id"] in franchise["_matched_ids"]
                }
                missing_types = franchise_types - present_types
                if missing_types:
                    missing_companions.extend(
                        "TV series" if kind == "series" else "movie"
                        for kind in sorted(missing_types)
                    )
            if missing_companions:
                it["missing_companions"] = list(dict.fromkeys(missing_companions))
        else:
            it["franchise_status"] = ""
    return items

@app.get("/health")
def health():
    return {"ok": True, "service": "Mediabox v7"}

@app.get("/genres")
def get_genres(type: str | None = None):
    """Returns all distinct genres present in the library, optionally filtered by media type.
    v7: Normalized clean JSON arrays for frontend genre filter chips."""
    with get_db() as conn:
        if type:
            rows = conn.execute(
                """SELECT genres FROM media_items 
                   WHERE media_type = ? AND genres IS NOT NULL AND genres != '[]'""",
                (type,)
            ).fetchall()
        else:
            rows = conn.execute(
                """SELECT genres FROM media_items 
                   WHERE genres IS NOT NULL AND genres != '[]'"""
            ).fetchall()
        
        all_genres = set()
        for row in rows:
            try:
                genres = json.loads(row["genres"])
                if isinstance(genres, list):
                    all_genres.update(genres)
            except Exception:
                pass
        
        return {
            "type": type or "all",
            "genres": sorted(list(all_genres)),
            "count": len(all_genres)
        }

@app.post("/rescan")
def rescan_library():
    """Re-scans all configured media folders and indexes new/changed files."""
    from scanner import run_scan
    run_scan()
    return {"ok": True}

@app.post("/sync-metadata")
def start_metadata_sync():
    """Runs metadata.sync_metadata() in a background thread (TMDB + episode stills)."""
    if sync_state["running"]:
        return {"ok": True, "already_running": True, **sync_state}
    threading.Thread(target=_metadata_sync_worker, daemon=True).start()
    return {"ok": True, "already_running": False}


def _metadata_sync_worker() -> None:
    sync_metadata()
    _start_artwork_cache()


@app.post("/cache-artwork")
def start_artwork_cache():
    return _start_artwork_cache()


@app.get("/cache-artwork/status")
def get_artwork_cache_status():
    with ARTWORK_CACHE_LOCK:
        return dict(ARTWORK_CACHE_STATE)


@app.get("/sync-status")
def get_sync_status():
    return {**dict(sync_state), "batch": dict(batch_state)}

@app.get("/library")
def get_library(
    media_type: str | None = None,
    category: str | None = None,
    genre: str | None = None,
    person: str | None = None,       # Matches Director or Cast
    studio: str | None = None,
    collection: str | None = None,
    parental_rating: str | None = None,
    decade: int | None = None,       # e.g. 2020 -> year BETWEEN 2020 AND 2029
    watched: int | None = None,
    watchlist: int | None = None,
    in_progress: int | None = None,  # 1 = has a resume position and not finished
    has_reminder: int | None = None,
    max_runtime: int | None = None,  # e.g. 100 -> 'Quick Watches < 100m'
    max_episodes: int | None = None, # e.g. 10  -> 'Start Friday, Finish Sunday'
    sort: str = "title",             # 'title', 'release_date', 'rating', 'recent', 'year'
    q: str | None = None,
):
    query = "SELECT * FROM media_items WHERE 1=1"
    params = []
    if media_type:
        query += " AND media_type = ?"
        params.append(media_type)
    if category:
        query += " AND category = ?"
        params.append(category)
    if genre:
        query += " AND genres LIKE ?"
        params.append(f'%"{genre}"%')
    if person:
        query += " AND (director LIKE ? OR cast_json LIKE ?)"
        params.extend([f"%{person}%", f"%{person}%"])
    if studio:
        query += " AND studios LIKE ?"
        params.append(f"%{studio}%")
    if parental_rating:
        query += " AND parental_rating = ?"
        params.append(parental_rating)
    if decade is not None:
        query += " AND year BETWEEN ? AND ?"
        params.extend([decade, decade + 9])
    if watched is not None:
        query += " AND is_watched = ?"
        params.append(watched)
    if watchlist is not None:
        query += " AND in_watchlist = ?"
        params.append(watchlist)
    if has_reminder is not None:
        if has_reminder:
            query += " AND reminder_at IS NOT NULL AND reminder_at != ''"
        else:
            query += " AND (reminder_at IS NULL OR reminder_at = '')"
    if max_runtime is not None:
        query += " AND runtime_min > 0 AND runtime_min <= ?"
        params.append(max_runtime)
    if max_episodes is not None:
        query += " AND media_type = 'series' AND episode_count > 0 AND episode_count <= ?"
        params.append(max_episodes)
    if in_progress:
        query += """ AND EXISTS (
            SELECT 1 FROM media_files mf
            WHERE mf.media_id = media_items.id AND mf.position_sec > 15 AND mf.is_watched = 0
        )"""
    if q:
        query += " AND (title LIKE ? OR artist LIKE ? OR director LIKE ? OR cast_json LIKE ? OR tags LIKE ?)"
        params.extend([f"%{q}%"] * 5)

    order_map = {
        "title": "title ASC",
        "year": "year DESC, title ASC",
        "rating": "rating DESC, title ASC",
        "recent": "id DESC",
        # Exact release dates sort newest-first; titles without one fall back to year
        "release_date": "COALESCE(NULLIF(release_date, ''), CAST(COALESCE(year, '') AS TEXT)) DESC, title ASC",
    }
    query += f" ORDER BY {order_map.get(sort, 'title ASC')}"

    with get_db() as conn:
        rows = conn.execute(query, params).fetchall()
        items = _annotate_franchises([serialize_item(row) for row in rows])
        if collection:
            franchise = next(
                (
                    entry
                    for entry in _read_custom_franchises()
                    if entry["id"] == collection or entry["title"] == collection
                ),
                None,
            )
            if not franchise:
                return []
            items = [
                item
                for item in items
                if franchise["title"] in item.get("curated_franchises", [])
            ]
        return items


def get_franchises():
    with get_db() as conn:
        items = [
            serialize_item(row)
            for row in conn.execute(
                """SELECT * FROM media_items
                   WHERE media_type IN ('movie', 'series')
                   ORDER BY COALESCE(NULLIF(release_date, ''), CAST(COALESCE(year, 9999) AS TEXT)), title"""
            ).fetchall()
        ]

    items = _annotate_franchises(items)
    custom = _read_custom_franchises()
    result = []
    for franchise in custom:
        entries = []
        years = []
        owned_count = 0
        for configured in franchise.get("entries", []):
            configured_owned = configured.get("owned") is True
            match = _match_custom_entry(configured, items) if configured_owned else None
            owned = configured_owned and match is not None
            year = configured.get("year")
            year_end = configured.get("year_end")
            if isinstance(year, int):
                years.append(year)
            if isinstance(year_end, int):
                years.append(year_end)

            poster_url = configured.get("poster_url")
            media_item = match
            if match:
                poster_url = _local_item_artwork(match, "poster") or poster_url
            if poster_url and poster_url.startswith(("http://", "https://")):
                try:
                    _, poster_url = cache_artwork_url(poster_url, "poster")
                except (OSError, ValueError, urllib.error.URLError) as exc:
                    print(
                        f"[artwork] Unable to cache franchise poster "
                        f"{franchise['title']} / {configured['title']}: {exc}"
                    )
                    poster_url = None

            if owned:
                owned_count += 1
            year_label = str(year) if year is not None else ""
            if year_end is not None:
                year_label = f"{year_label}–{year_end}" if year_label else str(year_end)
            entry = {
                "title": configured.get("title", "Untitled"),
                "aliases": configured.get("aliases", []),
                "year": year,
                "year_end": year_end,
                "year_label": year_label,
                "release_date": f"{year:04d}-01-01" if isinstance(year, int) else "",
                "media_type": configured.get("media_type", "movie"),
                "overview": configured.get("overview")
                or (match.get("overview") if match else ""),
                "tmdb_id": configured.get("tmdb_id") or (
                    match.get("tmdb_id") if match else None
                ),
                "poster_preview": poster_url if poster_url and poster_url.startswith("/artwork/") else None,
                "owned": owned,
                "media_id": match.get("id") if match else None,
                "media_item": media_item if owned else None,
                "has_poster": bool(match and match.get("has_poster")),
                "poster_version": match.get("poster_version", 0) if match else 0,
            }
            entries.append(entry)

        end_year = max((value for value in years if isinstance(value, int)), default=None)
        if any(value == "present" for value in (
            entry.get("year_end") for entry in franchise.get("entries", [])
        )):
            end_year = "present"
        result.append(
            {
                "id": franchise["id"],
                "title": franchise["title"],
                "custom": True,
                "entries": entries,
                "owned_count": owned_count,
                "total_count": len(entries),
                "missing_titles": [entry["title"] for entry in entries if not entry["owned"]],
                "start_year": min(years) if years else None,
                "end_year": end_year,
            }
        )

    return result


@app.get("/franchises")
def franchises_route():
    return get_franchises()


def _validate_custom_franchise(payload: dict) -> dict:
    title = payload.get("title")
    entries = payload.get("entries")
    if not isinstance(title, str) or not title.strip():
        raise HTTPException(status_code=400, detail="Franchise title is required")
    if not isinstance(entries, list):
        raise HTTPException(status_code=400, detail="Franchise entries must be a list")
    normalized_entries = []
    for entry in entries:
        if not isinstance(entry, dict) or not isinstance(entry.get("title"), str) or not entry["title"].strip():
            raise HTTPException(status_code=400, detail="Each entry needs a title")
        media_type = entry.get("media_type", "movie")
        if media_type not in ("movie", "tv"):
            raise HTTPException(status_code=400, detail="Entry media_type must be movie or tv")
        year = entry.get("year")
        if year not in (None, "") and (not str(year).isdigit() or not 1870 <= int(year) <= 2200):
            raise HTTPException(status_code=400, detail="Entry year is invalid")
        aliases = entry.get("aliases", [])
        if not isinstance(aliases, list) or any(not isinstance(alias, str) for alias in aliases):
            raise HTTPException(status_code=400, detail="Entry aliases must be strings")
        overview = entry.get("overview", "")
        if not isinstance(overview, str):
            raise HTTPException(status_code=400, detail="Entry overview must be text")
        normalized_entries.append(
            {
                "title": entry["title"].strip(),
                "year": int(year) if year not in (None, "") else None,
                "year_end": entry.get("year_end"),
                "media_type": media_type,
                "owned": entry.get("owned") is True,
                "aliases": aliases,
                "overview": overview.strip(),
                **(
                    {"poster_url": entry["poster_url"]}
                    if isinstance(entry.get("poster_url"), str)
                    else {}
                ),
                **(
                    {"tmdb_id": int(entry["tmdb_id"])}
                    if str(entry.get("tmdb_id", "")).isdigit()
                    else {}
                ),
            }
        )
    return {"title": title.strip(), "entries": normalized_entries}


@app.post("/franchises")
def create_franchise(payload: dict = Body(...)):
    franchise = _validate_custom_franchise(payload)
    franchises = _read_custom_franchises()
    base_id = _norm_title(franchise["title"]) or "custom-franchise"
    franchise_id = base_id
    suffix = 2
    existing_ids = {item["id"] for item in franchises}
    while franchise_id in existing_ids:
        franchise_id = f"{base_id}-{suffix}"
        suffix += 1
    franchise["id"] = franchise_id
    franchises.append(franchise)
    _write_custom_franchises(franchises)
    return {"ok": True, "franchise": franchise}


@app.put("/franchises/{franchise_id}")
def update_franchise(franchise_id: str, payload: dict = Body(...)):
    updated = _validate_custom_franchise(payload)
    franchises = _read_custom_franchises()
    for index, franchise in enumerate(franchises):
        if franchise["id"] == franchise_id:
            updated["id"] = franchise_id
            franchises[index] = updated
            _write_custom_franchises(franchises)
            return {"ok": True, "franchise": updated}
    raise HTTPException(status_code=404, detail="Franchise not found")


@app.delete("/franchises/{franchise_id}")
def delete_franchise(franchise_id: str):
    franchises = _read_custom_franchises()
    updated = [item for item in franchises if item["id"] != franchise_id]
    if len(updated) == len(franchises):
        raise HTTPException(status_code=404, detail="Franchise not found")
    _write_custom_franchises(updated)
    return {"ok": True}


@app.get("/continue-watching")
def get_continue_watching():
    with get_db() as conn:
        rows = conn.execute("""
            SELECT mf.*, mi.title AS media_title, mi.media_type, mi.drive_letter,
                   mi.cover_path, mi.poster_version
            FROM media_files mf
            JOIN media_items mi ON mf.media_id = mi.id
            WHERE mf.position_sec > 15 AND mf.is_watched = 0
            ORDER BY mf.id DESC LIMIT 15
        """).fetchall()
        return [dict(r) for r in rows]

@app.get("/media/{media_id}/similar")
def get_similar(media_id: int):
    """Weighted 'More Like This': curated franchise > TMDB recs > tags > genres >
    director > shared cast, scored across the whole local library."""
    with get_db() as conn:
        base = conn.execute("SELECT * FROM media_items WHERE id = ?", (media_id,)).fetchone()
        if not base:
            return []
        other_rows = conn.execute(
            "SELECT * FROM media_items WHERE id != ? AND media_type IN ('movie', 'series')",
            (media_id,),
        ).fetchall()
        curated = _annotate_franchises(
            [serialize_item(base), *(serialize_item(row) for row in other_rows)]
        )
        curated_by_id = {item["id"]: item for item in curated}
        base_franchises = set(curated_by_id[media_id].get("curated_franchises", []))
        rec_titles = set(json.loads(base["recommendations_json"] or "[]"))
        base_genres = set(json.loads(base["genres"] or "[]"))
        base_tags = set(json.loads(base["tags"] or "[]"))
        base_director = (base["director"] or "").split(",")[0].strip().lower()
        base_cast = {c.get("name") for c in json.loads(base["cast_json"] or "[]")}

        scored = []
        for other in other_rows:
            score = 0.0
            other_franchises = set(
                curated_by_id[other["id"]].get("curated_franchises", [])
            )
            if base_franchises & other_franchises:
                score += 6
            if other["title"] in rec_titles:
                score += 5
            score += 4 * len(base_tags & set(json.loads(other["tags"] or "[]")))
            score += 3 * len(base_genres & set(json.loads(other["genres"] or "[]")))
            other_dir = (other["director"] or "").split(",")[0].strip().lower()
            if base_director and other_dir == base_director:
                score += 2
            other_cast = {c.get("name") for c in json.loads(other["cast_json"] or "[]")}
            score += 0.5 * len(base_cast & other_cast)
            if score > 0:
                scored.append((score, other))

        scored.sort(key=lambda t: (-t[0], -(t[1]["rating"] or 0)))
        results = [row for _, row in scored[:12]]
        if not results:
            # Fallback for un-enriched items (no TMDB data yet): top-rated in the same category
            results = conn.execute(
                """SELECT * FROM media_items
                   WHERE id != ? AND category = ? AND media_type IN ('movie', 'series')
                   ORDER BY rating DESC, title ASC LIMIT 12""",
                (media_id, base["category"]),
            ).fetchall()
        return [serialize_item(row) for row in results]

# ------------------------- v6: Watch order / franchise grouping -------------------------

@app.get("/media/{media_id}/watch-order")
def get_watch_order(media_id: int):
    """Return canonical viewing order from a curated franchise definition."""
    with get_db() as conn:
        base = conn.execute(
            "SELECT * FROM media_items WHERE id = ?", (media_id,)
        ).fetchone()
        if not base:
            raise HTTPException(status_code=404, detail="Item not found")
        all_items = [
            serialize_item(row)
            for row in conn.execute(
                "SELECT * FROM media_items WHERE media_type IN ('movie', 'series')"
            ).fetchall()
        ]
    base_item = serialize_item(base)
    annotated_base = _annotate_franchises([base_item])[0]

    custom_franchises = _read_custom_franchises()
    selected = None
    for franchise in custom_franchises:
        for configured in franchise.get("entries", []):
            match = _match_custom_entry(configured, all_items)
            if configured.get("owned") is True and match and match["id"] == media_id:
                selected = franchise
                break
        if selected:
            break

    watch_order = []
    missing_titles = []
    if selected:
        for configured in selected.get("entries", []):
            match = _match_custom_entry(configured, all_items)
            if configured.get("owned") is not True or not match:
                missing_titles.append(configured.get("title", "Untitled"))
                continue
            watch_order.append(
                {
                    "order": len(watch_order) + 1,
                    "kind": "series" if match["media_type"] == "series" else "movie",
                    "id": match["id"],
                    "media_id": match["id"],
                    "title": match["title"],
                    "year": match.get("year"),
                    "release_date": match.get("release_date") or "",
                    "media_type": match["media_type"],
                    "category": match.get("category"),
                    "has_poster": match["has_poster"],
                    "poster_version": match.get("poster_version", 0),
                    "is_current": match["id"] == media_id,
                }
            )

    status = annotated_base.get("franchise_status", "")
    if not selected:
        watch_order = [
            {
                "order": 1,
                "kind": "series" if base_item["media_type"] == "series" else "movie",
                "id": base_item["id"],
                "media_id": base_item["id"],
                "title": base_item["title"],
                "year": base_item.get("year"),
                "release_date": base_item.get("release_date") or "",
                "media_type": base_item["media_type"],
                "category": base_item.get("category"),
                "has_poster": base_item["has_poster"],
                "poster_version": base_item.get("poster_version", 0),
                "is_current": True,
            }
        ]

    return {
        "collection_name": selected["title"] if selected else None,
        "franchise_status": status,
        "missing_companions": missing_titles,
        "watch_order": watch_order,
    }

# ------------------------- v4: Settings / config -------------------------

@app.get("/config")
def get_config():
    """Current app settings (OpenSubtitles key, theme, layout, playback defaults)."""
    return {"config": _read_config()}

@app.post("/config")
def set_config(payload: dict = Body(...)):
    allowed = {
        "opensubtitles_api_key", "theme", "theme_mode", "nav_layout", "nav_mode",
        "autoplay_next", "skip_intro_sec", "extra_roots", "lan_origins",
    }
    update = {k: v for k, v in payload.items() if k in allowed}
    if "lan_origins" in update and (
        not isinstance(update["lan_origins"], list)
        or any(not isinstance(origin, str) for origin in update["lan_origins"])
    ):
        raise HTTPException(status_code=400, detail="lan_origins must be a list of strings")
    cfg = _write_config(update)
    return {"ok": True, "config": cfg}

# ------------------------- v6: Actor filmography -------------------------

def _actor_entries(name: str) -> list[dict]:
    """Case-insensitive cast lookup across movie / series / anime. Returns one
    entry per library item with the exact credited character name."""
    needle = name.strip().lower()
    out = []
    seen_ids = set()
    with get_db() as conn:
        rows = conn.execute(
            """SELECT * FROM media_items
               WHERE media_type IN ('movie', 'series') AND cast_json IS NOT NULL"""
        ).fetchall()
        for r in rows:
            try:
                cast = json.loads(r["cast_json"] or "[]")
            except Exception:
                continue
            for c in cast:
                if (c.get("name") or "").strip().lower() == needle:
                    if r["id"] in seen_ids:
                        break
                    seen_ids.add(r["id"])
                    it = serialize_item(r)
                    it["character"] = c.get("character") or ""
                    it["profile"] = c.get("profile")
                    out.append(it)
                    break
    out.sort(key=lambda i: (-(i.get("rating") or 0), i["title"]))
    return out


@app.get("/actors/{name}")
def get_actor(name: str):
    """Actor filmography endpoint: exact case-insensitive matching over cast
    JSON for movies, series and anime, with per-type counts and roles."""
    entries = _actor_entries(name)
    if not entries:
        # Retry with a relaxed contains-match so partial names still resolve
        relaxed = []
        needle = name.strip().lower()
        with get_db() as conn:
            rows = conn.execute(
                """SELECT * FROM media_items
                   WHERE media_type IN ('movie', 'series') AND LOWER(cast_json) LIKE ?""",
                (f"%{needle}%",),
            ).fetchall()
        for r in rows:
            for c in json.loads(r["cast_json"] or "[]"):
                if needle in (c.get("name") or "").strip().lower():
                    it = serialize_item(r)
                    it["character"] = c.get("character") or ""
                    it["profile"] = c.get("profile")
                    relaxed.append(it)
                    break
        entries = relaxed
    if not entries:
        raise HTTPException(status_code=404, detail=f"No library titles found for actor '{name}'")

    def count(pred) -> int:
        return sum(1 for e in entries if pred(e))

    movies = count(lambda e: e["media_type"] == "movie")
    series = count(lambda e: e["media_type"] == "series" and e.get("category") != "Anime")
    anime = count(lambda e: e["media_type"] == "series" and e.get("category") == "Anime")
    anime += count(lambda e: e["media_type"] == "movie" and e.get("category") == "Anime")
    image = next((e["profile"] for e in entries if e.get("profile")), None)
    return {
        "name": name,
        "image": image,
        "image_url": image,
        "movies_count": movies,
        "series_count": series,
        "anime_count": anime,
        "count": len(entries),
        "items": entries,
    }

# ------------------------- v4: Profile / Saga views -------------------------

@app.get("/profile")
def get_profile(type: str, name: str):
    """Dedicated Actor / Director / Studio / Franchise / Artist profile view.
    type: person | studio | collection | artist"""
    with get_db() as conn:
        params = [f"%{name}%"]
        if type == "person":
            where = "(director LIKE ? OR cast_json LIKE ?)"
            params = [f"%{name}%", f"%{name}%"]
        elif type == "studio":
            where = "studios LIKE ?"
        elif type == "collection":
            curated_items = _annotate_franchises(
                [
                    serialize_item(row)
                    for row in conn.execute(
                        """SELECT * FROM media_items
                           WHERE media_type IN ('movie', 'series')
                           ORDER BY COALESCE(NULLIF(release_date, ''), CAST(COALESCE(year, 9999) AS TEXT)), title"""
                    ).fetchall()
                ]
            )
            rows = [
                item
                for item in curated_items
                if name in item.get("curated_franchises", [])
            ]
            where = None
        elif type == "artist":
            where = "media_type = 'music' AND (primary_artist LIKE ? OR artist LIKE ?)"
            params = [f"%{name}%", f"%{name}%"]
        else:
            raise HTTPException(status_code=400, detail="type must be person, studio, collection or artist")

        if type != "collection":
            order = "rating DESC, title ASC"
            rows = conn.execute(
                f"SELECT * FROM media_items WHERE {where} ORDER BY {order}", params
            ).fetchall()

        image = None
        appears_on = []
        if type == "person":
            # Look up the actor's TMDB headshot from any cast list that features them
            for r in rows:
                for c in json.loads(r["cast_json"] or "[]"):
                    if c.get("name") == name and c.get("profile"):
                        image = c["profile"]
                        break
                if image:
                    break
        elif type == "artist":
            # Serve the cached portrait through /poster/artist/{media_id}
            r = conn.execute(
                """SELECT mi.id FROM media_items mi
                   WHERE mi.media_type = 'music' AND mi.artist LIKE ?
                   AND (mi.artist_photo_path IS NOT NULL OR mi.cover_path IS NOT NULL)
                   LIMIT 1""",
                (f"%{name}%",),
            ).fetchone()
            if r:
                image = f"/poster/artist/{r['id']}"
            artist_key = normalize_artist(name)
            for track in conn.execute(
                """SELECT mf.id, mf.title, mf.artist, mf.primary_artist,
                          mf.featured_artists, mf.duration_sec, mf.track_or_ep,
                          mf.media_id, mi.album, mi.title AS media_title
                   FROM media_files mf
                   JOIN media_items mi ON mi.id = mf.media_id
                   WHERE mi.media_type = 'music'"""
            ).fetchall():
                primary = track["primary_artist"] or split_artist_credit(
                    track["artist"]
                )[0]
                try:
                    featured = (
                        json.loads(track["featured_artists"])
                        if track["featured_artists"]
                        else split_artist_credit(track["artist"])[1]
                    )
                except (TypeError, json.JSONDecodeError):
                    featured = split_artist_credit(track["artist"])[1]
                if normalize_artist(primary) == artist_key or not any(
                    normalize_artist(feature) == artist_key for feature in featured
                ):
                    continue
                media_item = conn.execute(
                    "SELECT * FROM media_items WHERE id = ?", (track["media_id"],)
                ).fetchone()
                if not media_item:
                    continue
                appears_on.append(
                    {
                        "track_id": track["id"],
                        "title": track["title"],
                        "artist": track["artist"] or primary,
                        "album": track["album"] or "Singles",
                        "duration_sec": track["duration_sec"] or 0,
                        "media_item": serialize_item(media_item),
                    }
                )

        return {
            "type": type,
            "name": name,
            "image": image,
            "image_url": image,  # relative URL ('/poster/artist/{id}') or full TMDB URL
            "count": len(rows),
            "items": [serialize_item(r) for r in rows],
            "appears_on": appears_on,
        }

# ------------------------- v4: Music hub -------------------------

@app.get("/music/art/{track_id}")
def get_music_art(track_id: int):
    """v7: Returns cover art for a specific track (posters/music_file_{id}.jpg)."""
    with get_db() as conn:
        row = conn.execute("SELECT cover_path FROM media_files WHERE id = ?", (track_id,)).fetchone()
    if row and row["cover_path"] and os.path.exists(row["cover_path"]):
        return FileResponse(row["cover_path"])
    raise HTTPException(status_code=404, detail="Track art not found")

@app.get("/music/album-art/{album_id}")
def get_album_art(album_id: int):
    """v7: Returns album art for a music album (music_art_path or cover_path)."""
    with get_db() as conn:
        row = conn.execute(
            "SELECT music_art_path, cover_path FROM media_items WHERE id = ?", (album_id,)
        ).fetchone()
    if row:
        art_path = row["music_art_path"] or row["cover_path"]
        if art_path and os.path.exists(art_path):
            return FileResponse(art_path)
    raise HTTPException(status_code=404, detail="Album art not found")

@app.get("/music")
@app.get("/music/hub")
def music_hub():
    with get_db() as conn:
        items = conn.execute(
            "SELECT * FROM media_items WHERE media_type = 'music' ORDER BY title ASC"
        ).fetchall()
        artists: dict[str, dict] = {}
        albums: dict[str, dict] = {}
        tracks = []
        seen_tracks = set()
        for it in items:
            item_artist = it["primary_artist"] or it["artist"] or "Unknown Artist"
            indexed_files = conn.execute(
                "SELECT * FROM media_files WHERE media_id = ? ORDER BY track_or_ep ASC", (it["id"],)
            ).fetchall()
            files = []
            for indexed_file in indexed_files:
                raw_artist = (indexed_file["artist"] or item_artist).strip()
                parsed_primary, parsed_features = split_artist_credit(raw_artist)
                primary = (
                    indexed_file["primary_artist"] or parsed_primary
                ).strip()
                try:
                    features = (
                        json.loads(indexed_file["featured_artists"])
                        if indexed_file["featured_artists"]
                        else parsed_features
                    )
                except (TypeError, json.JSONDecodeError):
                    features = parsed_features
                display_artist = artist_credit_display(primary, features)
                title = re.sub(
                    r"^\d{1,3}[\s._-]+", "", indexed_file["title"] or ""
                )
                track_key = music_dedupe_key(
                    primary,
                    title,
                    indexed_file["duration_sec"],
                    indexed_file["file_size"],
                )
                if track_key in seen_tracks:
                    continue
                seen_tracks.add(track_key)
                files.append(
                    {
                        **dict(indexed_file),
                        "_primary_artist": primary,
                        "_featured_artists": features,
                        "_display_artist": display_artist,
                    }
                )
            if not files:
                continue
            album_name = (it["album"] or "Singles").strip()
            for f in files:
                payload = _file_payload(f)
                primary = f["_primary_artist"]
                features = f["_featured_artists"]
                display_artist = f["_display_artist"]
                artist_key = normalize_artist(primary)
                artist_entry = artists.setdefault(
                    artist_key,
                    {
                        "name": primary,
                        "photo": it["artist_photo_path"],
                        "track_count": 0,
                        "media_ids": [],
                    },
                )
                artist_entry["track_count"] += 1
                if it["id"] not in artist_entry["media_ids"]:
                    artist_entry["media_ids"].append(it["id"])
                if not artist_entry["photo"]:
                    artist_entry["photo"] = it["cover_path"]

                album_key = f"{artist_key}::{normalize_artist(album_name)}"
                album_entry = albums.setdefault(
                    album_key,
                    {
                        "album": album_name,
                        "album_title": album_name,
                        "artist": primary,
                        "cover": it["music_art_path"] or it["cover_path"],
                        "track_count": 0,
                        "tracks_in_library": 0,
                        "total_tracks": it["total_tracks"] or 0,
                        "kind": it["music_kind"] or "album",
                        "media_id": it["id"],
                    },
                )
                album_entry["track_count"] += 1
                album_entry["tracks_in_library"] += 1
                if not album_entry["cover"]:
                    album_entry["cover"] = it["cover_path"]
                if (it["total_tracks"] or 0) > 1:
                    album_entry["kind"] = "album"
                    album_entry["total_tracks"] = max(
                        album_entry["total_tracks"], it["total_tracks"]
                    )

                tracks.append({
                    "file_id": payload["id"],
                    "title": payload["title"],
                    "artist": display_artist,
                    "primary_artist": primary,
                    "featured_artists": features,
                    "album": album_name,
                    "media_id": it["id"],
                    "media_title": it["title"],
                    "track_no": (f["track_or_ep"] or 0),
                    "cover": payload.get("cover_path"),
                    "duration_sec": payload.get("duration_sec") or 0,
                    "position_sec": payload.get("position_sec") or 0,
                    "is_watched": payload.get("is_watched") or 0,
                    "subtitles": payload["subtitles"],
                })
                tracks[-1]["album_kind"] = album_entry["kind"]
        # Accurate human-readable classification for every album card:
        # 'Album • 3 of 14 tracks' / 'Album • 1 track in library' / 'Single'.
        for al in albums.values():
            if al["kind"] == "single":
                al["kind_label"] = "Single"
            elif al["total_tracks"] and al["total_tracks"] > 1:
                al["kind_label"] = f"Album • {al['tracks_in_library']} of {al['total_tracks']} tracks"
            else:
                n = al["tracks_in_library"]
                al["kind_label"] = f"Album • {n} track{'s' if n != 1 else ''} in library"
        return {
            "artists": sorted(artists.values(), key=lambda x: -x["track_count"]),
            "albums": sorted(
                albums.values(),
                key=lambda x: (x["artist"].casefold(), x["album"].casefold()),
            ),
            "tracks": tracks,
        }


@app.get("/playlists")
def get_playlists():
    with get_db() as conn:
        playlists = conn.execute(
            "SELECT id, name, created_at FROM playlists ORDER BY name COLLATE NOCASE"
        ).fetchall()
        result = []
        for playlist in playlists:
            rows = conn.execute(
                """SELECT pi.track_id, pi.position, mf.*, mi.title AS media_title,
                          mi.artist AS album_artist, mi.album
                   FROM playlist_items pi
                   JOIN media_files mf ON mf.id = pi.track_id
                   JOIN media_items mi ON mi.id = mf.media_id
                   WHERE pi.playlist_id = ?
                   ORDER BY pi.position, pi.added_at""",
                (playlist["id"],),
            ).fetchall()
            result.append(
                {
                    "id": playlist["id"],
                    "name": playlist["name"],
                    "created_at": playlist["created_at"],
                    "tracks": [
                        {
                            "track_id": row["track_id"],
                            "position": row["position"],
                            "title": row["title"],
                            "artist": row["artist"] or row["album_artist"] or "Unknown Artist",
                            "album": row["album"] or "Singles",
                            "media_id": row["media_id"],
                            "media_title": row["media_title"],
                            "duration_sec": row["duration_sec"] or 0,
                        }
                        for row in rows
                    ],
                }
            )
        return result


@app.post("/playlists")
def create_playlist(payload: dict = Body(...)):
    name = str(payload.get("name") or "").strip()
    if not name:
        raise HTTPException(status_code=400, detail="Playlist name is required")
    try:
        with get_db() as conn:
            cursor = conn.execute("INSERT INTO playlists (name) VALUES (?)", (name,))
            conn.commit()
            playlist_id = cursor.lastrowid
    except sqlite3.IntegrityError as exc:
        raise HTTPException(status_code=409, detail="A playlist with that name already exists") from exc
    return {"ok": True, "id": playlist_id, "name": name, "tracks": []}


@app.post("/playlists/{playlist_id}/items")
def add_playlist_items(playlist_id: int, payload: dict = Body(...)):
    track_ids = payload.get("track_ids")
    if track_ids is None:
        track_ids = [payload.get("track_id")]
    if not isinstance(track_ids, list) or not track_ids:
        raise HTTPException(status_code=400, detail="Provide track_id or a non-empty track_ids list")
    try:
        normalized_ids = [int(track_id) for track_id in track_ids]
    except (TypeError, ValueError) as exc:
        raise HTTPException(status_code=400, detail="Track IDs must be integers") from exc

    with get_db() as conn:
        if not conn.execute("SELECT 1 FROM playlists WHERE id = ?", (playlist_id,)).fetchone():
            raise HTTPException(status_code=404, detail="Playlist not found")
        for track_id in normalized_ids:
            track = conn.execute(
                """SELECT 1 FROM media_files mf JOIN media_items mi ON mi.id = mf.media_id
                   WHERE mf.id = ? AND mi.media_type = 'music'""",
                (track_id,),
            ).fetchone()
            if not track:
                raise HTTPException(status_code=404, detail=f"Music track {track_id} not found")
        position = conn.execute(
            "SELECT COALESCE(MAX(position), -1) + 1 FROM playlist_items WHERE playlist_id = ?",
            (playlist_id,),
        ).fetchone()[0]
        for track_id in normalized_ids:
            conn.execute(
                """INSERT OR IGNORE INTO playlist_items (playlist_id, track_id, position)
                   VALUES (?, ?, ?)""",
                (playlist_id, track_id, position),
            )
            position += 1
        conn.commit()
        count = conn.execute(
            "SELECT COUNT(*) FROM playlist_items WHERE playlist_id = ?", (playlist_id,)
        ).fetchone()[0]
    return {"ok": True, "playlist_id": playlist_id, "track_count": count}


@app.delete("/playlists/{playlist_id}/items/{track_id}")
def remove_playlist_item(playlist_id: int, track_id: int):
    with get_db() as conn:
        row = conn.execute(
            "SELECT position FROM playlist_items WHERE playlist_id = ? AND track_id = ?",
            (playlist_id, track_id),
        ).fetchone()
        if not row:
            raise HTTPException(status_code=404, detail="Playlist track not found")
        removed_position = row["position"]
        conn.execute(
            "DELETE FROM playlist_items WHERE playlist_id = ? AND track_id = ?",
            (playlist_id, track_id),
        )
        conn.execute(
            """UPDATE playlist_items SET position = position - 1
               WHERE playlist_id = ? AND position > ?""",
            (playlist_id, removed_position),
        )
        conn.commit()
    return {"ok": True}

@app.get("/poster/file/{file_id}")
def get_track_art(file_id: int):
    """Per-song cover art (posters/music_file_{id}.jpg)."""
    with get_db() as conn:
        row = conn.execute("SELECT cover_path FROM media_files WHERE id = ?", (file_id,)).fetchone()
    if row and row["cover_path"] and os.path.exists(row["cover_path"]):
        return FileResponse(row["cover_path"])
    raise HTTPException(status_code=404, detail="Track art not found")

@app.get("/poster/artist/{media_id}")
def get_artist_photo(media_id: int):
    """Artist portrait (posters/artist_{id}.jpg), falling back to the item cover."""
    with get_db() as conn:
        row = conn.execute(
            "SELECT artist_photo_path, cover_path FROM media_items WHERE id = ?", (media_id,)
        ).fetchone()
    for p in (row["artist_photo_path"], row["cover_path"]) if row else ():
        if p and os.path.exists(p):
            return FileResponse(p)
    raise HTTPException(status_code=404, detail="Artist photo not found")

# ------------------------- v4: Shuffle / Surprise Me -------------------------

@app.get("/shuffle")
def shuffle_pick(media_type: str | None = None, unwatched_only: bool = False):
    """Surprise Me: a random online title; series resolve to their next unwatched episode."""
    with get_db() as conn:
        query = "SELECT * FROM media_items WHERE media_type IN ('movie', 'series')"
        params: list = []
        if media_type == "anime":
            query += " AND category = 'Anime'"
        elif media_type in ("movie", "series"):
            query += " AND media_type = ?"
            params.append(media_type)
            query += " AND category != 'Anime'"
        if unwatched_only:
            query += " AND is_watched = 0"
        rows = conn.execute(query, params).fetchall()
        online = [r for r in rows if os.path.exists(r["folder_path"].split("::")[0])]
        if not online:
            raise HTTPException(status_code=404, detail="Nothing available to shuffle")
        item = random.choice(online)

        if item["media_type"] == "series":
            files = conn.execute(
                """SELECT * FROM media_files WHERE media_id = ?
                   ORDER BY season ASC, track_or_ep ASC""",
                (item["id"],),
            ).fetchall()
            online_files = [f for f in files if os.path.exists(f["file_path"])]
            if not online_files:
                raise HTTPException(status_code=404, detail="Drive disconnected")
            resumed = [f for f in online_files if f["position_sec"] > 15 and not f["is_watched"]]
            unwatched = [f for f in online_files if not f["is_watched"]]
            pool = resumed or unwatched or online_files
            file_row = random.choice(pool) if unwatched_only else (resumed or random.choice(online_files))
        else:
            file_rows = conn.execute(
                "SELECT * FROM media_files WHERE media_id = ?", (item["id"],)
            ).fetchall()
            file_row = next((f for f in file_rows if os.path.exists(f["file_path"])), None)
            if file_row is None:
                raise HTTPException(status_code=404, detail="Drive disconnected")

        return {"item": serialize_item(item), "file": _file_payload(file_row)}

# ------------------------- v4: Duplicate detector -------------------------

RES_RE = re.compile(r"(2160p|1080p|720p|480p)", re.IGNORECASE)
CODEC_RE = re.compile(r"(x265|x264|h\.?265|h\.?264|hevc|avc)", re.IGNORECASE)

def _quality_of(raw_filename: str, size: int | None) -> dict:
    m = RES_RE.search(raw_filename)
    codec_m = CODEC_RE.search(raw_filename)
    codec = codec_m.group(1).lower() if codec_m else ""
    codec = {"h.265": "x265", "h265": "x265", "hevc": "x265", "h.264": "x264", "h264": "x264", "avc": "x264"}.get(codec, codec)
    if size and size >= 1024 ** 3:
        size_label = f"{size / 1024 ** 3:.1f} GB"
    else:
        size_label = f"{(size or 0) / 1024 ** 2:.0f} MB"
    return {
        "resolution": m.group(1).lower() if m else "",
        "codec": codec,
        "size_label": size_label,
        "size_bytes": size,
    }

def _norm_title(t: str) -> str:
    """Fold a title for duplicate matching: lowercase, strip punctuation/articles."""
    t = re.sub(r"[^a-z0-9 ]+", " ", (t or "").lower())
    t = re.sub(r"\s+", " ", t).strip()
    for art in ("the ", "a ", "an "):
        if t.startswith(art):
            t = t[len(art):]
    return t

_RES_RANK = {"2160p": 5, "4k": 5, "1440p": 4, "1080p": 3, "720p": 2, "576p": 1, "480p": 1}

def _res_rank(res: str) -> int:
    return _RES_RANK.get((res or "").lower(), 0)

def _dupe_entry(kind: str, it, f) -> dict:
    q = _quality_of(f["raw_filename"], f["file_size"])
    return {
        "kind": kind,
        "file_id": f["id"],
        "media_id": it["id"],
        "label": it["title"] + (f" ({it['year']})" if it["year"] else ""),
        "raw_filename": f["raw_filename"],
        "file_path": f["file_path"],
        "drive_letter": (os.path.splitdrive(f["file_path"])[0] or "?").replace(":", ""),
        "drive": (os.path.splitdrive(f["file_path"])[0] or "?") + "\\",
        "resolution": q["resolution"],
        "codec": q["codec"],
        "file_size_bytes": f["file_size"],
        "size_label": q["size_label"],
        "size_bytes": f["file_size"],
        "is_online": os.path.exists(f["file_path"]),
        "ignored": bool(f["duplicate_ignored"]),
    }

@app.get("/duplicates")
def get_duplicates():
    """Groups that share a normalized (title, year, media_type) across folders, or
    duplicate episodes of the same series (same media_id, season, episode number).
    Each entry carries is_best_quality (highest resolution, then file size)."""
    with get_db() as conn:
        rows = conn.execute("""
            SELECT mi.*, mi.id AS media_id, mf.id AS file_id, mf.raw_filename, mf.file_path, mf.file_size,
                   mf.duplicate_ignored, mf.season, mf.track_or_ep
            FROM media_items mi
            JOIN media_files mf ON mf.media_id = mi.id
            WHERE (mf.duplicate_ignored IS NULL OR mf.duplicate_ignored = 0)
            ORDER BY mi.id, mf.id
        """).fetchall()

        groups: dict = {}
        for r in rows:
            if r["track_or_ep"] and r["track_or_ep"] > 0 and r["media_type"] in ("series", "anime"):
                key = ("ep", r["media_id"], r["season"], r["track_or_ep"])
            else:
                year = r["year"] or 0
                key = ("title", _norm_title(r["title"]), year, r["media_type"])
            groups.setdefault(key, []).append(r)

        out = []
        for key, members in groups.items():
            if len(members) < 2:
                continue
            entries = [_dupe_entry(key[0], m, m) for m in members]
            # Best = highest resolution rank, tie-break on larger file size
            best = max(entries, key=lambda e: (_res_rank(e["resolution"]), e["file_size_bytes"] or 0))
            for e in entries:
                e["is_best_quality"] = e is best
            label = members[0]["title"] + (f" ({members[0]['year']})" if members[0]["year"] else "")
            if key[0] == "ep":
                label = f"{members[0]['title']} S{key[2]:02d}E{key[3]:02d}"
            out.append({"kind": key[0], "label": label, "entries": entries})
        out.sort(key=lambda g: g["label"].lower())
        return out

@app.delete("/duplicates/item")
def delete_duplicate_item(payload: dict = Body(...)):
    """Body: {\"file_id\": int, \"delete_from_disk\": bool}. Removes one duplicate file."""
    fid = payload.get("file_id")
    delete_from_disk = bool(payload.get("delete_from_disk", True))
    with get_db() as conn:
        row = conn.execute("SELECT file_path FROM media_files WHERE id = ?", (fid,)).fetchone()
        if not row:
            raise HTTPException(status_code=404, detail="File not found")
        if delete_from_disk:
            try:
                if os.path.exists(row["file_path"]):
                    os.remove(row["file_path"])
            except OSError as e:
                raise HTTPException(status_code=500, detail=f"Could not delete {row['file_path']}: {e}")
        conn.execute("DELETE FROM media_files WHERE id = ?", (fid,))
        conn.execute("DELETE FROM media_items WHERE id NOT IN (SELECT DISTINCT media_id FROM media_files)")
        conn.commit()
    return {"ok": True}

@app.post("/duplicates/keep-best")
def duplicates_keep_best(payload: dict = Body(...)):
    """Body: {\"file_ids\": [int], \"delete_others\": bool}. Keeps the highest-quality
    copy; others are marked ignored (or deleted from disk when delete_others)."""
    file_ids = payload.get("file_ids") or []
    delete_others = bool(payload.get("delete_others", False))
    with get_db() as conn:
        cands = []
        for fid in file_ids:
            f = conn.execute("SELECT * FROM media_files WHERE id = ?", (fid,)).fetchone()
            if f:
                q = _quality_of(f["raw_filename"], f["file_size"])
                cands.append((_res_rank(q["resolution"]), f["file_size"] or 0, f["id"], f))
        if not cands:
            raise HTTPException(status_code=404, detail="No files found")
        best_id = max(cands)[2]
        removed = 0
        for rank, size, fid, f in cands:
            if fid == best_id:
                continue
            if delete_others:
                try:
                    if os.path.exists(f["file_path"]):
                        os.remove(f["file_path"])
                except OSError as e:
                    raise HTTPException(status_code=500, detail=f"Could not delete {f['file_path']}: {e}")
                conn.execute("DELETE FROM media_files WHERE id = ?", (fid,))
            else:
                conn.execute("UPDATE media_files SET duplicate_ignored = 1 WHERE id = ?", (fid,))
            removed += 1
        conn.execute("DELETE FROM media_items WHERE id NOT IN (SELECT DISTINCT media_id FROM media_files)")
        conn.commit()
    return {"ok": True, "kept_file_id": best_id, "removed": removed}

@app.post("/duplicates/resolve")
def resolve_duplicates(payload: dict = Body(...)):
    """Body: {"keep_file_id": int, "delete_file_ids": [int], "delete_from_disk": bool}.
    delete_from_disk=false just marks the copies as ignored (Keep Both)."""
    keep_id = payload.get("keep_file_id")
    delete_ids = payload.get("delete_file_ids") or []
    delete_from_disk = bool(payload.get("delete_from_disk", False))
    removed = 0
    with get_db() as conn:
        for fid in delete_ids:
            if fid == keep_id:
                continue
            row = conn.execute("SELECT file_path FROM media_files WHERE id = ?", (fid,)).fetchone()
            if not row:
                continue
            if delete_from_disk:
                try:
                    if os.path.exists(row["file_path"]):
                        os.remove(row["file_path"])
                except OSError as e:
                    raise HTTPException(status_code=500, detail=f"Could not delete {row['file_path']}: {e}")
                conn.execute("DELETE FROM media_files WHERE id = ?", (fid,))
            else:
                conn.execute("UPDATE media_files SET duplicate_ignored = 1 WHERE id = ?", (fid,))
            removed += 1
        # Clean up items that just lost their last file
        conn.execute(
            "DELETE FROM media_items WHERE id NOT IN (SELECT DISTINCT media_id FROM media_files)"
        )
        conn.commit()
    return {"ok": True, "removed": removed, "deleted_from_disk": delete_from_disk}

# ------------------------- v4: Smart batch subtitle fetch -------------------------

batch_state = {"running": False, "done": 0, "total": 0}

def _needs_subs(f) -> bool:
    p = Path(f["file_path"])
    if not os.path.exists(p):
        return False  # offline drive — skip
    if f["has_embedded_subs"]:
        return False  # .mkv already carries inbuilt subs
    return not list(p.parent.glob(f"{p.stem}*.srt")) and not list(p.parent.glob(f"{p.stem}*.vtt"))

def _batch_worker(rows: list, limit: int):
    global batch_state
    batch_state.update(running=True, done=0, total=len(rows))
    try:
        for r in rows[:limit]:
            video = Path(r["file_path"])
            try:
                params = urllib.parse.urlencode({"query": video.stem, "languages": "en"})
                req = urllib.request.Request(
                    f"https://api.opensubtitles.com/api/v1/subtitles?{params}",
                    headers={"Api-Key": os_api_key(), "User-Agent": "Mediabox v4.0", "Accept": "application/json"},
                )
                with urllib.request.urlopen(req, timeout=10) as resp:
                    data = json.loads(resp.read().decode("utf-8"))
                results = data.get("data") or []
                os_file_id = None
                for res in results:
                    for f in (res.get("attributes") or {}).get("files") or []:
                        os_file_id = f.get("file_id")
                        break
                    if os_file_id:
                        break
                if not os_file_id:
                    continue
                dl_req = urllib.request.Request(
                    "https://api.opensubtitles.com/api/v1/download",
                    data=json.dumps({"file_id": os_file_id}).encode("utf-8"),
                    headers={
                        "Api-Key": os_api_key(),
                        "User-Agent": "Mediabox v4.0",
                        "Content-Type": "application/json",
                        "Accept": "application/json",
                    },
                    method="POST",
                )
                with urllib.request.urlopen(dl_req, timeout=10) as resp:
                    link = json.loads(resp.read().decode("utf-8")).get("link")
                if link:
                    urllib.request.urlretrieve(link, video.parent / f"{video.stem}.en.srt")
            except Exception:
                pass
            finally:
                batch_state["done"] += 1
    finally:
        batch_state.update(running=False)

@app.post("/subtitles/batch-fetch")
def batch_fetch_subtitles(limit: int = 10):
    """Finds online videos with no local/embedded subs and downloads up to
    `limit` English .srt files from OpenSubtitles in a background thread."""
    if not os_api_key():
        raise HTTPException(status_code=400, detail="Set an OpenSubtitles API key in Settings first")
    if batch_state["running"]:
        return {"ok": True, "already_running": True, **batch_state}
    with get_db() as conn:
        rows = [r for r in conn.execute(
            """SELECT mf.* FROM media_files mf
               JOIN media_items mi ON mf.media_id = mi.id
               WHERE mi.media_type IN ('movie', 'series') AND mf.has_embedded_subs = 0"""
        ).fetchall() if _needs_subs(r)]
    if not rows:
        return {"ok": True, "queued": 0, **batch_state}
    threading.Thread(target=_batch_worker, args=(rows, max(1, limit)), daemon=True).start()
    return {"ok": True, "queued": min(len(rows), max(1, limit)), **batch_state}

# ------------------------- v4: Poster routes -------------------------

@app.get("/poster/{media_id}")
def get_poster(media_id: int, season: int | None = None, backdrop: bool = False):
    with get_db() as conn:
        row = conn.execute(
            "SELECT cover_path, backdrop_path, season_posters_json, anime_poster_path, anime_backdrop_path "
            "FROM media_items WHERE id = ?",
            (media_id,),
        ).fetchone()
    if not row:
        raise HTTPException(status_code=404, detail="Not found")
    backdrop_path = row["backdrop_path"] or row["anime_backdrop_path"]
    poster_path = row["cover_path"] or row["anime_poster_path"]
    if backdrop and backdrop_path and os.path.exists(backdrop_path):
        return FileResponse(backdrop_path)
    if season and row["season_posters_json"]:
        s_map = json.loads(row["season_posters_json"])
        s_path = s_map.get(str(season))
        if s_path and os.path.exists(s_path):
            return FileResponse(s_path)
    if poster_path and os.path.exists(poster_path):
        return FileResponse(poster_path)
    raise HTTPException(status_code=404, detail="Poster not found")

@app.get("/media/{media_id}/files")
def get_media_files(media_id: int):
    with get_db() as conn:
        rows = conn.execute(
            "SELECT * FROM media_files WHERE media_id = ? ORDER BY season ASC, track_or_ep ASC",
            (media_id,),
        ).fetchall()
        return [_file_payload(r) for r in rows]

def _file_payload(r) -> dict:
    d = dict(r)
    p = Path(d["file_path"])
    subs = []
    if p.parent.exists():
        subs = [s.name for s in p.parent.glob(f"{p.stem}*.srt")] + [s.name for s in p.parent.glob(f"{p.stem}*.vtt")]
    d["subtitles"] = subs
    return d

@app.post("/files/{file_id}/progress")
def update_progress(file_id: int, payload: dict = Body(...)):
    pos = float(payload.get("position_sec", 0))
    dur = float(payload.get("duration_sec", 0))
    auto_watched = 1 if (dur > 0 and (pos / dur) >= 0.88) else 0  # skip end credits
    with get_db() as conn:
        conn.execute(
            "UPDATE media_files SET position_sec = ?, duration_sec = ?, is_watched = MAX(is_watched, ?) WHERE id = ?",
            (pos, dur, auto_watched, file_id),
        )
        if auto_watched:
            row = conn.execute("SELECT media_id FROM media_files WHERE id = ?", (file_id,)).fetchone()
            if row:
                unwatched = conn.execute(
                    "SELECT COUNT(*) FROM media_files WHERE media_id = ? AND is_watched = 0", (row["media_id"],)
                ).fetchone()[0]
                if unwatched == 0:
                    conn.execute("UPDATE media_items SET is_watched = 1 WHERE id = ?", (row["media_id"],))
        conn.commit()
    return {"ok": True, "auto_watched": bool(auto_watched)}

@app.post("/media/{media_id}/flags")
def update_flags(media_id: int, payload: dict = Body(...)):
    with get_db() as conn:
        if "is_watched" in payload:
            val = int(payload["is_watched"])
            conn.execute("UPDATE media_items SET is_watched = ? WHERE id = ?", (val, media_id))
            # Cascade: marking a series watched marks every episode watched immediately;
            # unwatching also resets resume positions so progress bars clear.
            conn.execute("UPDATE media_files SET is_watched = ? WHERE media_id = ?", (val, media_id))
            if val == 0:
                conn.execute("UPDATE media_files SET position_sec = 0 WHERE media_id = ?", (media_id,))
        if "in_watchlist" in payload:
            conn.execute("UPDATE media_items SET in_watchlist = ? WHERE id = ?", (int(payload["in_watchlist"]), media_id))
        if "reminder_at" in payload:
            conn.execute("UPDATE media_items SET reminder_at = ? WHERE id = ?", (payload["reminder_at"], media_id))
        if "title" in payload and payload["title"].strip():
            conn.execute("UPDATE media_items SET title = ? WHERE id = ?", (payload["title"].strip(), media_id))
        conn.commit()
    return {"ok": True}


@app.delete("/media/{media_id}/reminder")
def remove_reminder(media_id: int):
    with get_db() as conn:
        result = conn.execute(
            "UPDATE media_items SET reminder_at = NULL WHERE id = ?", (media_id,)
        )
        if result.rowcount == 0:
            raise HTTPException(status_code=404, detail="Item not found")
        conn.commit()
    return {"ok": True}


@app.get("/still/{file_id}")
def get_episode_still(file_id: int):
    """Serves the cached TMDB episode still image for an episode file."""
    with get_db() as conn:
        row = conn.execute("SELECT still_path FROM media_files WHERE id = ?", (file_id,)).fetchone()
    if not row or not row["still_path"] or not os.path.exists(row["still_path"]):
        raise HTTPException(status_code=404, detail="Episode still not found")
    return FileResponse(row["still_path"])

VLC_PATHS = [
    r"C:\Program Files\VideoLAN\VLC\vlc.exe",
    r"C:\Program Files (x86)\VideoLAN\VLC\vlc.exe",
]

@app.post("/files/{file_id}/open-vlc")
def open_in_vlc(file_id: int):
    """Launches the file in the locally installed VLC media player."""
    with get_db() as conn:
        row = conn.execute("SELECT file_path FROM media_files WHERE id = ?", (file_id,)).fetchone()
    if not row:
        raise HTTPException(status_code=404, detail="Media file not found")
    file_path = row["file_path"]
    if not os.path.exists(file_path):
        raise HTTPException(status_code=503, detail="Drive disconnected or file missing")
    vlc = shutil.which("vlc") or next((p for p in VLC_PATHS if os.path.exists(p)), None)
    if not vlc:
        raise HTTPException(status_code=404, detail="VLC is not installed on this machine")
    subprocess.Popen([vlc, file_path])
    return {"ok": True}

@app.post("/media/{media_id}/rematch")
def rematch_media(media_id: int, payload: dict = Body(...)):
    query = payload.get("query", "").strip()
    year = payload.get("year")
    with get_db() as conn:
        row = conn.execute("SELECT media_type FROM media_items WHERE id = ?", (media_id,)).fetchone()
        if not row:
            raise HTTPException(status_code=404, detail="Item not found")
        match = tmdb_search(query, row["media_type"], int(year) if year else None)
        if not match:
            raise HTTPException(status_code=404, detail="No TMDB match found")
        conn.execute("UPDATE media_items SET title = ? WHERE id = ?", (query, media_id))
        enrich_video_item(conn, media_id, match["id"], row["media_type"], int(year) if year else None)
    return {"ok": True}


@app.get("/media/{media_id}/metadata-search")
def search_metadata_match(
    media_id: int, query: str, type: str, year: str | None = None
):
    if type not in ("tv", "movie"):
        raise HTTPException(status_code=400, detail="type must be tv or movie")
    if not query.strip():
        raise HTTPException(status_code=400, detail="query must not be empty")
    with get_db() as conn:
        item = conn.execute(
            "SELECT id, category FROM media_items WHERE id = ?", (media_id,)
        ).fetchone()
        if not item:
            raise HTTPException(status_code=404, detail="Item not found")
    parsed_year = int(year.strip()) if year and year.strip().isdigit() else None
    matches = tmdb_search_results(
        query.strip(), type, parsed_year, is_anime=item["category"] == "Anime"
    )
    return [
        {
            "tmdb_id": match["id"],
            "title": match.get("title") or match.get("name") or "",
            "year": (match.get("release_date") or match.get("first_air_date") or "")[:4] or None,
            "overview": match.get("overview") or "",
            "poster_preview": (
                f"https://image.tmdb.org/t/p/w342{match['poster_path']}"
                if match.get("poster_path")
                else None
            ),
            "media_type": type,
        }
        for match in matches
    ]


def _validate_image_bytes(contents: bytes) -> str:
    try:
        with Image.open(BytesIO(contents)) as image:
            image_format = image.format
            image.verify()
    except (OSError, ValueError, UnidentifiedImageError) as exc:
        raise HTTPException(
            status_code=400,
            detail="Poster must be a valid JPEG, PNG, or WebP image",
        ) from exc
    extensions = {"JPEG": ".jpg", "PNG": ".png", "WEBP": ".webp"}
    extension = extensions.get(image_format or "")
    if not extension:
        raise HTTPException(
            status_code=400, detail="Poster must be a JPEG, PNG, or WebP image"
        )
    return extension


async def _read_override_payload(request: Request) -> tuple[dict, bytes | None]:
    content_type = request.headers.get("content-type", "")
    if content_type.startswith("multipart/form-data"):
        form = await request.form()
        payload = dict(form)
        upload = form.get("image") or form.get("file")
        contents = (
            await upload.read(5 * 1024 * 1024 + 1)
            if hasattr(upload, "read")
            else None
        )
        return payload, contents
    try:
        payload = await request.json()
    except ValueError as exc:
        raise HTTPException(status_code=400, detail="Expected JSON or multipart form data") from exc
    if not isinstance(payload, dict):
        raise HTTPException(status_code=400, detail="Metadata override body must be an object")
    return payload, None


@app.post("/media/{media_id}/override-metadata")
async def override_metadata(media_id: int, request: Request):
    payload, uploaded_image = await _read_override_payload(request)
    with get_db() as conn:
        existing = conn.execute(
            "SELECT media_type, category FROM media_items WHERE id = ?", (media_id,)
        ).fetchone()
        if not existing:
            raise HTTPException(status_code=404, detail="Item not found")

        selected_type = payload.get("media_type") or (
            "movie" if existing["media_type"] == "movie" else "tv"
        )
        if selected_type not in ("tv", "movie"):
            raise HTTPException(status_code=400, detail="media_type must be tv or movie")
        db_type = "movie" if selected_type == "movie" else "series"
        tmdb_id = payload.get("tmdb_id")
        if tmdb_id not in (None, ""):
            try:
                tmdb_id = int(tmdb_id)
            except (TypeError, ValueError) as exc:
                raise HTTPException(status_code=400, detail="tmdb_id must be an integer") from exc
            if not enrich_video_item(conn, media_id, tmdb_id, db_type):
                raise HTTPException(status_code=502, detail="TMDb metadata could not be loaded")

        if uploaded_image is not None:
            if len(uploaded_image) > 5 * 1024 * 1024:
                raise HTTPException(status_code=413, detail="Poster upload exceeds 5 MB")
            _validate_image_bytes(uploaded_image)
            poster_path, poster_url = cache_artwork_bytes(
                uploaded_image, f"manual-override:{media_id}:{time.time_ns()}"
            )
            conn.execute(
                """UPDATE media_items SET cover_path = ?, poster_url = ?,
                   anime_poster_path = CASE WHEN ? THEN ? ELSE anime_poster_path END
                   WHERE id = ?""",
                (
                    poster_path,
                    poster_url,
                    existing["category"] == "Anime",
                    poster_path,
                    media_id,
                ),
            )
        elif payload.get("poster_url"):
            poster_url = str(payload["poster_url"])
            parsed_url = urllib.parse.urlparse(poster_url)
            if parsed_url.scheme != "https" or parsed_url.hostname not in (
                "image.tmdb.org",
                "cdn.myanimelist.net",
            ):
                raise HTTPException(status_code=400, detail="poster_url must use TMDb or Jikan artwork")
            try:
                poster_path, local_poster_url = cache_artwork_url(poster_url, "poster")
            except Exception as exc:
                raise HTTPException(status_code=502, detail="Could not fetch the selected poster") from exc
            conn.execute(
                """UPDATE media_items SET cover_path = ?, poster_url = ?,
                   anime_poster_path = CASE WHEN ? THEN ? ELSE anime_poster_path END
                   WHERE id = ?""",
                (
                    poster_path,
                    local_poster_url,
                    existing["category"] == "Anime",
                    poster_path,
                    media_id,
                ),
            )

        title = str(payload.get("title") or "").strip()
        if title:
            conn.execute("UPDATE media_items SET title = ? WHERE id = ?", (title, media_id))
        conn.execute(
            """UPDATE media_items SET media_type = ?,
               poster_version = MAX(COALESCE(poster_version, 0) + 1, ?)
               WHERE id = ?""",
            (db_type, int(time.time() * 1000), media_id),
        )
        conn.commit()
        updated = conn.execute(
            "SELECT poster_version FROM media_items WHERE id = ?", (media_id,)
        ).fetchone()
    return {"ok": True, "poster_version": updated["poster_version"]}


@app.get("/subtitles/{file_id}")
def get_subtitle_synced(file_id: int, filename: str, offset_sec: float = 0.0):
    """Serves a local .srt/.vtt file with live timestamp shifting (offset_sec) to fix out-of-sync subs."""
    with get_db() as conn:
        row = conn.execute("SELECT file_path FROM media_files WHERE id = ?", (file_id,)).fetchone()
    if not row:
        raise HTTPException(status_code=404, detail="File not found")
    sub_path = Path(row["file_path"]).parent / filename
    if not sub_path.exists():
        raise HTTPException(status_code=404, detail="Subtitle file not found")

    text = sub_path.read_text(encoding="utf-8", errors="replace")
    if abs(offset_sec) < 0.05:
        return PlainTextResponse(text)

    def shift_ts(match):
        h, m, s, sep, ms = int(match.group(1)), int(match.group(2)), int(match.group(3)), match.group(4), int(match.group(5))
        total_ms = max(0, int(((h * 3600 + m * 60 + s) * 1000 + ms) + (offset_sec * 1000)))
        nh, rem = divmod(total_ms, 3600000)
        nm, rem = divmod(rem, 60000)
        ns, nms = divmod(rem, 1000)
        # Preserve the original separator: SRT uses ',' and WebVTT uses '.'
        return f"{nh:02d}:{nm:02d}:{ns:02d}{sep}{nms:03d}"

    shifted = re.sub(r"(\d{2}):(\d{2}):(\d{2})([,.])(\d{3})", shift_ts, text)
    return PlainTextResponse(shifted)

@app.get("/spotlight")
def get_spotlight(type: str | None = None):
    """v7: Returns 7-10 rich items with valid backdrops, ratings, and synopses.
    Supports filtering by type: movie, series, anime, watchlist."""
    with get_db() as conn:
        query = """SELECT * FROM media_items 
                   WHERE (media_type IN ('movie', 'series') OR category = 'Anime')
                     AND backdrop_path IS NOT NULL 
                     AND rating > 0 
                     AND overview IS NOT NULL 
                     AND overview != ''"""
        params = []
        
        if type == "watchlist":
            query += " AND in_watchlist = 1"
        elif type:
            if type == "anime":
                query += " AND category = 'Anime'"
            else:
                query += " AND media_type = ?"
                params.append(type)
        
        query += " ORDER BY rating DESC, year DESC LIMIT 10"
        
        rows = conn.execute(query, params).fetchall()
        
        items = []
        for r in rows:
            item = serialize_item(r)
            # Ensure we have all required fields
            if not item.get("backdrop_path") or not item.get("rating") or not item.get("overview"):
                continue
            if not os.path.exists(item.get("backdrop_path") or ""):
                continue
            items.append(item)
        
        # If we don't have enough, try without the backdrop requirement
        if len(items) < 7:
            query2 = """SELECT * FROM media_items 
                        WHERE (media_type IN ('movie', 'series') OR category = 'Anime')
                          AND rating > 0 
                          AND (overview IS NOT NULL AND overview != '')"""
            params2 = []
            if type == "watchlist":
                query2 += " AND in_watchlist = 1"
            elif type:
                if type == "anime":
                    query2 += " AND category = 'Anime'"
                else:
                    query2 += " AND media_type = ?"
                    params2.append(type)
            query2 += " ORDER BY rating DESC, year DESC LIMIT 10"
            
            rows2 = conn.execute(query2, params2).fetchall()
            for r in rows2:
                item = serialize_item(r)
                if item.get("rating") and item.get("overview"):
                    items.append(item)
        
        # Take first 7-10 items
        items = items[:10]
        
        # Add franchise status for items with collections
        items = _annotate_franchises(items)
        
        return {
            "type": type or "all",
            "items": items,
            "count": len(items)
        }

@app.get("/subtitles/search")
def search_opensubtitles(query: str, language: str = "en"):
    if not os_api_key():
        return {"error": "Set an OpenSubtitles API key in Settings (or the OPENSUBTITLES_API_KEY env var)."}
    params = urllib.parse.urlencode({"query": query, "languages": language})
    req = urllib.request.Request(
        f"https://api.opensubtitles.com/api/v1/subtitles?{params}",
        headers={"Api-Key": os_api_key(), "User-Agent": "Mediabox v7.0", "Accept": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=10) as resp:
        return json.loads(resp.read().decode("utf-8"))

@app.post("/subtitles/{file_id}/download")
def download_opensubtitle(file_id: int, payload: dict = Body(...)):
    """Downloads an OpenSubtitles file_id directly beside the video file on disk."""
    if not os_api_key():
        raise HTTPException(status_code=400, detail="OpenSubtitles API key not configured (set it in Settings)")
    os_file_id = payload.get("os_file_id")
    with get_db() as conn:
        row = conn.execute("SELECT file_path FROM media_files WHERE id = ?", (file_id,)).fetchone()
    if not row:
        raise HTTPException(status_code=404, detail="Media file not found")

    req = urllib.request.Request(
        "https://api.opensubtitles.com/api/v1/download",
        data=json.dumps({"file_id": os_file_id}).encode("utf-8"),
        headers={
            "Api-Key": os_api_key(),
            "User-Agent": "Mediabox v4.0",
            "Content-Type": "application/json",
            "Accept": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=10) as resp:
        dl_data = json.loads(resp.read().decode("utf-8"))
    link = dl_data.get("link")
    if not link:
        raise HTTPException(status_code=502, detail="No download link returned")

    video_path = Path(row["file_path"])
    dest_srt = video_path.parent / f"{video_path.stem}.en.srt"
    urllib.request.urlretrieve(link, dest_srt)
    return {"ok": True, "saved_as": dest_srt.name}

@app.get("/stream/{file_id}")
def stream_media(file_id: int, request: Request):
    with get_db() as conn:
        row = conn.execute("SELECT file_path FROM media_files WHERE id = ?", (file_id,)).fetchone()
    if not row:
        raise HTTPException(status_code=404, detail="Media file not found")
    try:
        file_path = Path(row["file_path"]).resolve(strict=True)
    except (OSError, RuntimeError, ValueError) as exc:
        raise HTTPException(
            status_code=503, detail="Drive disconnected or file missing"
        ) from exc
    from scanner import discover_media_roots, discover_music_targets

    allowed_roots = {
        root.resolve()
        for root in (*discover_media_roots(), *discover_music_targets())
        if root.exists()
    }
    if not any(file_path.is_relative_to(root) for root in allowed_roots):
        raise HTTPException(status_code=404, detail="Media file is outside configured roots")
    if not file_path.is_file():
        raise HTTPException(status_code=503, detail="Drive disconnected or file missing")
    file_size = file_path.stat().st_size
    media_type, _ = mimetypes.guess_type(file_path)
    headers = {"Accept-Ranges": "bytes"}
    range_header = request.headers.get("range")
    if not range_header:
        return FileResponse(
            file_path,
            media_type=media_type or "application/octet-stream",
            headers=headers,
        )

    match = re.fullmatch(r"bytes=(\d*)-(\d*)", range_header.strip())
    if not match or (not match.group(1) and not match.group(2)):
        raise HTTPException(status_code=416, detail="Invalid byte range")
    start = int(match.group(1)) if match.group(1) else 0
    end = int(match.group(2)) if match.group(2) else file_size - 1
    if not match.group(1):
        start = max(0, file_size - int(match.group(2)))
        end = file_size - 1
    if start >= file_size or end < start:
        return StreamingResponse(
            iter(()),
            status_code=416,
            headers={"Content-Range": f"bytes */{file_size}", "Accept-Ranges": "bytes"},
        )
    end = min(end, file_size - 1)
    content_length = end - start + 1

    def read_range():
        with open(file_path, "rb") as media_file:
            media_file.seek(start)
            remaining = content_length
            while remaining:
                chunk = media_file.read(min(1024 * 1024, remaining))
                if not chunk:
                    break
                remaining -= len(chunk)
                yield chunk

    headers.update({
        "Content-Range": f"bytes {start}-{end}/{file_size}",
        "Content-Length": str(content_length),
    })
    return StreamingResponse(
        read_range(),
        status_code=206,
        media_type=media_type or "application/octet-stream",
        headers=headers,
    )
