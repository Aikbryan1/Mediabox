import os
import json
import re
import sqlite3
import unicodedata
from pathlib import Path
from database import get_db, init_db
from music import artist_credit_display, music_dedupe_key, split_artist_credit

try:
    from mutagen import File as MutagenFile
except ImportError:
    MutagenFile = None

VIDEO_EXTS = {".mp4", ".mkv", ".avi", ".mov", ".webm"}
AUDIO_EXTS = {".mp3", ".flac", ".wav", ".m4a", ".aac", ".ogg"}
CATEGORIES = ["Live Action", "Animation", "Anime"]
ART_DIR = Path(__file__).parent / "posters"
ART_DIR.mkdir(exist_ok=True)

SEASON_RE = re.compile(r"^(?:s|season|se\s*s)\s*(\d+)$", re.IGNORECASE)
SPECIAL_FOLDER_RE = re.compile(
    r"^(?:specials?|ovas?|oads?|signs\s+of\s+(?:the\s+)?holy\s+war)$",
    re.IGNORECASE,
)
SEASON_EPISODE_RE = re.compile(
    r"\bS(?P<season>\d{1,2})[\s._-]*E(?P<episode>\d{1,3})\b",
    re.IGNORECASE,
)
MULTIPLIER_EPISODE_RE = re.compile(
    r"\b(?P<season>\d{1,2})x(?P<episode>\d{1,3})\b", re.IGNORECASE
)
EPISODE_ONLY_RE = re.compile(
    r"\b(?:episode|ep)\s*0*(?P<episode>\d{1,3})\b|"
    r"(?:^|[\s._-])E0*(?P<short_episode>\d{1,3})(?:[\s._-]|$)|"
    r"-\s*(?P<legacy_episode>\d{2,3})\s*(?:\[|\()",
    re.IGNORECASE,
)
TRACK_RE = re.compile(r"^(\d{1,3})[\s._-]+(.+)$")
NOISE_RE = re.compile(
    r"(\((?:19|20)\d{2}\).*|\b(?:19|20)\d{2}\b.*|S\d{2}E\d{2}.*|480p.*|720p.*|1080p.*|2160p.*|"
    r"BluRay.*|BRRip.*|WEBRip.*|WEB-DL.*|HDTV.*|x264.*|x265.*|HEVC.*|AAC.*|HVEC.*|"
    r"[\(\{](?:www\s*)?(?:NKIRI|THENKIRI|NetNaija|fzmovies|Awafim|SeriezLoaded)[^\)\}]*[\)\}]|"
    r"\{[^}]*\}|\[[^\]]*\]|\[9jaRocks.*|\[YTS.*)",
    re.IGNORECASE,
)

# Release-group / site tags that mark a file as anime even outside anime folders.
ANIME_TAG_RE = re.compile(
    r"(AnimePahe|\[SubsPlease\]|\[Erai-raws\]|\[Judas\]|\[EMBER\]|-\s*\d{2,3}\s*[\[\(])",
    re.IGNORECASE,
)
ANIME_FOLDER_RE = re.compile(r"(anime|donghua)", re.IGNORECASE)

# v7: Enhanced release tag stripping for anime filenames
ANIME_RELEASE_TAGS = re.compile(
    r"(?:\[|\(|\{)(?:1080p|720p|480p|2160p|4K|HD|SD|BluRay|BRRip|WEBRip|WEB-DL|"
    r"x264|x265|HEVC|AAC|HVEC|SubsPlease|Erai-raws|Judas|EMBER|AnimePahe|THENKIRI|"
    r"NetNaija|fzmovies|Awafim|SeriezLoaded|NKIRI|9jaRocks|YTS|FUNimation|Crunchyroll|"
    r"[A-Z]{2,4}(?:\d{2,4})?)[\])\}]",
    re.IGNORECASE,
)
ANIME_RELEASE_WORDS = re.compile(
    r"\b(?:\d{3,4}\s?p|4k|dual[\s._-]*audio|bd(?:rip)?|blu[\s._-]*ray|"
    r"web[\s._-]*(?:dl|rip)|webrip|hdtv|x264|x265|hevc|aac|hvec|"
    r"subsplease|erai[\s._-]*raws|judas|ember|animepahe|thenkiri|"
    r"netnaija|fzmovies|awafim|seriezloaded|nkiri|9jarocks|yts|"
    r"funimation|crunchyroll)\b",
    re.IGNORECASE,
)

# v4: edition tags stripped from titles so 'Underworld Extended Cut' matches 'Underworld'.
EDITION_RE = re.compile(
    r"\b(Extended Cut|Director'?s Cut|Directors Cut|Unrated(?:\s+Edition)?|Theatrical Cut|"
    r"Ultimate Edition|Remastered|Special Edition|Extended Edition|Collector'?s Edition)\b",
    re.IGNORECASE,
)

# v4: filename-based season detection for files sitting directly in a show's root
# folder (e.g. D:\The Champions with 'The Champions Season 5.mp4' style files).
SEASON_RANGE_RE = re.compile(r"seasons?\s*(\d+)\s*(?:-|–|to)\s*(\d+)", re.IGNORECASE)
SEASON_NUM_RE = re.compile(r"season\s*(\d+)", re.IGNORECASE)
SPECIAL_RE = re.compile(
    r"(specials?\b|ovas?\b|oads?\b|signs\s+of\s+(?:the\s+)?holy\s+war|"
    r"champions of the world)",
    re.IGNORECASE,
)

# v4: Matroska inbuilt-subtitle codec IDs (pure-python EBML sniff, first 64 KB).
MKV_SUB_IDS = [b"S_TEXT/UTF8", b"S_TEXT/ASS", b"S_TEXT/SSA", b"S_HDMV/PGS", b"S_VOBSUB"]


def detect_embedded_subs(path: Path) -> bool:
    """Returns True if an .mkv container carries inbuilt subtitle tracks."""
    if path.suffix.lower() != ".mkv":
        return False
    try:
        with open(path, "rb") as fh:
            head = fh.read(65536)
        return any(sub_id in head for sub_id in MKV_SUB_IDS)
    except OSError:
        return False

# v5: drive-letter immunity. Roots, standalone series and music targets are
# discovered dynamically across every mounted drive (D:--Z:) so a Windows
# letter shift (I:\\ -> H:\\) never orphans the library.
HOME_VIDEO_ROOT = Path("C:\\Users\\GREAT\\Videos")
HOME_MUSIC_ROOT = Path("C:\\Users\\GREAT\\Music")
STANDALONE_SERIES_NAMES = {
    "The Champions": "Animation",
    "Smallville": "Live Action",
}


def _mounted_drives() -> list[Path]:
    out = []
    for i in range(4, 26):  # D (4) .. Z (25)
        p = Path(f"{chr(65 + i)}:\\")
        try:
            if p.exists():
                out.append(p)
        except OSError:
            continue
    return out


def _config_extra_roots() -> list[Path]:
    """User-added roots from config.json ('extra_roots': ['E:\\Media', ...])."""
    try:
        import json
        cfg = Path(__file__).parent / "config.json"
        if cfg.exists():
            extra = json.loads(cfg.read_text(encoding="utf-8")).get("extra_roots") or []
            return [Path(p) for p in extra if p]
    except Exception:
        pass
    return []


def discover_media_roots() -> list[Path]:
    roots: list[Path] = []
    if HOME_VIDEO_ROOT.exists():
        roots.append(HOME_VIDEO_ROOT)
    roots.extend(_config_extra_roots())
    for drive in _mounted_drives():
        has_media = any((drive / d).is_dir() for d in ("Movies", "Series", "Music"))
        has_standalone = any((drive / name).is_dir() for name in STANDALONE_SERIES_NAMES)
        if (has_media or has_standalone) and drive not in roots:
            roots.append(drive)
    return roots


def discover_standalone_series() -> list[tuple[Path, str]]:
    out: list[tuple[Path, str]] = []
    for drive in _mounted_drives():
        for name, category in STANDALONE_SERIES_NAMES.items():
            p = drive / name
            if p.is_dir():
                out.append((p, category))
    return out


def discover_music_targets() -> list[Path]:
    targets: list[Path] = []
    if HOME_MUSIC_ROOT.exists():
        targets.append(HOME_MUSIC_ROOT)
    for drive in _mounted_drives():
        p = drive / "Music"
        if p.is_dir() and p not in targets:
            targets.append(p)
    return targets


def clean_title(raw_name: str) -> tuple[str, int | None]:
    year_match = re.search(r"\b((?:19|20)\d{2})\b", raw_name)
    year = int(year_match.group(1)) if year_match else None
    # Strip site prefixes and any run of leading [group] / {site} tags
    name = re.sub(r"^(?:AnimePahe_|\s*(?:\[[^\]]*\]|\{[^}]*\})\s*)+", "", raw_name, flags=re.IGNORECASE)
    name = NOISE_RE.sub("", name)
    # v7: Enhanced anime tag stripping - remove [1080p], [SubsPlease], etc.
    name = ANIME_RELEASE_TAGS.sub("", name)
    # v4: strip edition tags so 'Underworld Extended Cut' -> 'Underworld'
    name = EDITION_RE.sub("", name)
    name = re.sub(r"[._]+", " ", name).strip(" -(){}")
    return name, year

def clean_anime_title(raw_name: str) -> tuple[str, int | None]:
    """Strip fansub/release labels before metadata lookup while keeping the year."""
    year_match = re.search(r"\b((?:19|20)\d{2})\b", raw_name)
    year = int(year_match.group(1)) if year_match else None
    name = re.sub(
        r"\bS\d{1,2}\s*[-._ ]?E\d{1,3}(?:\s*[-~]\s*E?\d{1,3})?.*$",
        " ",
        raw_name,
        flags=re.IGNORECASE,
    )
    name = re.sub(r"\[[^\]]*\]|\([^)]*\)|\{[^}]*\}", " ", name)
    name = ANIME_RELEASE_TAGS.sub(" ", name)
    name = ANIME_RELEASE_WORDS.sub(" ", name)
    name = re.sub(r"(?:\s+-\s+|\s+)\d{1,3}(?:[-~]\d{1,3})?\s*$", " ", name)
    name = re.sub(r"\b(?:19|20)\d{2}\b", " ", name)
    name = EDITION_RE.sub("", name)
    name = re.sub(r"[._]+", " ", name)
    name = re.sub(r"\s+", " ", name).strip(" -(){}")
    return name, year


def detect_category(default: str, *path_parts: str) -> str:
    """Anime overrides the folder category when the path or filenames carry anime markers."""
    joined = " ".join(path_parts)
    if ANIME_FOLDER_RE.search(joined) or ANIME_TAG_RE.search(joined):
        return "Anime"
    return default


def parse_music_track(
    track_path: Path,
    fallback_artist: str | None = None,
    fallback_album: str | None = None,
) -> tuple[str, str, str, int, int, bytes | None, float]:
    """Parses 'SpotiDownloader.com - BIG PERFORMER - Blaqbonez.mp3' + embedded
    ID3 tags. Returns (song, artist, album, track_no, total_tracks, art_bytes)
    so albums vs singles can be classified from real tag data, never guessed
    from how many files happen to sit in the folder.
    
    v7: Also extracts embedded cover art (APIC in MP3, covr in M4A, pictures in FLAC)
    and falls back to folder images (cover.jpg, folder.jpg, front.png)."""
    stem = re.sub(r"^SpotiDownloader\.com\s*-\s*", "", track_path.stem, flags=re.IGNORECASE).strip()
    song_title = stem
    artist = fallback_artist or "Unknown Artist"
    album = fallback_album or ""
    track_no = 0
    total_tracks = 0
    art_bytes = None
    duration_sec = 0.0

    if " - " in stem and not fallback_artist:
        parts = [p.strip() for p in stem.split(" - ") if p.strip()]
        if len(parts) >= 2:
            song_title, artist = parts[0], parts[1]
    elif fallback_artist and song_title.lower().startswith(
        f"{fallback_artist.lower()} - "
    ):
        song_title = song_title[len(fallback_artist) + 3 :].strip()

    if MutagenFile is not None:
        try:
            audio = MutagenFile(track_path, easy=True)
            if audio:
                if audio.get("title"):
                    song_title = audio["title"][0]
                if audio.get("artist"):
                    artist = audio["artist"][0]
                if audio.get("album"):
                    album = audio["album"][0]
                # tracknumber tag is '3' or '3/14' — the '/14' is the real
                # album length straight from the ripper, even when only one
                # track of the album is in the library.
                tn = audio.get("tracknumber")
                if tn:
                    m = re.match(r"(\d+)\s*(?:/\s*(\d+))?", str(tn[0]))
                    if m:
                        track_no = int(m.group(1))
                        total_tracks = int(m.group(2)) if m.group(2) else 0
                if not total_tracks:
                    for key in ("tracktotal", "totaltracks"):
                        v = audio.get(key)
                        if v:
                            m = re.search(r"\d+", str(v[0]))
                            if m:
                                total_tracks = int(m.group(0))
                                break
            raw_audio = MutagenFile(track_path)
            if raw_audio and getattr(raw_audio, "info", None):
                duration_sec = float(getattr(raw_audio.info, "length", 0) or 0)
            if raw_audio and hasattr(raw_audio, "tags") and raw_audio.tags:
                for key in raw_audio.tags.keys():
                    if key.startswith("APIC"):
                        art_bytes = raw_audio.tags[key].data
                        break
                    if key == "covr":  # MP4/M4A cover
                        art_bytes = bytes(raw_audio.tags[key][0])
                        break
        except Exception:
            pass
    
    # v7: Fallback to folder images if no embedded art found
    if art_bytes is None:
        parent_folder = track_path.parent
        for fallback_name in ("cover.jpg", "folder.jpg", "front.png", "cover.png", "album.jpg"):
            fallback_path = parent_folder / fallback_name
            if fallback_path.exists():
                try:
                    art_bytes = fallback_path.read_bytes()
                    break
                except Exception:
                    pass
    
    return (
        song_title.strip(),
        artist.strip(),
        album.strip(),
        track_no,
        total_tracks,
        art_bytes,
        duration_sec,
    )


def extract_ep_info(filename: str, default_season: int = 1) -> tuple[int, int]:
    m = SEASON_EPISODE_RE.search(filename) or MULTIPLIER_EPISODE_RE.search(filename)
    if m:
        return int(m.group("season")), int(m.group("episode"))
    m = EPISODE_ONLY_RE.search(filename)
    if m:
        episode = (
            m.group("episode")
            or m.group("short_episode")
            or m.group("legacy_episode")
            or "0"
        )
        return default_season, int(episode)
    m = re.search(r"(?:^|[\s._-])(\d{1,3})$", filename)
    if not m:
        return default_season, 0
    return default_season, int(m.group(1))


def index_movie_file(conn, vid: Path, category: str, fallback_name: str | None = None):
    raw = fallback_name if fallback_name else vid.stem
    category = detect_category(category, str(vid.parent), raw)
    title, year = (
        clean_anime_title(raw) if category == "Anime" else clean_title(raw)
    )
    if not title:
        title = vid.stem
    drive = vid.drive.rstrip(":")
    conn.execute(
        """INSERT OR IGNORE INTO media_items (title, media_type, category, year, drive_letter, folder_path)
           VALUES (?, 'movie', ?, ?, ?, ?)""",
        (title, category, year, drive, str(vid)),
    )
    # Re-scan may re-classify (e.g. an anime release now sitting in a Live Action folder).
    # Title is refreshed too, unless the user renamed it in the UI: a stored title counts
    # as an automatic v3 title only if stripping edition tags from it yields the new clean.
    existing = conn.execute(
        "SELECT id, title FROM media_items WHERE folder_path = ?", (str(vid),)
    ).fetchone()
    if existing:
        stored = existing["title"] or ""
        stored_auto = EDITION_RE.sub("", stored).strip(" -(){}") == title
        if stored_auto or stored == title or stored == raw:
            conn.execute(
                "UPDATE media_items SET category = ?, title = ?, year = COALESCE(?, year) WHERE id = ?",
                (category, title, year, existing["id"]),
            )
        else:
            conn.execute("UPDATE media_items SET category = ? WHERE folder_path = ?", (category, str(vid)))
    media_id = existing["id"] if existing else conn.execute(
        "SELECT id FROM media_items WHERE folder_path = ?", (str(vid),)
    ).fetchone()["id"]
    conn.execute(
        """INSERT OR IGNORE INTO media_files (media_id, season, track_or_ep, title, raw_filename, file_path, file_size, has_embedded_subs)
           VALUES (?, 1, 1, ?, ?, ?, ?, ?)""",
        (media_id, title, vid.name, str(vid), vid.stat().st_size, 1 if detect_embedded_subs(vid) else 0),
    )


def index_series_folder(
    conn,
    folder: Path,
    category: str,
    *,
    video_files: list[Path] | None = None,
    title_override: str | None = None,
    folder_key: str | None = None,
):
    if not folder.exists():
        return
    # v7: For anime folders, use aggressive cleaning and parent folder name
    is_anime_folder = ANIME_FOLDER_RE.search(str(folder)) or any(
        ANIME_TAG_RE.search(f.name) for f in folder.glob("*.*") if f.suffix.lower() in VIDEO_EXTS
    )
    if is_anime_folder:
        category = "Anime"
    series_title = title_override or folder.name
    if is_anime_folder or category == "Anime":
        title, year = clean_anime_title(series_title)
    else:
        title, year = clean_title(series_title)
    drive = folder.drive.rstrip(":")
    category = detect_category(category, str(folder))
    media_folder = folder_key or str(folder)
    conn.execute(
        """INSERT OR IGNORE INTO media_items (title, media_type, category, year, drive_letter, folder_path)
           VALUES (?, 'series', ?, ?, ?, ?)""",
        (title, category, year, drive, media_folder),
    )
    conn.execute(
        "UPDATE media_items SET category = ? WHERE folder_path = ?",
        (category, media_folder),
    )
    media_id = conn.execute(
        "SELECT id FROM media_items WHERE folder_path = ?", (media_folder,)
    ).fetchone()["id"]

    if video_files is None:
        paths = [
            Path(root) / filename
            for root, _, filenames in os.walk(folder)
            for filename in filenames
            if Path(filename).suffix.lower() in VIDEO_EXTS
        ]
    else:
        paths = sorted(video_files)

    for p in paths:
        if p.suffix.lower() not in VIDEO_EXTS:
            continue
        root_path = p.parent
        folder_season = None
        for parent in p.parents:
            if parent == folder.parent:
                break
            if category == "Anime" and SPECIAL_FOLDER_RE.fullmatch(parent.name):
                folder_season = 0
                break
            season_match = SEASON_RE.fullmatch(parent.name)
            if season_match:
                folder_season = int(season_match.group(1))
                break
            if parent == folder:
                break
        in_show_root = root_path == folder

        if category == "Anime" and (
            "movies" in {part.casefold() for part in p.relative_to(folder).parts[:-1]}
            or re.search(r"(?:^|[\s._(-])movie(?:[\s._)-]|$)", p.stem, re.IGNORECASE)
        ):
            index_movie_file(conn, p, "Anime")
            continue
        has_subs = 1 if detect_embedded_subs(p) else 0
        season, ep_num, ep_title = folder_season, None, None
        is_anime_special = category == "Anime" and bool(
            re.search(
                r"(?:\bS00E\d{1,3}\b|\b(?:OVA|OAD|SPECIALS?|SP)\b|"
                r"signs\s+of\s+(?:the\s+)?holy\s+war)",
                p.stem,
                re.IGNORECASE,
            )
        )
        if is_anime_special:
            season = 0
        if in_show_root and folder_season is None:
            if SPECIAL_RE.search(p.stem) or is_anime_special:
                season, ep_title = 0, clean_title(p.stem)[0] or p.stem
            else:
                rng = SEASON_RANGE_RE.search(p.stem)
                num = SEASON_NUM_RE.search(p.stem)
                if rng:
                    season, ep_num = int(rng.group(1)), 0
                    ep_title = f"Seasons {rng.group(1)}\u2013{rng.group(2)} Full"
                elif num:
                    season, ep_num = int(num.group(1)), 0
                    ep_title = f"Season {season} Full"

        if ep_num is None:
            season, ep_num = extract_ep_info(
                p.stem, season if season is not None else 1
            )
            if season < 0:
                season = 0
            clean_ep = (
                f"S{season:02d}E{ep_num:02d}"
                if ep_num > 0
                else (
                    clean_anime_title(p.stem)[0]
                    if category == "Anime"
                    else clean_title(p.stem)[0]
                )
                or p.stem
            )
        else:
            clean_ep = ep_title or f"S{season:02d}E{ep_num:02d}"
        conn.execute(
            """INSERT OR IGNORE INTO media_files (media_id, season, track_or_ep, title, raw_filename, file_path, file_size, has_embedded_subs)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
            (
                media_id,
                season,
                ep_num,
                clean_ep,
                p.name,
                str(p),
                p.stat().st_size,
                has_subs,
            ),
        )


def _episode_series_title(stem: str, category: str) -> str:
    cleaned = SEASON_EPISODE_RE.sub(" ", stem)
    cleaned = MULTIPLIER_EPISODE_RE.sub(" ", cleaned)
    cleaned = EPISODE_ONLY_RE.sub(" ", cleaned)
    cleaned = re.sub(r"(?:^|[\s._-])\d{1,3}$", " ", cleaned)
    title, _ = (
        clean_anime_title(cleaned)
        if category == "Anime"
        else clean_title(cleaned)
    )
    return title.strip() or stem


def _video_category(root: Path, video: Path) -> str:
    parts = [part.casefold() for part in video.relative_to(root).parts[:-1]]
    joined = " ".join(parts + [video.stem])
    if ANIME_FOLDER_RE.search(joined) or ANIME_TAG_RE.search(joined):
        return "Anime"
    if "animation" in parts:
        return "Animation"
    return "Live Action"


def index_custom_media_root(conn, root: Path) -> None:
    """Scan arbitrary user-added folders without relying on Movies/Series naming."""
    if not root.is_dir():
        return

    video_paths = sorted(
        path
        for path in root.rglob("*")
        if path.is_file() and path.suffix.lower() in VIDEO_EXTS
    )
    marker_counts: dict[Path, int] = {}
    for path in video_paths:
        if EPISODE_ONLY_RE.search(path.stem):
            marker_counts[path.parent] = marker_counts.get(path.parent, 0) + 1

    series_groups: dict[tuple[str, str], tuple[Path, str, list[Path]]] = {}
    for path in video_paths:
        category = _video_category(root, path)
        relative_parts = path.relative_to(root).parts[:-1]
        season_folder = None
        for parent in path.parents:
            if parent == root.parent:
                break
            if SPECIAL_FOLDER_RE.fullmatch(parent.name):
                season_folder = parent
                break
            if SEASON_RE.fullmatch(parent.name):
                season_folder = parent
                break
            if parent == root:
                break

        marker = (
            SEASON_EPISODE_RE.search(path.stem)
            or MULTIPLIER_EPISODE_RE.search(path.stem)
            or EPISODE_ONLY_RE.search(path.stem)
        )
        episode_only_is_group = marker and marker_counts.get(path.parent, 0) > 1
        is_episode = bool(season_folder or SEASON_EPISODE_RE.search(path.stem)
                          or MULTIPLIER_EPISODE_RE.search(path.stem)
                          or episode_only_is_group)
        movie_path = any(part in {"movies", "films"} for part in relative_parts)
        movie_marker = bool(
            re.search(r"(?:^|[\s._(-])movie(?:[\s._)-]|$)", path.stem, re.IGNORECASE)
        )

        if not is_episode or (movie_path and not season_folder and not marker):
            index_movie_file(conn, path, category)
            continue
        if category == "Anime" and (
            movie_marker
            or any(part in {"anime movies", "movies"} for part in relative_parts)
        ):
            index_movie_file(conn, path, "Anime")
            continue

        if season_folder:
            series_folder = season_folder.parent
            title = series_folder.name
            folder_key = str(series_folder)
        elif path.parent != root:
            series_folder = path.parent
            title = series_folder.name
            folder_key = str(series_folder)
        else:
            title = _episode_series_title(path.stem, category)
            series_folder = root
            folder_key = f"{root}::{_norm_scan_title(title)}"

        group_key = (folder_key, category)
        if group_key not in series_groups:
            series_groups[group_key] = (series_folder, title, [])
        series_groups[group_key][2].append(path)

    for (folder_key, category), (folder, title, files) in series_groups.items():
        index_series_folder(
            conn,
            folder,
            category,
            video_files=files,
            title_override=title,
            folder_key=folder_key,
        )

    index_music_root(conn, root)


def _norm_scan_title(title: str) -> str:
    return "".join(char.casefold() for char in title if char.isalnum()) or "series"


def index_music_root(conn, base: Path):
    if not base.exists():
        return
    drive = base.drive.rstrip(":")
    grouped: dict[
        str,
        list[tuple[Path, str, str, str, int, int, bytes | None, float, str, list[str]]],
    ] = {}
    existing_files = {
        row["file_path"]: music_dedupe_key(
            row["primary_artist"]
            or split_artist_credit(row["track_artist"] or row["item_artist"])[0],
            row["title"],
            row["duration_sec"],
            row["file_size"],
        )
        for row in conn.execute(
            """SELECT mf.file_path, mf.artist AS track_artist, mf.title,
                      mf.primary_artist, mf.duration_sec, mf.file_size,
                      mi.artist AS item_artist
               FROM media_files mf
               JOIN media_items mi ON mi.id = mf.media_id
               WHERE mi.media_type = 'music'"""
        )
    }
    seen_tracks = set(existing_files.values())

    for root, _, files in os.walk(base):
        root_path = Path(root)
        for f in sorted(files):
            if f.startswith("."):
                continue
            p = root_path / f
            if p.suffix.lower() not in AUDIO_EXTS:
                continue
            relative_parts = root_path.relative_to(base).parts
            path_artist = relative_parts[0] if relative_parts else None
            path_album = relative_parts[-1] if len(relative_parts) > 1 else None
            song, artist, album, track_no, total_tracks, art, duration_sec = (
                parse_music_track(p, path_artist, path_album)
            )
            primary_artist, featured_artists = split_artist_credit(artist)
            display_artist = artist_credit_display(primary_artist, featured_artists)
            track_match = TRACK_RE.match(song)
            dedupe_title = track_match.group(2).strip() if track_match else song
            file_size = p.stat().st_size
            dedupe_key = music_dedupe_key(
                primary_artist, dedupe_title, duration_sec, file_size
            )
            file_key = str(p)
            if file_key in existing_files:
                seen_tracks.discard(existing_files[file_key])
            elif dedupe_key in seen_tracks:
                print(
                    f"  [=] Skipping duplicate music track: "
                    f"{primary_artist} - {dedupe_title}"
                )
                continue
            seen_tracks.add(dedupe_key)
            # Loose songs in Music\ group by Artist; subfolder albums group by Album folder
            group_key = (
                str(root_path)
                if root_path != base
                else f"{base}::{primary_artist}"
            )
            grouped.setdefault(group_key, []).append(
                (
                    p,
                    song,
                    display_artist,
                    album,
                    track_no,
                    total_tracks,
                    art,
                    duration_sec,
                    primary_artist,
                    featured_artists,
                )
            )

    for group_key, items in grouped.items():
        (
            _,
            _,
            _,
            main_album,
            _,
            first_total,
            first_art,
            _,
            main_artist,
            _,
        ) = items[0]
        is_loose_artist = "::" in group_key
        card_title = main_artist if is_loose_artist else (main_album or "Singles")

        # v6 accurate classification from embedded tags (never from file count):
        # 'Single' only when the tag says totaltracks == 1, or the only tag data
        # available equates the album with the track itself. Everything else —
        # including a 3-of-14 partially-ripped album — stays an 'album'.
        tag_total = max((item[5] for item in items if item[5]), default=0)
        tracks_in_lib = len(items)
        if tracks_in_lib == 1 and (
            tag_total == 1
            or (
                tag_total == 0
                and (main_album or "").lower() == items[0][1].lower()
            )
        ):
            music_kind = "single"
        else:
            music_kind = "album"
        album_label = main_album or "Singles"

        conn.execute(
            """INSERT OR IGNORE INTO media_items
               (title, media_type, category, artist, primary_artist, album, drive_letter, folder_path)
               VALUES (?, 'music', 'Music', ?, ?, ?, ?, ?)""",
            (card_title, main_artist, main_artist, album_label, drive, group_key),
        )
        media_id = conn.execute("SELECT id FROM media_items WHERE folder_path = ?", (group_key,)).fetchone()["id"]
        conn.execute(
            """UPDATE media_items SET artist = ?, primary_artist = ?, album = ?,
               total_tracks = ?, music_kind = ? WHERE id = ?""",
            (main_artist, main_artist, album_label, tag_total, music_kind, media_id),
        )

        # v7: Cache album art - prefer embedded art from first track, then fallback folder images
        if first_art:
            art_file = ART_DIR / f"music_album_{media_id}.jpg"
            if not art_file.exists():
                art_file.write_bytes(first_art)
            conn.execute("UPDATE media_items SET music_art_path = ?, cover_path = COALESCE(?, cover_path) WHERE id = ?",
                        (str(art_file), str(art_file), media_id))
        else:
            # Try to find folder artwork as fallback
            root_path = Path(group_key.split("::")[0]) if "::" in group_key else Path(group_key)
            if root_path.exists():
                for fallback_name in ("cover.jpg", "folder.jpg", "front.png", "cover.png", "album.jpg"):
                    fallback_path = root_path / fallback_name
                    if fallback_path.exists():
                        art_file = ART_DIR / f"music_album_{media_id}.jpg"
                        if not art_file.exists():
                            try:
                                art_file.write_bytes(fallback_path.read_bytes())
                                conn.execute("UPDATE media_items SET music_art_path = ?, cover_path = COALESCE(?, cover_path) WHERE id = ?",
                                            (str(art_file), str(art_file), media_id))
                            except Exception:
                                pass
                        break

        for item in items:
            (
                p,
                song,
                display_artist,
                _,
                track_no,
                _,
                art,
                duration_sec,
                primary_artist,
                featured_artists,
            ) = item
            m = TRACK_RE.match(song)
            if m:
                track_num = track_no or int(m.group(1))
                clean_song = m.group(2).strip()
            else:
                track_num = track_no
                clean_song = song
            conn.execute(
                """INSERT INTO media_files
                   (media_id, season, track_or_ep, title, raw_filename, artist,
                    primary_artist, featured_artists, file_path, file_size, duration_sec)
                   VALUES (?, 1, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                   ON CONFLICT(file_path) DO UPDATE SET
                     title = excluded.title,
                     track_or_ep = excluded.track_or_ep,
                     artist = excluded.artist,
                     primary_artist = excluded.primary_artist,
                     featured_artists = excluded.featured_artists,
                     file_size = excluded.file_size,
                     duration_sec = CASE WHEN excluded.duration_sec > 0
                         THEN excluded.duration_sec ELSE media_files.duration_sec END""",
                (
                    media_id,
                    track_num or 0,
                    clean_song,
                    p.name,
                    display_artist,
                    primary_artist,
                    json.dumps(featured_artists, ensure_ascii=False),
                    str(p),
                    p.stat().st_size,
                    duration_sec,
                ),
            )
            file_id = conn.execute(
                "SELECT id FROM media_files WHERE file_path = ?", (str(p),)
            ).fetchone()
            if file_id:
                # v4: per-track cover art (embedded APIC/FLAC picture -> posters/music_file_{id}.jpg)
                if art:
                    track_art = ART_DIR / f"music_file_{file_id['id']}.jpg"
                    if not track_art.exists():
                        track_art.write_bytes(art)
                    conn.execute(
                        "UPDATE media_files SET cover_path = ?, embedded_art_extracted = 1 WHERE id = ?",
                        (str(track_art), file_id["id"]),
                    )
                else:
                    # v7: Fallback to album art for tracks without embedded art
                    conn.execute(
                        "UPDATE media_files SET cover_path = COALESCE(cover_path, (SELECT music_art_path FROM media_items WHERE id = ?)) WHERE id = ?",
                        (media_id, file_id["id"]),
                    )


POSTERS_DIR = Path(__file__).parent / "posters"


def _swap_poster_id(old_id: int, new_id: int) -> None:
    """v4.1: re-point cached artwork from a dying item id to its successor."""
    for f in POSTERS_DIR.glob("*.jpg"):
        if f.name.startswith(f"{old_id}.") or f.name.startswith(f"{old_id}_"):
            f.rename(POSTERS_DIR / f"{new_id}{f.name[len(str(old_id)):]}")


def _rewrite_art_paths(path: str | None, old_id: int, new_id: int) -> str | None:
    if not path:
        return path
    sep = os.sep
    return path.replace(f"{sep}{old_id}.", f"{sep}{new_id}.").replace(
        f"{sep}{old_id}_", f"{sep}{new_id}_"
    )


# Enrichment + user-flag columns carried over when a moved file is re-bound.
_TRANSFER_ITEM_COLS = [
    "tmdb_id", "overview", "rating", "parental_rating", "genres", "tags",
    "country", "director", "studios", "cast_json", "collection_name",
    "collection_parts_json", "collection_id", "franchise_key", "related_universe",
    "poster_url", "backdrop_url", "poster_version", "metadata_source",
    "popularity", "anime_poster_path", "anime_backdrop_path",
    "seasons_total", "recommendations_json",
    "cover_path", "backdrop_path", "release_date",
    "runtime_min", "episode_count", "is_watched", "in_watchlist", "reminder_at",
]


def _transfer_item_identity(conn, old: sqlite3.Row, new_id: int) -> None:
    """v4.1/v5 shared: copy enrichment + flags from a dying item onto its
    successor and re-point the cached artwork files."""
    sets = ", ".join(f"{c} = ?" for c in _TRANSFER_ITEM_COLS)
    vals = []
    for c in _TRANSFER_ITEM_COLS:
        v = old[c]
        if c in ("cover_path", "backdrop_path", "anime_poster_path", "anime_backdrop_path", "season_posters_json"):
            v = _rewrite_art_paths(v, old["id"], new_id)
        vals.append(v)
    conn.execute(f"UPDATE media_items SET {sets} WHERE id = ?", (*vals, new_id))
    _swap_poster_id(old["id"], new_id)

    # Season poster JSON holds absolute paths that still reference the old id.
    conn.execute(
        "UPDATE media_items SET season_posters_json = REPLACE(REPLACE(season_posters_json, ?, ?), ?, ?)"
        " WHERE id = ? AND season_posters_json IS NOT NULL",
        (f"{os.sep}{old['id']}.", f"{os.sep}{new_id}.",
         f"{os.sep}{old['id']}_", f"{os.sep}{new_id}_", new_id),
    )


def _transfer_file_rows(conn, files: list[sqlite3.Row], old_id: int, new_id: int) -> None:
    """Carry resume points / watched flags / episode metadata across by raw filename."""
    for f in files:
        still = _rewrite_art_paths(f["still_path"], old_id, new_id)
        conn.execute(
            """UPDATE media_files SET position_sec = ?, duration_sec = ?, is_watched = ?,
               episode_title = COALESCE(?, episode_title), episode_overview = COALESCE(?, episode_overview),
               still_path = COALESCE(?, still_path)
               WHERE media_id = ? AND raw_filename = ?""",
            (f["position_sec"], f["duration_sec"], f["is_watched"],
             f["episode_title"], f["episode_overview"], still, new_id, f["raw_filename"]),
        )


def _same_title_candidate(conn, old: sqlite3.Row) -> sqlite3.Row | None:
    return conn.execute(
        """SELECT id FROM media_items
           WHERE LOWER(TRIM(title)) = LOWER(TRIM(?)) AND media_type = ?
             AND IFNULL(year, -1) = IFNULL(?, -1) AND tmdb_id IS NULL AND id != ?
           ORDER BY id LIMIT 1""",
        (old["title"], old["media_type"], old["year"], old["id"]),
    ).fetchone()


def rebind_shifted_drives(conn) -> int:
    """v5 drive-letter immunity: when Windows reassigns a letter (I:\\ -> H:\\),
    the scan re-creates items at the new letter while the old rows sit on a
    now-missing drive. Transfer identity onto the re-created item and drop
    the orphan. Drives that are simply unplugged keep their records (offline)."""
    shifted = 0
    orphans = conn.execute(
        """SELECT * FROM media_items
           WHERE media_type IN ('movie', 'series') AND tmdb_id IS NOT NULL"""
    ).fetchall()
    for old in orphans:
        root = os.path.splitdrive(old["folder_path"] or "")[0] + "\\"
        if not old["folder_path"] or os.path.exists(root):
            continue  # drive still mounted (or unplugged-with-no-re-creation)
        cand = _same_title_candidate(conn, old)
        if not cand:
            continue
        new_id = cand["id"]
        _transfer_item_identity(conn, old, new_id)
        old_files = conn.execute(
            "SELECT * FROM media_files WHERE media_id = ?", (old["id"],)
        ).fetchall()
        _transfer_file_rows(conn, old_files, old["id"], new_id)
        conn.execute("DELETE FROM media_files WHERE media_id = ?", (old["id"],))
        conn.execute("DELETE FROM media_items WHERE id = ?", (old["id"],))
        shifted += 1
    return shifted


def _rebind_moved_item(conn, old: sqlite3.Row, gone_files: list[sqlite3.Row]) -> None:
    """v4.1: a file moved between folders looks like delete + re-add. If an
    unenriched item with the same clean title/year/type exists (the scan just
    re-created it at the new path), transfer the old identity instead of
    re-downloading everything: TMDB metadata, cached posters/backdrops,
    watchlist/reminder flags and per-file watch progress."""
    cand = _same_title_candidate(conn, old)
    if not cand:
        return
    new_id = cand["id"]
    _transfer_item_identity(conn, old, new_id)
    _transfer_file_rows(conn, gone_files, old["id"], new_id)


def prune_deleted_files(conn) -> int:
    """v4: removes DB rows for files deleted on disk, but only when their drive
    is currently mounted — unplugged external drives keep their records (offline).
    Items whose files all vanished first try to re-bind onto a same-title scan
    re-creation (moved file), preserving metadata/posters/progress."""
    rows = conn.execute("SELECT * FROM media_files").fetchall()
    removed = 0
    gone_by_item: dict[int, list[sqlite3.Row]] = {}
    for r in rows:
        fp = r["file_path"] or ""
        drive_root = os.path.splitdrive(fp)[0] + "\\"
        if not fp or not os.path.exists(drive_root):
            continue  # unplugged drive — never prune
        if not os.path.exists(fp):
            gone_by_item.setdefault(r["media_id"], []).append(r)
            conn.execute("DELETE FROM media_files WHERE id = ?", (r["id"],))
            removed += 1
    # v4.1: re-bind moved files before dropping their old identity.
    for orphan in conn.execute(
        """SELECT * FROM media_items
           WHERE media_type IN ('movie', 'series')
             AND id NOT IN (SELECT DISTINCT media_id FROM media_files)"""
    ).fetchall():
        _rebind_moved_item(conn, orphan, gone_by_item.get(orphan["id"], []))
    # Drop items whose entire file list vanished (unless renamed/empty stragglers)
    conn.execute(
        """DELETE FROM media_items
           WHERE id NOT IN (SELECT DISTINCT media_id FROM media_files)"""
    )
    return removed


def run_scan():
    print("Starting Mediabox v5 scan...")
    init_db()
    media_roots = discover_media_roots()
    standalone = discover_standalone_series()
    music_targets = discover_music_targets()
    print(f"  Mounted media roots: {', '.join(str(r) for r in media_roots) or 'none'}")
    with get_db() as conn:
        for show_path, category in standalone:
            if show_path.exists():
                print(f"  Scanning standalone series: {show_path}")
                index_series_folder(conn, show_path, category)

        for root in media_roots:
            if not root.exists():
                continue
            for category in CATEGORIES:
                movie_cat = root / "Movies" / category
                if movie_cat.exists():
                    print(f"  Scanning: {movie_cat}")
                    for entry in movie_cat.iterdir():
                        if entry.is_file() and entry.suffix.lower() in VIDEO_EXTS:
                            index_movie_file(conn, entry, category)
                        elif entry.is_dir():
                            videos = [f for f in entry.rglob("*") if f.suffix.lower() in VIDEO_EXTS]
                            for vid in videos:
                                fallback = entry.name if len(videos) == 1 else None
                                index_movie_file(conn, vid, category, fallback)

                series_cat = root / "Series" / category
                if series_cat.exists():
                    print(f"  Scanning: {series_cat}")
                    for entry in series_cat.iterdir():
                        if entry.is_dir():
                            index_series_folder(conn, entry, category)

        for music_dir in music_targets:
            if music_dir.exists():
                print(f"  Scanning music: {music_dir}")
                index_music_root(conn, music_dir)

        for custom_root in _config_extra_roots():
            if custom_root.exists():
                print(f"  Scanning custom media root: {custom_root}")
                index_custom_media_root(conn, custom_root)

        pruned = prune_deleted_files(conn)
        if pruned:
            print(f"  Pruned {pruned} deleted file(s) from mounted drives.")
        shifted = rebind_shifted_drives(conn)
        if shifted:
            print(f"  Re-bound {shifted} item(s) from shifted drive letters.")

    print("Mediabox v5 scan complete.")


if __name__ == "__main__":
    run_scan()
