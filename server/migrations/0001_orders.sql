-- One row per purchase, so each key is shown once and emailed once. No names or addresses.
CREATE TABLE orders (id TEXT PRIMARY KEY, shown_at INTEGER, emailed_at INTEGER);
-- When a lost key was last asked for. The address is stored as a hash.
CREATE TABLE lookups (address TEXT PRIMARY KEY, at INTEGER NOT NULL);
