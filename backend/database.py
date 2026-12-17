import sqlite3
from contextlib import contextmanager
from pathlib import Path

DB_PATH = Path(__file__).parent / "mediabox.db"

# Columns added after the v2 schema; init_db() migrates existing databases in place.
NEW_ITEM_COLUMNS = {
    "release_date": "TEXT",                 # Full ISO date 'YYYY-MM-DD' from TMDB
    "runtime_min": "INTEGER DEFAULT 0",     # Movie runtime / avg episode runtime (minutes)
    "episode_count": "INTEGER DEFAULT 0",   # Total indexed episodes for series
    "artist_photo_path": "TEXT",            # Cached artist portrait (v4)
    # v6 franchise / music classification columns:
    "collection_parts_json": "TEXT",        # JSON list of {title, release_date, tmdb_id} TMDB collection parts
    "seasons_total": "INTEGER DEFAULT 0",   # Official TMDB season count for series
    "total_tracks": "INTEGER DEFAULT 0",    # Embedded tag totaltracks / tracktotal for music
    "music_kind": "TEXT",                   # 'album' | 'single' (accurate classification)
    "collection_name": "TEXT",
    "popularity": "REAL",
    "franchise_key": "TEXT",
    "related_universe": "TEXT",
    "poster_url": "TEXT",
    "backdrop_url": "TEXT",
    "poster_version": "INTEGER DEFAULT 0",
    "metadata_source": "TEXT",
    # v7 franchise & completion tracking:
    "collection_id": "INTEGER",             # TMDB belongs_to_collection ID for real franchise grouping
    "completion_flag": "TEXT",              # JSON: {"status": "complete|partial|missing", "missing_items": [...]}
    "missing_episodes_json": "TEXT",        # JSON: [{"season": 1, "missing": [2,3,5]}]
    # v7 anime improvements:
    "anime_poster_path": "TEXT",           # Dedicated cached anime poster path
    "anime_backdrop_path": "TEXT",         # Dedicated cached anime backdrop path
    # v7 music art paths:
    "music_art_path": "TEXT",              # Path to album art (extracted or folder image)
    "primary_artist": "TEXT",
}
NEW_FILE_COLUMNS = {
    "episode_title": "TEXT",                # Official episode title from TMDB
    "episode_overview": "TEXT",             # Episode synopsis from TMDB
    "still_path": "TEXT",                   # Local cached episode still image
    # v4 columns:
    "cover_path": "TEXT",                   # Per-song artwork path
    "has_embedded_subs": "INTEGER DEFAULT 0",   # 1 if .mkv has inbuilt text subs
    "duplicate_ignored": "INTEGER DEFAULT 0",   # 1 if user dismissed the duplicate warning
    # v7 music embedded art:
    "embedded_art_extracted": "INTEGER DEFAULT 0",  # 1 if embedded art was extracted
    "primary_artist": "TEXT",
    "featured_artists": "TEXT",
}

@contextmanager
def get_db():
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    try:
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()

def _ensure_columns(conn, table: str, columns: dict[str, str]):
    existing = {r["name"] for r in conn.execute(f"PRAGMA table_info({table})").fetchall()}
    for name, decl in columns.items():
        if name not in existing:
            conn.execute(f"ALTER TABLE {table} ADD COLUMN {name} {decl}")

def init_db():
    with get_db() as conn:
        conn.executescript("""
        CREATE TABLE IF NOT EXISTS media_items (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            tmdb_id INTEGER,
            title TEXT NOT NULL,
            media_type TEXT NOT NULL,          -- 'movie', 'series', or 'music'
            category TEXT NOT NULL,            -- 'Live Action', 'Animation', 'Anime', or 'Music'
            artist TEXT,
            album TEXT,
            year INTEGER,
            overview TEXT,
            rating REAL,
            parental_rating TEXT,              -- e.g. 'PG-13', 'R', 'TV-MA'
            genres TEXT,                       -- JSON list: ["Action", "Sci-Fi"]
            tags TEXT,                         -- JSON list of mood/plot keywords
            country TEXT,
            director TEXT,
            studios TEXT,                      -- JSON list of studio names
            cast_json TEXT,                    -- JSON list of {name, character, profile}
            collection_name TEXT,              -- Franchise name e.g. 'Dune Collection'
            collection_id INTEGER,             -- TMDB belongs_to_collection ID
            recommendations_json TEXT,         -- JSON list of similar TMDB titles
            season_posters_json TEXT,          -- JSON dict: {"1": "C:\\...\\12_s1.jpg"}
            drive_letter TEXT NOT NULL,
            folder_path TEXT NOT NULL UNIQUE,
            cover_path TEXT,
            backdrop_path TEXT,
            is_watched INTEGER DEFAULT 0,
            in_watchlist INTEGER DEFAULT 0,
            reminder_at TEXT,                  -- ISO timestamp for watch reminders
            added_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        );

        CREATE TABLE IF NOT EXISTS media_files (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            media_id INTEGER NOT NULL,
            season INTEGER DEFAULT 1,
            track_or_ep INTEGER DEFAULT 1,
            title TEXT NOT NULL,               -- Clean display title
            raw_filename TEXT NOT NULL,
            artist TEXT,                       -- Per-track artist
            file_path TEXT NOT NULL UNIQUE,
            file_size INTEGER,
            position_sec REAL DEFAULT 0,       -- Resume position
            duration_sec REAL DEFAULT 0,
            is_watched INTEGER DEFAULT 0,
            FOREIGN KEY (media_id) REFERENCES media_items(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS playlists (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL UNIQUE,
            created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        );

        CREATE TABLE IF NOT EXISTS playlist_items (
            playlist_id INTEGER NOT NULL,
            track_id INTEGER NOT NULL,
            position INTEGER NOT NULL DEFAULT 0,
            added_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
            PRIMARY KEY (playlist_id, track_id),
            FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE,
            FOREIGN KEY (track_id) REFERENCES media_files(id) ON DELETE CASCADE
        );
        """)
        # Existing databases may predate columns referenced by indexes and queries.
        # Migrate first so index creation is safe on both new and old schemas.
        _ensure_columns(conn, "media_items", NEW_ITEM_COLUMNS)
        _ensure_columns(conn, "media_files", NEW_FILE_COLUMNS)
        conn.executescript("""
        CREATE INDEX IF NOT EXISTS idx_files_media ON media_files(media_id);
        CREATE INDEX IF NOT EXISTS idx_items_collection ON media_items(collection_id);
        CREATE INDEX IF NOT EXISTS idx_items_type ON media_items(media_type);
        CREATE INDEX IF NOT EXISTS idx_items_category ON media_items(category);
        CREATE INDEX IF NOT EXISTS idx_items_tmdb ON media_items(tmdb_id);
        CREATE INDEX IF NOT EXISTS idx_playlist_items_position
            ON playlist_items(playlist_id, position);
        """)

if __name__ == "__main__":
    init_db()
    print(f"Mediabox v4 database initialized at {DB_PATH}")
