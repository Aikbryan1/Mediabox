import difflib
import json
import os
import re
import urllib.parse
import urllib.request
from pathlib import Path
import urllib.error
from database import get_db, init_db
from artwork import cache_artwork_url, cache_database_artwork

def _load_backend_env() -> None:
    env_path = Path(__file__).parent / ".env"
    if not env_path.is_file():
        return
    for line in env_path.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#") or "=" not in stripped:
            continue
        key, value = stripped.split("=", 1)
        os.environ.setdefault(key.strip(), value.strip().strip("\"'"))


_load_backend_env()
TMDB_API_KEY = os.getenv("TMDB_API_KEY", "")
POSTERS_DIR = Path(__file__).parent / "posters"
POSTERS_DIR.mkdir(exist_ok=True)

# Live progress for the UI's Sync Metadata button / GET /sync-status
sync_state = {"running": False, "remaining": 0, "completed": 0}

ANIME_ORIGIN_CODES = {"JP", "KR", "CN"}

UNIVERSE_MAP = (
    {
        "key": "descendants",
        "name": "Descendants",
        "prefixes": ("descendants",),
        "exact": (),
        "expected_types": (),
    },
    {
        "key": "underworld",
        "name": "Underworld",
        "prefixes": ("underworld",),
        "exact": (),
        "expected_types": (),
    },
    {
        "key": "peaky-blinders",
        "name": "Peaky Blinders",
        "prefixes": ("peakyblinders",),
        "exact": ("theimmortalman",),
        "expected_types": ("movie", "series"),
    },
    {
        "key": "rocky-creed",
        "name": "Rocky / Creed",
        "prefixes": ("rocky", "creed"),
        "exact": (),
        "expected_types": (),
    },
    {
        "key": "alien",
        "name": "Alien",
        "prefixes": ("alien",),
        "exact": (),
        "expected_types": (),
    },
    {
        "key": "batman",
        "name": "Batman / The Dark Knight",
        "prefixes": ("batman", "thedarkknight"),
        "exact": (),
        "expected_types": (),
    },
    {
        "key": "28-days-later",
        "name": "28 Days / Years Later",
        "prefixes": ("28dayslater", "28yearslater"),
        "exact": (),
        "expected_types": (),
    },
    {
        "key": "x-men-deadpool",
        "name": "X-Men / Deadpool",
        "prefixes": ("xmen", "deadpool", "wolverine"),
        "exact": (),
        "expected_types": (),
    },
    {
        "key": "shrek-puss-in-boots",
        "name": "Shrek / Puss in Boots",
        "prefixes": ("shrek", "pussinboots"),
        "exact": (),
        "expected_types": (),
    },
)


def explicit_universe(title: str) -> dict | None:
    normalized = _norm_title(title)
    for universe in UNIVERSE_MAP:
        if normalized in universe["exact"] or any(
            normalized.startswith(prefix) for prefix in universe["prefixes"]
        ):
            return universe
    return None


TITLE_OVERRIDES = {
    "The Champions": ("The Champions", 2018),
    "I am a Doctor": ("I am a Doctor", 2026),
    "It's okay to not be okay": ("It's Okay to Not Be Okay", 2020),
    "The Mummy 1 Action": ("The Mummy", 1999),
    "The Mummy 2 Returns Action": ("The Mummy Returns", 2001),
    "The Mummy 4 Reboot Action": ("The Mummy", 2017),
}

def fetch_json(url: str) -> dict | None:
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "Mediabox/2.0"})
        with urllib.request.urlopen(req, timeout=10) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception as e:
        print(f"  [!] Request failed: {e}")
        return None

def download_img(url: str, dest: Path) -> str | None:
    if not url:
        return None


def _cache_artwork(url: str | None, kind: str) -> tuple[str | None, str | None]:
    if not url:
        return None, None
    try:
        return cache_artwork_url(url, kind)
    except (OSError, ValueError, urllib.error.URLError) as exc:
        print(f"  [!] Could not cache {kind} artwork from {url}: {exc}")
        return None, None
    try:
        urllib.request.urlretrieve(url, dest)
        return str(dest)
    except Exception:
        return None

def _norm_title(s: str) -> str:
    """Lowercase, strip punctuation/whitespace so 'Avatar: The Last Airbender'
    and 'avatar the last airbender' compare equal."""
    return "".join(c for c in s.lower() if c.isalnum()).strip()


_ANIME_QUERY_NOISE = re.compile(
    r"\[[^\]]*\]|\([^)]*\)|\{[^}]*\}|"
    r"\bS\d{1,2}\s*[-._ ]?E\d{1,3}(?:\s*[-~]\s*E?\d{1,3})?.*$|"
    r"\b(?:episode|ep)\s*\d{1,3}(?:\s*[-~]\s*\d{1,3})?.*$|"
    r"\b(?:\d{3,4}\s?p|4k|dual[\s._-]*audio|"
    r"bd(?:rip)?|blu[\s._-]*ray|web[\s._-]*(?:dl|rip)|hdtv|x264|x265|hevc|aac|"
    r"subsplease|erai[\s._-]*raws|judas|ember|animepahe|thenkiri|netnaija|"
    r"fzmovies|awafim|seriezloaded|nkiri|9jarocks|yts|funimation|crunchyroll)\b",
    re.IGNORECASE,
)


def clean_anime_query(title: str) -> str:
    title = _ANIME_QUERY_NOISE.sub(" ", title)
    title = re.sub(r"(?:\s+-\s+|\s+)\d{1,3}(?:[-~]\d{1,3})?\s*$", " ", title)
    title = re.sub(r"\b(?:19|20)\d{2}\b", " ", title)
    title = re.sub(r"[._]+", " ", title)
    return re.sub(r"\s+", " ", title).strip(" -(){}")


def tmdb_search(
    title: str, media_type: str, year: int | None = None, is_anime: bool = False
) -> dict | None:
    """Folder-aware TMDB lookup. The query is the exact parent series/movie
    folder name (+year when the folder carries one). Results are scored by
    normalized-name similarity so 'Avatar Seven Havens' never grabs
    'Avatar: The Last Airbender' or the 2009 'Avatar' movie's poster.
    
    v7: For anime, also searches /search/multi as fallback and prioritizes TV results."""
    if title in TITLE_OVERRIDES:
        title, year = TITLE_OVERRIDES[title]
    endpoint = "movie" if media_type == "movie" else "tv"
    query = clean_anime_query(title) if is_anime else title
    year_key = "year" if endpoint == "movie" else "first_air_date_year"

    def _search(q: str, y: int | None, search_endpoint: str = endpoint) -> list:
        params = {"api_key": TMDB_API_KEY, "query": q, "include_adult": "false"}
        if y:
            params[year_key] = str(y)
        data = fetch_json(f"https://api.themoviedb.org/3/search/{search_endpoint}?{urllib.parse.urlencode(params)}")
        return (data or {}).get("results", [])

    results = _search(query, year)
    if not results and year:
        results = _search(query, None)  # folder year may be off by one (release vs air date)
    if not results:
        # Retry without the trailing noise tokens (e.g. ' Show', ' Series')
        cleaned = query
        for token in (" series", " show", " action"):
            if cleaned.lower().endswith(token):
                cleaned = cleaned[: -len(token)].strip()
        if cleaned and cleaned.lower() != query.lower():
            results = _search(cleaned, year)
    
    # v7: For series/anime, also try multi-search as fallback
    if not results and media_type != "movie":
        multi_results = _search(query, year, "multi")
        # Filter to TV shows only
        results = [r for r in multi_results if r.get("media_type") == "tv"]
    
    if not results:
        return None

    target = _norm_title(query)
    # Score every candidate: exact normalized match wins outright, then the
    # closest name. A wrong-universe title can no longer win by popularity.
    def _score(r) -> float:
        name = r.get("title") or r.get("name") or ""
        base = difflib.SequenceMatcher(None, target, _norm_title(name)).ratio()
        # Strong bonus for a release year that agrees with the folder year
        date = (r.get("release_date") or r.get("first_air_date") or "")[:4]
        if year and date.isdigit():
            difference = abs(int(date) - year)
            if difference <= 1:
                base += 0.25
            elif difference >= 3:
                base -= min(0.35, difference * 0.05)
        return base

    results.sort(key=lambda r: (-_score(r), -(r.get("popularity") or 0)))
    best = results[0]
    if _score(best) < 0.42:
        print(f"  [!] Low-confidence TMDB match for '{title}' -> skipped ({best.get('title') or best.get('name')})")
        return None
    return best


def tmdb_search_results(
    query: str,
    media_type: str,
    year: int | None = None,
    is_anime: bool = False,
) -> list[dict]:
    """Return ranked TV/movie candidates for the metadata editor."""
    if is_anime:
        query = clean_anime_query(query)
    endpoint = "movie" if media_type == "movie" else "tv"
    year_key = "year" if endpoint == "movie" else "first_air_date_year"
    params = {"api_key": TMDB_API_KEY, "query": query, "include_adult": "false"}
    if year:
        params[year_key] = str(year)
    data = fetch_json(
        f"https://api.themoviedb.org/3/search/{endpoint}?{urllib.parse.urlencode(params)}"
    )
    results = (data or {}).get("results", [])
    if not results and year:
        params.pop(year_key, None)
        data = fetch_json(
            f"https://api.themoviedb.org/3/search/{endpoint}?{urllib.parse.urlencode(params)}"
        )
        results = (data or {}).get("results", [])
    target = _norm_title(query)
    results.sort(
        key=lambda r: (
            -difflib.SequenceMatcher(
                None, target, _norm_title(r.get("title") or r.get("name") or "")
            ).ratio(),
            -(r.get("popularity") or 0),
        )
    )
    return results[:10]


def enrich_anime_fallback(conn, item_id: int, title: str, year: int | None) -> bool:
    """Use Jikan's public API for anime that has no suitable TMDb match."""
    title = clean_anime_query(title)
    params = urllib.parse.urlencode({"q": title, "limit": 5, "sfw": "true"})
    data = fetch_json(f"https://api.jikan.moe/v4/anime?{params}")
    candidates = (data or {}).get("data", [])
    if not candidates:
        return False

    target = _norm_title(title)

    def candidate_similarity(entry: dict) -> float:
        names = [
            entry.get("title_english") or "",
            entry.get("title") or "",
            *(entry.get("title_synonyms") or []),
        ]
        return max(
            (
                difflib.SequenceMatcher(None, target, _norm_title(name)).ratio()
                for name in names
                if name
            ),
            default=0.0,
        )

    candidates.sort(
        key=lambda entry: (
            -candidate_similarity(entry),
            -(entry.get("year") or 0) if not year else -abs((entry.get("year") or year) - year),
        )
    )
    anime = candidates[0]
    match_year = anime.get("year") or year
    if candidate_similarity(anime) < 0.42:
        return False

    image = (
        anime.get("images", {}).get("jpg", {}).get("large_image_url")
        or anime.get("images", {}).get("webp", {}).get("large_image_url")
    )
    poster, poster_url = _cache_artwork(image, "poster")
    if not poster:
        return False
    backdrop_image = (
        anime.get("trailer", {}).get("images", {}).get("maximum_image_url")
        or image
    )
    backdrop, backdrop_url = _cache_artwork(backdrop_image, "backdrop")
    conn.execute(
        """UPDATE media_items SET
           cover_path = ?, anime_poster_path = ?, poster_url = ?,
           backdrop_path = COALESCE(?, backdrop_path),
           anime_backdrop_path = COALESCE(?, anime_backdrop_path),
           backdrop_url = COALESCE(?, backdrop_url),
           overview = ?, rating = ?, year = COALESCE(year, ?),
           episode_count = COALESCE(?, episode_count),
           metadata_source = 'jikan', category = 'Anime'
           WHERE id = ?""",
        (
            poster,
            poster,
            poster_url,
            backdrop,
            backdrop,
            backdrop_url,
            anime.get("synopsis") or "",
            anime.get("score") or 0,
            match_year,
            anime.get("episodes"),
            item_id,
        ),
    )
    conn.commit()
    return True


def enrich_video_item(conn, item_id: int, tmdb_id: int, media_type: str, fallback_year: int | None = None):
    endpoint = "movie" if media_type == "movie" else "tv"
    append = "credits,keywords,release_dates,content_ratings,recommendations"
    details = fetch_json(f"https://api.themoviedb.org/3/{endpoint}/{tmdb_id}?api_key={TMDB_API_KEY}&append_to_response={append}")
    if not details:
        return False

    poster, poster_url = _cache_artwork(
        f"https://image.tmdb.org/t/p/w342{details['poster_path']}"
        if details.get("poster_path")
        else None,
        "poster",
    )
    backdrop, backdrop_url = _cache_artwork(
        f"https://image.tmdb.org/t/p/w780{details['backdrop_path']}"
        if details.get("backdrop_path")
        else None,
        "backdrop",
    )

    overview = details.get("overview", "")
    rating = round(float(details.get("vote_average", 0.0)), 1)
    rel_date = details.get("release_date") or details.get("first_air_date") or ""
    year = int(rel_date[:4]) if len(rel_date) >= 4 else fallback_year

    genres = [g["name"] for g in details.get("genres", [])]
    countries = details.get("production_countries", [])
    country = countries[0]["name"] if countries else ""
    studios = [s["name"] for s in details.get("production_companies", [])[:5]]

    kw_block = details.get("keywords", {})
    kw_list = kw_block.get("keywords") or kw_block.get("results") or []
    tags = [k["name"] for k in kw_list[:15]]

    credits = details.get("credits", {})
    directors = [c["name"] for c in credits.get("crew", []) if c.get("job") == "Director"]
    if not directors and details.get("created_by"):
        directors = [c["name"] for c in details["created_by"]]
    director = ", ".join(directors[:2])

    cast_list = [
        {
            "name": c["name"],
            "character": c.get("character", ""),
            "profile": f"https://image.tmdb.org/t/p/w185{c['profile_path']}" if c.get("profile_path") else None,
        }
        for c in credits.get("cast", [])[:10]
    ]

    parental = ""
    if media_type == "movie":
        for entry in details.get("release_dates", {}).get("results", []):
            if entry.get("iso_3166_1") == "US":
                certs = [r["certification"] for r in entry.get("release_dates", []) if r.get("certification")]
                if certs:
                    parental = certs[0]
                    break
    else:
        for entry in details.get("content_ratings", {}).get("results", []):
            if entry.get("iso_3166_1") == "US" and entry.get("rating"):
                parental = entry["rating"]
                break

    collection = details.get("belongs_to_collection")
    collection_name = collection["name"] if collection else None
    collection_id = collection.get("id") if collection else None
    
    # v7: full franchise part list with real TMDB collection ID
    collection_parts_json = None
    if collection and collection_id:
        cdata = fetch_json(
            f"https://api.themoviedb.org/3/collection/{collection_id}?api_key={TMDB_API_KEY}"
        )
        if cdata:
            collection_parts_json = json.dumps(
                [
                    {
                        "title": p.get("title") or p.get("name") or "",
                        "release_date": p.get("release_date") or "",
                        "tmdb_id": p.get("id"),
                        "poster_path": (
                            _cache_artwork(
                                f"https://image.tmdb.org/t/p/w342{p['poster_path']}",
                                "poster",
                            )[1]
                            if p.get("poster_path")
                            else None
                        ),
                    }
                    for p in cdata.get("parts", [])
                ]
            )

    # v6: official season count for 'x of y seasons' franchise badges
    seasons_total = 0
    if media_type == "series":
        seasons_total = sum(
            1 for s in details.get("seasons", []) if (s.get("season_number") or 0) > 0
        )

    recs = [
        r.get("title") or r.get("name")
        for r in details.get("recommendations", {}).get("results", [])[:12]
        if (r.get("title") or r.get("name"))
    ]

    # Exact release date + runtime for accurate sorting / 'Quick Watches' shelves
    release_date = details.get("release_date") or details.get("first_air_date") or ""
    runtime = details.get("runtime") or 0
    if not runtime and details.get("episode_run_time"):
        run_times = details["episode_run_time"]
        runtime = run_times[0] if isinstance(run_times, list) and run_times else 0

    # TMDB anime auto-promotion: animation produced in JP/KR/CN
    origin_codes = set(details.get("origin_country") or [])
    origin_codes |= {c.get("iso_3166_1", "") for c in countries}
    item_category = conn.execute(
        "SELECT category FROM media_items WHERE id = ?", (item_id,)
    ).fetchone()
    is_anime = (
        "Animation" in genres and bool(origin_codes & ANIME_ORIGIN_CODES)
    ) or bool(item_category and item_category["category"] == "Anime")
    universe = explicit_universe(
        conn.execute("SELECT title FROM media_items WHERE id = ?", (item_id,)).fetchone()["title"]
    )
    franchise_key = universe["key"] if universe else None
    related_universe = universe["name"] if universe else None
    if not collection_name and universe:
        collection_name = universe["name"]

    season_posters = {}
    if media_type == "series":
        for s in details.get("seasons", []):
            s_num = s.get("season_number", 0)
            if s_num > 0 and s.get("poster_path"):
                s_file = download_img(f"https://image.tmdb.org/t/p/w342{s['poster_path']}", POSTERS_DIR / f"{item_id}_s{s_num}.jpg")
                if s_file:
                    season_posters[str(s_num)] = s_file

    conn.execute(
        """UPDATE media_items SET
           tmdb_id = ?, cover_path = COALESCE(?, cover_path), backdrop_path = COALESCE(?, backdrop_path),
           overview = ?, rating = ?, year = COALESCE(year, ?), parental_rating = ?,
           genres = ?, tags = ?, country = ?, director = ?, studios = ?,
           cast_json = ?, collection_name = ?, collection_id = ?, collection_parts_json = ?,
           recommendations_json = ?, season_posters_json = ?,
           release_date = ?, runtime_min = ?, seasons_total = ?,
           poster_url = COALESCE(?, poster_url), backdrop_url = COALESCE(?, backdrop_url),
           popularity = ?, franchise_key = ?, related_universe = ?,
           anime_poster_path = CASE WHEN ? THEN COALESCE(?, anime_poster_path) ELSE anime_poster_path END,
           anime_backdrop_path = CASE WHEN ? THEN COALESCE(?, anime_backdrop_path) ELSE anime_backdrop_path END,
           metadata_source = 'tmdb',
           category = CASE WHEN ? THEN 'Anime' ELSE category END
           WHERE id = ?""",
        (
            tmdb_id, poster, backdrop, overview, rating, year, parental,
            json.dumps(genres), json.dumps(tags), country, director, json.dumps(studios),
            json.dumps(cast_list), collection_name, collection_id, collection_parts_json,
            json.dumps(recs), json.dumps(season_posters),
            release_date, int(runtime or 0), seasons_total,
            poster_url,
            backdrop_url,
            details.get("popularity"), franchise_key, related_universe,
            is_anime, poster, is_anime, backdrop, is_anime,
            item_id,
        ),
    )

    if media_type == "series":
        episode_count = conn.execute(
            "SELECT COUNT(*) FROM media_files WHERE media_id = ? AND season >= 1",
            (item_id,),
        ).fetchone()[0]
        conn.execute("UPDATE media_items SET episode_count = ? WHERE id = ?", (episode_count, item_id))
        conn.commit()
        update_episode_metadata(conn, item_id, tmdb_id)
        # v7: Compute missing episodes and seasons
        compute_missing_episodes(conn, item_id, tmdb_id, details)

    conn.commit()
    return True

def compute_missing_episodes(conn, item_id: int, tmdb_id: int, details: dict) -> None:
    """v7: Compare local episodes against TMDB expected counts and flag missing ones."""
    # Get all seasons from TMDB
    tmdb_seasons = {s.get("season_number"): s for s in details.get("seasons", []) if s.get("season_number") > 0}
    
    if not tmdb_seasons:
        return
    
    # Get local episodes per season
    local_files = conn.execute(
        "SELECT season, track_or_ep FROM media_files WHERE media_id = ? AND season >= 1",
        (item_id,)
    ).fetchall()
    
    local_episodes = {}
    for f in local_files:
        season = f["season"]
        ep_num = f["track_or_ep"]
        if season not in local_episodes:
            local_episodes[season] = set()
        if ep_num and ep_num > 0:
            local_episodes[season].add(ep_num)
    
    missing_seasons = []
    missing_episodes_list = []
    
    for season_num, season_data in tmdb_seasons.items():
        expected_episodes = season_data.get("episode_count") or 0
        if expected_episodes == 0:
            # Try to get episode count from the season details
            season_details = fetch_json(
                f"https://api.themoviedb.org/3/tv/{tmdb_id}/season/{season_num}?api_key={TMDB_API_KEY}"
            )
            if season_details:
                expected_episodes = len(season_details.get("episodes", []))
        
        if season_num not in local_episodes:
            if expected_episodes > 0:
                missing_seasons.append(season_num)
        else:
            local_eps = local_episodes[season_num]
            if expected_episodes > 0:
                missing_eps = [ep for ep in range(1, expected_episodes + 1) if ep not in local_eps]
                if missing_eps:
                    missing_episodes_list.append({
                        "season": season_num,
                        "missing_episodes": missing_eps,
                        "expected_count": expected_episodes,
                        "local_count": len(local_eps)
                    })
    
    # Build completion flag
    all_episodes_expected = sum(s.get("episode_count", 0) for s in tmdb_seasons.values())
    all_episodes_local = sum(len(eps) for eps in local_episodes.values())
    
    if all_episodes_expected > 0 and all_episodes_local >= all_episodes_expected:
        status = "complete"
        missing_items = []
    else:
        status = "partial"
        missing_items = []
        for ms in missing_seasons:
            missing_items.append(f"S{ms}")
        for me in missing_episodes_list:
            if len(me["missing_episodes"]) == me["expected_count"]:
                missing_items.append(f"S{me['season']}")
            else:
                eps_str = ", ".join(f"E{e}" for e in me["missing_episodes"][:5])
                if len(me["missing_episodes"]) > 5:
                    eps_str += f" +{len(me['missing_episodes']) - 5} more"
                missing_items.append(f"S{me['season']}: {eps_str}")
    
    completion_flag = json.dumps({
        "status": status,
        "missing_items": missing_items,
        "total_expected_episodes": all_episodes_expected,
        "total_local_episodes": all_episodes_local,
        "missing_seasons": missing_seasons,
        "missing_episodes": missing_episodes_list
    })
    
    missing_episodes_json = json.dumps(missing_episodes_list)
    
    conn.execute(
        """UPDATE media_items SET
           completion_flag = ?, missing_episodes_json = ?
           WHERE id = ?""",
        (completion_flag, missing_episodes_json, item_id)
    )

def update_episode_metadata(conn, item_id: int, tmdb_id: int):
    """Fetches official titles, synopses and still images for every indexed season.
    v7: Also caches anime posters and backdrops for anime items."""
    # Check if this is an anime item
    item_row = conn.execute("SELECT category FROM media_items WHERE id = ?", (item_id,)).fetchone()
    is_anime = item_row and item_row["category"] == "Anime" if item_row else False
    
    seasons = [
        r["season"]
        for r in conn.execute(
            "SELECT DISTINCT season FROM media_files WHERE media_id = ? AND season >= 1", (item_id,)
        ).fetchall()
    ]
    for s_num in seasons:
        data = fetch_json(f"https://api.themoviedb.org/3/tv/{tmdb_id}/season/{s_num}?api_key={TMDB_API_KEY}")
        if not data:
            continue
        for ep in data.get("episodes", []):
            ep_num = ep.get("episode_number")
            if ep_num is None:
                continue
            still = None
            if ep.get("still_path"):
                still = download_img(
                    f"https://image.tmdb.org/t/p/w300{ep['still_path']}",
                    POSTERS_DIR / f"{item_id}_s{s_num}e{ep_num}.jpg",
                )
            conn.execute(
                """UPDATE media_files SET episode_title = ?, episode_overview = ?,
                   still_path = COALESCE(?, still_path)
                   WHERE media_id = ? AND season = ? AND track_or_ep = ?""",
                (ep.get("name") or "", ep.get("overview") or "", still, item_id, s_num, ep_num),
            )
        conn.commit()
    
    # v7: For anime, ensure posters and backdrops are cached
    if is_anime:
        row = conn.execute("SELECT tmdb_id, cover_path, backdrop_path FROM media_items WHERE id = ?", (item_id,)).fetchone()
        if row and row["tmdb_id"]:
            # Re-fetch anime details to get poster and backdrop
            anime_details = fetch_json(f"https://api.themoviedb.org/3/tv/{row['tmdb_id']}?api_key={TMDB_API_KEY}")
            if anime_details:
                poster_path = anime_details.get("poster_path")
                backdrop_path = anime_details.get("backdrop_path")
                
                if poster_path and not row["cover_path"]:
                    poster_file = POSTERS_DIR / f"{item_id}.jpg"
                    downloaded = download_img(f"https://image.tmdb.org/t/p/w342{poster_path}", poster_file)
                    if downloaded:
                        conn.execute("UPDATE media_items SET cover_path = ?, anime_poster_path = ? WHERE id = ?",
                                    (downloaded, downloaded, item_id))
                
                if backdrop_path and not row["backdrop_path"]:
                    backdrop_file = POSTERS_DIR / f"{item_id}_bg.jpg"
                    downloaded = download_img(f"https://image.tmdb.org/t/p/w780{backdrop_path}", backdrop_file)
                    if downloaded:
                        conn.execute("UPDATE media_items SET backdrop_path = ?, anime_backdrop_path = ? WHERE id = ?",
                                    (downloaded, downloaded, item_id))
                
                conn.commit()

def sync_music_art(conn):
    """v4: per-song artwork (posters/music_file_{id}.jpg) + artist portraits
    (posters/artist_{id}.jpg) from the free iTunes Search API."""
    tracks = conn.execute(
        """SELECT mf.id, mf.title, mf.artist FROM media_files mf
           JOIN media_items mi ON mf.media_id = mi.id
           WHERE mi.media_type = 'music' AND mf.cover_path IS NULL"""
    ).fetchall()
    print(f"Fetching per-track art for {len(tracks)} songs...")
    for t in tracks:
        q = urllib.parse.urlencode({"term": f"{t['artist']} {t['title']}", "entity": "song", "limit": 1})
        data = fetch_json(f"https://itunes.apple.com/search?{q}")
        if data and data.get("results"):
            art_url = data["results"][0].get("artworkUrl100", "").replace("100x100bb", "600x600bb")
            saved = download_img(art_url, POSTERS_DIR / f"music_file_{t['id']}.jpg")
            if saved:
                conn.execute("UPDATE media_files SET cover_path = ? WHERE id = ?", (saved, t["id"]))
                conn.commit()
                print(f"  [+] Track art cached: {t['title']}")

    artists = conn.execute(
        """SELECT id, title, artist FROM media_items
           WHERE media_type = 'music' AND artist_photo_path IS NULL"""
    ).fetchall()
    print(f"Fetching artist portraits for {len(artists)} artists/albums...")
    for a in artists:
        saved = None
        q = urllib.parse.urlencode({"term": a["artist"] or a["title"], "entity": "song", "limit": 1})
        data = fetch_json(f"https://itunes.apple.com/search?{q}")
        if data and data.get("results"):
            art_url = data["results"][0].get("artworkUrl100", "").replace("100x100bb", "600x600bb")
            saved = download_img(art_url, POSTERS_DIR / f"artist_{a['id']}.jpg")
        if not saved:
            # Fallback: reuse the first track's cached cover as the artist photo
            first = conn.execute(
                """SELECT mf.cover_path FROM media_files mf
                   WHERE mf.media_id = ? AND mf.cover_path IS NOT NULL LIMIT 1""",
                (a["id"],),
            ).fetchone()
            if first and first["cover_path"]:
                dest = POSTERS_DIR / f"artist_{a['id']}.jpg"
                src = Path(first["cover_path"])
                if src.exists():
                    dest.write_bytes(src.read_bytes())
                    saved = str(dest)
        if saved:
            conn.execute("UPDATE media_items SET artist_photo_path = ? WHERE id = ?", (saved, a["id"]))
            conn.commit()
            print(f"  [+] Artist photo cached: {a['artist'] or a['title']}")

def _sync_one(conn, item) -> bool:
    is_anime = item["category"] == "Anime"
    match = tmdb_search(
        item["title"], item["media_type"], item["year"], is_anime=is_anime
    )
    if not match:
        if is_anime and enrich_anime_fallback(
            conn, item["id"], item["title"], item["year"]
        ):
            print(f"  [+] Anime fallback enriched: {item['title']}")
            return True
        print(f"  [-] No match: {item['title']}")
        return False
    ok = enrich_video_item(conn, item["id"], match["id"], item["media_type"], item["year"])
    if is_anime:
        row = conn.execute(
            "SELECT poster_url FROM media_items WHERE id = ?", (item["id"],)
        ).fetchone()
        if not ok or not row or not row["poster_url"]:
            ok = enrich_anime_fallback(
                conn, item["id"], item["title"], item["year"]
            ) or ok
    if ok:
        print(f"  [+] Enriched: {item['title']}")
    return ok

def sync_metadata():
    init_db()
    sync_state.update(running=True, remaining=0, completed=0)
    try:
        cache_database_artwork()
        with get_db() as conn:
            items = conn.execute(
                """SELECT id, title, media_type, year, category FROM media_items
                   WHERE media_type IN ('movie', 'series') AND tmdb_id IS NULL
                   AND (
                       COALESCE(metadata_source, '') != 'jikan'
                       OR poster_url IS NULL OR poster_url = ''
                   )"""
            ).fetchall()

            # Backfill: items enriched before v3 are missing release dates / episode stills
            stale = conn.execute(
                """SELECT id, title, tmdb_id, media_type, year FROM media_items
                   WHERE media_type IN ('movie', 'series') AND tmdb_id IS NOT NULL
                   AND (
                       COALESCE(metadata_source, '') != 'jikan'
                       OR poster_url IS NULL OR poster_url = ''
                   )
                   AND (
                       release_date IS NULL OR release_date = ''
                       OR (collection_name IS NOT NULL AND collection_id IS NULL)
                       OR (
                           collection_id IS NOT NULL
                           AND (
                               collection_parts_json IS NULL
                               OR instr(collection_parts_json, '"poster_path"') = 0
                           )
                       )
                       OR poster_url IS NULL OR poster_url = ''
                       OR backdrop_url IS NULL OR backdrop_url = ''
                   )"""
            ).fetchall()
            stale_series = conn.execute(
                """SELECT DISTINCT mi.id, mi.title, mi.tmdb_id FROM media_items mi
                   WHERE mi.media_type = 'series' AND mi.tmdb_id IS NOT NULL
                   AND EXISTS (SELECT 1 FROM media_files mf WHERE mf.media_id = mi.id AND mf.episode_title IS NULL)"""
            ).fetchall()

            total = len(items) + len(stale) + len(stale_series)
            # v4.1: artwork repair — poster/backdrop file deleted from posters\
            # (or never downloaded). Re-fetch by stored tmdb_id, no search call.
            broken = []
            for r in conn.execute(
                """SELECT id, cover_path, backdrop_path FROM media_items
                   WHERE media_type IN ('movie', 'series') AND tmdb_id IS NOT NULL
                   AND (
                       COALESCE(metadata_source, '') != 'jikan'
                       OR poster_url IS NULL OR poster_url = ''
                   )"""
            ).fetchall():
                cover_missing = not r["cover_path"] or not os.path.exists(r["cover_path"])
                bg_missing = not r["backdrop_path"] or not os.path.exists(r["backdrop_path"])
                if cover_missing or bg_missing:
                    broken.append(r["id"])
            # v4: count missing per-track art / artist photos in the progress badge
            missing_track_art = conn.execute(
                """SELECT COUNT(*) FROM media_files mf JOIN media_items mi ON mf.media_id = mi.id
                   WHERE mi.media_type = 'music' AND mf.cover_path IS NULL"""
            ).fetchone()[0]
            missing_artist_photos = conn.execute(
                "SELECT COUNT(*) FROM media_items WHERE media_type = 'music' AND artist_photo_path IS NULL"
            ).fetchone()[0]
            total += missing_track_art + missing_artist_photos
            total += len(broken)
            sync_state["remaining"] = total
            print(f"Syncing rich TMDB metadata for {total} items...")
            for item in items:
                _sync_one(conn, item)
                sync_state["completed"] += 1
                sync_state["remaining"] = max(0, sync_state["remaining"] - 1)

            # Re-fetch details by stored tmdb_id for release dates / runtime (no search needed)
            for item in stale:
                enrich_video_item(conn, item["id"], item["tmdb_id"], item["media_type"], item["year"])
                if item["media_type"] in ("movie", "series"):
                    row = conn.execute(
                        "SELECT category, poster_url FROM media_items WHERE id = ?",
                        (item["id"],),
                    ).fetchone()
                    if row and row["category"] == "Anime" and not row["poster_url"]:
                        enrich_anime_fallback(
                            conn, item["id"], item["title"], item["year"]
                        )
                sync_state["completed"] += 1
                sync_state["remaining"] = max(0, sync_state["remaining"] - 1)

            # Episode titles / stills for series enriched before v3
            for item in stale_series:
                update_episode_metadata(conn, item["id"], item["tmdb_id"])
                sync_state["completed"] += 1
                sync_state["remaining"] = max(0, sync_state["remaining"] - 1)

            # v4.1: re-download missing poster/backdrop art by stored tmdb_id
            for item_id in broken:
                row = conn.execute(
                    "SELECT tmdb_id, media_type, year FROM media_items WHERE id = ?", (item_id,)
                ).fetchone()
                if row:
                    enrich_video_item(conn, item_id, row["tmdb_id"], row["media_type"], row["year"])
                sync_state["completed"] += 1
                sync_state["remaining"] = max(0, sync_state["remaining"] - 1)

            sync_music_art(conn)
        cache_database_artwork()
    finally:
        sync_state.update(running=False, remaining=0)
    print("Mediabox v4 metadata sync complete.")

if __name__ == "__main__":
    sync_metadata()
