PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS meetings (
  id INTEGER PRIMARY KEY,
  provider TEXT NOT NULL,
  provider_meeting_id TEXT NOT NULL,
  meeting_date TEXT NOT NULL,
  venue TEXT NOT NULL,
  UNIQUE(provider, provider_meeting_id)
);

CREATE TABLE IF NOT EXISTS races (
  id INTEGER PRIMARY KEY,
  meeting_id INTEGER NOT NULL REFERENCES meetings(id),
  provider_race_id TEXT NOT NULL,
  race_number INTEGER NOT NULL,
  scheduled_at TEXT,
  distance_m INTEGER,
  surface TEXT,
  UNIQUE(meeting_id, provider_race_id)
);

CREATE TABLE IF NOT EXISTS runners (
  id INTEGER PRIMARY KEY,
  race_id INTEGER NOT NULL REFERENCES races(id),
  provider_runner_id TEXT NOT NULL,
  horse_name TEXT NOT NULL,
  horse_number INTEGER,
  jockey TEXT,
  carried_weight REAL,
  UNIQUE(race_id, provider_runner_id)
);

CREATE TABLE IF NOT EXISTS odds_snapshots (
  id INTEGER PRIMARY KEY,
  runner_id INTEGER NOT NULL REFERENCES runners(id),
  captured_at TEXT NOT NULL,
  decimal_odds REAL NOT NULL CHECK(decimal_odds > 1)
);

CREATE TABLE IF NOT EXISTS race_results (
  runner_id INTEGER PRIMARY KEY REFERENCES runners(id),
  finish_position INTEGER,
  result_recorded_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS predictions (
  id INTEGER PRIMARY KEY,
  race_id INTEGER NOT NULL REFERENCES races(id),
  runner_id INTEGER NOT NULL REFERENCES runners(id),
  generated_at TEXT NOT NULL,
  estimated_probability REAL NOT NULL CHECK(estimated_probability BETWEEN 0 AND 1),
  fair_odds REAL,
  value_score REAL,
  model_version TEXT NOT NULL
);