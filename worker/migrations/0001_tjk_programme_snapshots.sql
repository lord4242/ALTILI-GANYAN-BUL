PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS tjk_programme_snapshots (
    programme_date TEXT NOT NULL,
    venue_id TEXT NOT NULL,
    venue_name TEXT NOT NULL,
    venue_url TEXT NOT NULL,
    program_pdf_url TEXT,
    source_url TEXT NOT NULL,
    fetched_at TEXT NOT NULL,
    race_count INTEGER NOT NULL CHECK (race_count >= 0),
    runner_count INTEGER NOT NULL CHECK (runner_count >= 0),
    races_json TEXT NOT NULL CHECK (json_valid(races_json)),

    PRIMARY KEY (programme_date, venue_id)
);

CREATE INDEX IF NOT EXISTS idx_tjk_programme_date
ON tjk_programme_snapshots(programme_date);

CREATE INDEX IF NOT EXISTS idx_tjk_programme_venue
ON tjk_programme_snapshots(venue_id, programme_date);
