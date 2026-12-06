CREATE TABLE IF NOT EXISTS dau_seen (
  day TEXT NOT NULL,
  token_hash TEXT NOT NULL,
  PRIMARY KEY (day, token_hash)
);

CREATE TABLE IF NOT EXISTS dau_daily (
  day TEXT PRIMARY KEY,
  active_count INTEGER NOT NULL DEFAULT 0,
  updated_at TEXT NOT NULL
);
