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

CREATE TABLE IF NOT EXISTS dau_rate_bucket (
  window_start_ms INTEGER NOT NULL,
  ip_hash TEXT NOT NULL,
  hits INTEGER NOT NULL DEFAULT 0,
  updated_at TEXT NOT NULL,
  PRIMARY KEY (window_start_ms, ip_hash)
);
