# SQL Setup

`supabase_flutter_ultra` relies on specific Supabase SQL schema conventions to enable delta sync, conflict detection, and sync metadata tracking. This document contains the complete SQL you need to run in the **Supabase SQL Editor** for every table you want to manage with Ultra.

---

## Quick Setup (Single Table)

Copy and adapt this template for each table:

```sql
-- ─── 1. Core timestamp columns ────────────────────────────────────────────
ALTER TABLE todos
  ADD COLUMN IF NOT EXISTS created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS updated_at    TIMESTAMPTZ NOT NULL DEFAULT now();

-- ─── 2. Sync-tracking columns (for SyncMetadata) ──────────────────────────
ALTER TABLE todos
  ADD COLUMN IF NOT EXISTS _sync_at       TIMESTAMPTZ DEFAULT now(),
  ADD COLUMN IF NOT EXISTS _sync_version  INTEGER     DEFAULT 0,
  ADD COLUMN IF NOT EXISTS _is_dirty      BOOLEAN     DEFAULT false,
  ADD COLUMN IF NOT EXISTS _is_local_only BOOLEAN     DEFAULT false;

-- ─── 3. Auto-update trigger for updated_at ────────────────────────────────
CREATE OR REPLACE FUNCTION set_updated_at()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

CREATE OR REPLACE TRIGGER todos_updated_at
  BEFORE UPDATE ON todos
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ─── 4. Indexes for delta sync performance ────────────────────────────────
CREATE INDEX IF NOT EXISTS idx_todos_updated_at ON todos (updated_at);
CREATE INDEX IF NOT EXISTS idx_todos_sync_at    ON todos (_sync_at);

-- ─── 5. Enable Realtime ───────────────────────────────────────────────────
ALTER PUBLICATION supabase_realtime ADD TABLE todos;
```

---

## Full Schema (All Tables Example)

Here is a complete example for a typical app with `todos`, `profiles`, and `messages` tables.

```sql
-- ══════════════════════════════════════════════════════════════════════════
-- SHARED FUNCTION (run once)
-- ══════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE FUNCTION set_updated_at()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

-- ══════════════════════════════════════════════════════════════════════════
-- TABLE: todos
-- ══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS todos (
  id          UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     UUID        NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  title       TEXT        NOT NULL,
  description TEXT,
  is_done     BOOLEAN     NOT NULL DEFAULT false,
  done_at     TIMESTAMPTZ,
  priority    INTEGER     NOT NULL DEFAULT 0,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT now(),

  -- Ultra sync columns
  _sync_at        TIMESTAMPTZ DEFAULT now(),
  _sync_version   INTEGER     DEFAULT 0,
  _is_dirty       BOOLEAN     DEFAULT false,
  _is_local_only  BOOLEAN     DEFAULT false
);

-- Trigger
CREATE OR REPLACE TRIGGER todos_updated_at
  BEFORE UPDATE ON todos
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Indexes
CREATE INDEX IF NOT EXISTS idx_todos_user_id   ON todos (user_id);
CREATE INDEX IF NOT EXISTS idx_todos_updated_at ON todos (updated_at);
CREATE INDEX IF NOT EXISTS idx_todos_sync_at    ON todos (_sync_at);

-- Realtime
ALTER PUBLICATION supabase_realtime ADD TABLE todos;

-- ══════════════════════════════════════════════════════════════════════════
-- TABLE: profiles
-- ══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS profiles (
  id           UUID        PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  display_name TEXT,
  avatar_url   TEXT,
  bio          TEXT,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at   TIMESTAMPTZ NOT NULL DEFAULT now(),

  _sync_at        TIMESTAMPTZ DEFAULT now(),
  _sync_version   INTEGER     DEFAULT 0,
  _is_dirty       BOOLEAN     DEFAULT false,
  _is_local_only  BOOLEAN     DEFAULT false
);

CREATE OR REPLACE TRIGGER profiles_updated_at
  BEFORE UPDATE ON profiles
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE INDEX IF NOT EXISTS idx_profiles_updated_at ON profiles (updated_at);

ALTER PUBLICATION supabase_realtime ADD TABLE profiles;

-- ══════════════════════════════════════════════════════════════════════════
-- TABLE: messages
-- ══════════════════════════════════════════════════════════════════════════

CREATE TABLE IF NOT EXISTS messages (
  id         UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  room_id    UUID        NOT NULL,
  sender_id  UUID        NOT NULL REFERENCES auth.users(id),
  body       TEXT        NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

  _sync_at        TIMESTAMPTZ DEFAULT now(),
  _sync_version   INTEGER     DEFAULT 0,
  _is_dirty       BOOLEAN     DEFAULT false,
  _is_local_only  BOOLEAN     DEFAULT false
);

CREATE OR REPLACE TRIGGER messages_updated_at
  BEFORE UPDATE ON messages
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE INDEX IF NOT EXISTS idx_messages_room_id    ON messages (room_id);
CREATE INDEX IF NOT EXISTS idx_messages_updated_at ON messages (updated_at);

ALTER PUBLICATION supabase_realtime ADD TABLE messages;
```

---

## Row Level Security (RLS)

Ultra respects Supabase RLS. Enable and configure policies for each table:

```sql
-- ── todos ────────────────────────────────────────────────────────────────
ALTER TABLE todos ENABLE ROW LEVEL SECURITY;

CREATE POLICY "users can view own todos"
  ON todos FOR SELECT
  USING (auth.uid() = user_id);

CREATE POLICY "users can insert own todos"
  ON todos FOR INSERT
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "users can update own todos"
  ON todos FOR UPDATE
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "users can delete own todos"
  ON todos FOR DELETE
  USING (auth.uid() = user_id);

-- ── profiles ──────────────────────────────────────────────────────────────
ALTER TABLE profiles ENABLE ROW LEVEL SECURITY;

CREATE POLICY "profiles are publicly readable"
  ON profiles FOR SELECT USING (true);

CREATE POLICY "users can update own profile"
  ON profiles FOR UPDATE
  USING (auth.uid() = id)
  WITH CHECK (auth.uid() = id);

CREATE POLICY "users can insert own profile"
  ON profiles FOR INSERT
  WITH CHECK (auth.uid() = id);
```

---

## Delta Sync Support Verification

Verify that your tables are configured correctly for delta sync:

```sql
-- Check that updated_at column exists
SELECT column_name, data_type
FROM information_schema.columns
WHERE table_name = 'todos'
  AND column_name IN ('updated_at', '_sync_at', '_sync_version');

-- Verify the trigger fires
UPDATE todos SET title = 'test delta' WHERE id = 'some-uuid';
SELECT updated_at FROM todos WHERE id = 'some-uuid';
-- updated_at should be the current time

-- Check index exists
SELECT indexname FROM pg_indexes WHERE tablename = 'todos';
-- Should include idx_todos_updated_at
```

---

## Sync Manifest Table (Auto-Created)

Ultra automatically creates a `ultra_sync_manifest` table to track the last sync checkpoint per table. You do not need to create this manually, but here is the schema for reference:

```sql
CREATE TABLE IF NOT EXISTS ultra_sync_manifest (
  table_name  TEXT        PRIMARY KEY,
  last_sync   TIMESTAMPTZ,
  row_count   INTEGER     DEFAULT 0,
  synced_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);
```

---

## Operation Queue Table (Local — Auto-Created)

The offline queue is stored in the **local SQLite database** (not in Supabase). Ultra creates it automatically on initialization:

```sql
-- Created in local SQLite (on device), not in Supabase
CREATE TABLE IF NOT EXISTS operation_queue (
  id                       TEXT    PRIMARY KEY,
  table_name               TEXT    NOT NULL,
  operation_type           TEXT    NOT NULL,
  data                     TEXT    NOT NULL,
  primary_key              TEXT    NOT NULL DEFAULT 'id',
  created_at               TEXT    NOT NULL,
  retry_count              INTEGER NOT NULL DEFAULT 0,
  next_retry_at            TEXT,
  idempotency_key          TEXT,
  conflict_policy_override TEXT,
  status                   TEXT    NOT NULL DEFAULT 'pending'
);
```

---

## Cache Table (Local — Auto-Created)

The cache is also stored in local SQLite:

```sql
-- Created in local SQLite (on device), not in Supabase
CREATE TABLE IF NOT EXISTS cache_entries (
  key         TEXT PRIMARY KEY,
  data        TEXT NOT NULL,
  cached_at   TEXT NOT NULL,
  expires_at  TEXT NOT NULL,
  etag        TEXT,
  accessed_at TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX IF NOT EXISTS idx_expires  ON cache_entries (expires_at);
CREATE INDEX IF NOT EXISTS idx_accessed ON cache_entries (accessed_at);
```

---

## Minimal Setup (No Delta Sync)

If you do not need delta sync (full table re-download each sync), you can skip the `updated_at` column and trigger. Ultra will still work, but every sync will download up to 5000 rows per table:

```sql
-- Minimal: just enable realtime and RLS
ALTER PUBLICATION supabase_realtime ADD TABLE todos;
ALTER TABLE todos ENABLE ROW LEVEL SECURITY;
-- Add your RLS policies
```

Configure Ultra to skip the `updatedAtField`:

```dart
UltraConfig(
  tableConfigs: {
    'todos': TableSyncConfig(
      // No updatedAtField → full table sync
    ),
  },
)
```

---

## Troubleshooting

| Problem | Check |
|---------|-------|
| Delta sync downloads all rows every time | Ensure `updated_at` column exists and trigger fires |
| `SchemaMismatchException` | Run the ALTER TABLE statements above |
| Realtime events not received | Run `ALTER PUBLICATION supabase_realtime ADD TABLE <table>` |
| RLS blocking reads | Ensure you have a SELECT policy for `auth.uid() = user_id` |
| Queue operations not replaying | Check internet connectivity; check `retry_count` in local SQLite |
