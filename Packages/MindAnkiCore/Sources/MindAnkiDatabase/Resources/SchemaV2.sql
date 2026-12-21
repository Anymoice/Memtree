-- =====================================================================
-- MindAnki / Memtree — schema version 2: iCloud (CKSyncEngine) sync support
--
-- * sync_id     : stable, device-independent identity (CKRecord.ID name) for
--                 every synced row. Local INTEGER ids never leave the device.
-- * updated_at  : last-writer-wins clock. documents / outline_nodes already had
--                 it; folders and flashcards get one here, bumped by triggers
--                 (the Swift models don't know the column). review_logs are
--                 immutable and need none.
-- * sync_outbox : one row per (entity, sync_id) with the latest pending op,
--                 filled by triggers; suppressed while sync_flags.applying_remote
--                 = 1 (i.e. while SyncRepository applies server changes).
--                 `seq` grows monotonically per key so a send can be
--                 acknowledged without dropping a newer change.
-- All sync triggers are named trg_sync_*.
-- Wall clock in SQL: (julianday('now') - 2440587.5) * 86400.0 = unix seconds.
-- =====================================================================

CREATE TABLE sync_flags (
    id               INTEGER PRIMARY KEY CHECK (id = 1),
    applying_remote  INTEGER NOT NULL DEFAULT 0 CHECK (applying_remote IN (0, 1))
);
INSERT INTO sync_flags (id, applying_remote) VALUES (1, 0);

CREATE TABLE sync_outbox (
    entity      TEXT    NOT NULL
                CHECK (entity IN ('folder', 'document', 'node', 'card', 'reviewLog')),
    sync_id     TEXT    NOT NULL,
    op          TEXT    NOT NULL CHECK (op IN ('upsert', 'delete')),
    changed_at  REAL    NOT NULL,
    seq         INTEGER NOT NULL,
    PRIMARY KEY (entity, sync_id)
) WITHOUT ROWID;
CREATE INDEX idx_sync_outbox_seq ON sync_outbox(seq);

-- Card slots generated independently on two devices are merged onto one
-- canonical sync_id; the losing id is remembered so records that still point
-- at it (e.g. review logs) resolve.
CREATE TABLE sync_aliases (
    entity   TEXT NOT NULL,
    alias    TEXT NOT NULL,
    sync_id  TEXT NOT NULL,
    PRIMARY KEY (entity, alias)
) WITHOUT ROWID;

-- ---------------------------------------------------------------------
-- New columns + backfill
-- ---------------------------------------------------------------------
ALTER TABLE folders       ADD COLUMN sync_id TEXT;
ALTER TABLE documents     ADD COLUMN sync_id TEXT;
ALTER TABLE outline_nodes ADD COLUMN sync_id TEXT;
ALTER TABLE flashcards    ADD COLUMN sync_id TEXT;
ALTER TABLE review_logs   ADD COLUMN sync_id TEXT;

ALTER TABLE folders    ADD COLUMN updated_at REAL;
ALTER TABLE flashcards ADD COLUMN updated_at REAL;

UPDATE folders       SET sync_id = lower(hex(randomblob(16))), updated_at = created_at;
UPDATE documents     SET sync_id = lower(hex(randomblob(16)));
UPDATE outline_nodes SET sync_id = lower(hex(randomblob(16)));
UPDATE flashcards    SET sync_id = lower(hex(randomblob(16))),
                         updated_at = MAX(created_at, IFNULL(last_review_at, 0));
UPDATE review_logs   SET sync_id = lower(hex(randomblob(16)));

CREATE UNIQUE INDEX idx_folders_sync_id   ON folders(sync_id);
CREATE UNIQUE INDEX idx_documents_sync_id ON documents(sync_id);
CREATE UNIQUE INDEX idx_nodes_sync_id     ON outline_nodes(sync_id);
CREATE UNIQUE INDEX idx_cards_sync_id     ON flashcards(sync_id);
CREATE UNIQUE INDEX idx_logs_sync_id      ON review_logs(sync_id);

-- ---------------------------------------------------------------------
-- Identity / clock assignment on insert (rows inserted by app code carry
-- neither column; rows applied from the server carry both).
-- ---------------------------------------------------------------------
CREATE TRIGGER trg_sync_folders_assign AFTER INSERT ON folders
WHEN NEW.sync_id IS NULL OR NEW.updated_at IS NULL
BEGIN
    UPDATE folders
       SET sync_id    = IFNULL(sync_id, lower(hex(randomblob(16)))),
           updated_at = IFNULL(updated_at, created_at)
     WHERE id = NEW.id;
END;

CREATE TRIGGER trg_sync_documents_assign AFTER INSERT ON documents
WHEN NEW.sync_id IS NULL
BEGIN
    UPDATE documents SET sync_id = lower(hex(randomblob(16))) WHERE id = NEW.id;
END;

CREATE TRIGGER trg_sync_nodes_assign AFTER INSERT ON outline_nodes
WHEN NEW.sync_id IS NULL
BEGIN
    UPDATE outline_nodes SET sync_id = lower(hex(randomblob(16))) WHERE id = NEW.id;
END;

CREATE TRIGGER trg_sync_cards_assign AFTER INSERT ON flashcards
WHEN NEW.sync_id IS NULL OR NEW.updated_at IS NULL
BEGIN
    UPDATE flashcards
       SET sync_id    = IFNULL(sync_id, lower(hex(randomblob(16)))),
           updated_at = IFNULL(updated_at, MAX(created_at, IFNULL(last_review_at, 0)))
     WHERE id = NEW.id;
END;

CREATE TRIGGER trg_sync_logs_assign AFTER INSERT ON review_logs
WHEN NEW.sync_id IS NULL
BEGIN
    UPDATE review_logs SET sync_id = lower(hex(randomblob(16))) WHERE id = NEW.id;
END;

-- ---------------------------------------------------------------------
-- updated_at bump for tables whose Swift model doesn't carry the column.
-- Strictly increasing so last-writer-wins always sees a local edit as newer.
-- Not while applying remote changes (those carry the server's clock).
-- ---------------------------------------------------------------------
CREATE TRIGGER trg_sync_folders_touch AFTER UPDATE ON folders
WHEN OLD.updated_at IS NOT NULL AND NEW.updated_at IS OLD.updated_at
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    UPDATE folders
       SET updated_at = MAX((julianday('now') - 2440587.5) * 86400.0, OLD.updated_at + 0.001)
     WHERE id = NEW.id;
END;

CREATE TRIGGER trg_sync_cards_touch AFTER UPDATE ON flashcards
WHEN OLD.updated_at IS NOT NULL AND NEW.updated_at IS OLD.updated_at
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    UPDATE flashcards
       SET updated_at = MAX((julianday('now') - 2440587.5) * 86400.0,
                            OLD.updated_at + 0.001,
                            IFNULL(NEW.last_review_at, 0))
     WHERE id = NEW.id;
END;

-- ---------------------------------------------------------------------
-- Outbox triggers. An UPSERT keeps only the latest op per record (not
-- INSERT OR REPLACE: triggers fired by foreign-key cascades run with the
-- cascade's ABORT policy, which overrides OR REPLACE but not ON CONFLICT DO
-- UPDATE). seq = max(seq) + 1 is computed before the update, so it is always
-- larger than the previous seq of the same key.
-- ---------------------------------------------------------------------

-- folders
CREATE TRIGGER trg_sync_folders_out_ins AFTER INSERT ON folders
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('folder', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
CREATE TRIGGER trg_sync_folders_out_upd AFTER UPDATE ON folders
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('folder', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
CREATE TRIGGER trg_sync_folders_out_del AFTER DELETE ON folders
WHEN OLD.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('folder', OLD.sync_id, 'delete', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;

-- documents (updated_at alone changes on every node edit via
-- trg_nodes_touch_doc_*; that is not a document change worth uploading)
CREATE TRIGGER trg_sync_documents_out_ins AFTER INSERT ON documents
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('document', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
CREATE TRIGGER trg_sync_documents_out_upd
AFTER UPDATE OF folder_id, title, sort_order, daily_new_limit, created_at, sync_id ON documents
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('document', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
CREATE TRIGGER trg_sync_documents_out_del AFTER DELETE ON documents
WHEN OLD.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('document', OLD.sync_id, 'delete', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;

-- outline_nodes
CREATE TRIGGER trg_sync_nodes_out_ins AFTER INSERT ON outline_nodes
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('node', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
CREATE TRIGGER trg_sync_nodes_out_upd AFTER UPDATE ON outline_nodes
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('node', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
CREATE TRIGGER trg_sync_nodes_out_del AFTER DELETE ON outline_nodes
WHEN OLD.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('node', OLD.sync_id, 'delete', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;

-- flashcards
CREATE TRIGGER trg_sync_cards_out_ins AFTER INSERT ON flashcards
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('card', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
CREATE TRIGGER trg_sync_cards_out_upd AFTER UPDATE ON flashcards
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('card', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
CREATE TRIGGER trg_sync_cards_out_del AFTER DELETE ON flashcards
WHEN OLD.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('card', OLD.sync_id, 'delete', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;

-- review_logs (immutable; only card_id can change, via ON DELETE SET NULL)
CREATE TRIGGER trg_sync_logs_out_ins AFTER INSERT ON review_logs
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('reviewLog', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
CREATE TRIGGER trg_sync_logs_out_upd AFTER UPDATE OF card_id, sync_id ON review_logs
WHEN NEW.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('reviewLog', NEW.sync_id, 'upsert', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
CREATE TRIGGER trg_sync_logs_out_del AFTER DELETE ON review_logs
WHEN OLD.sync_id IS NOT NULL
 AND IFNULL((SELECT applying_remote FROM sync_flags WHERE id = 1), 0) = 0
BEGIN
    INSERT INTO sync_outbox (entity, sync_id, op, changed_at, seq)
    VALUES ('reviewLog', OLD.sync_id, 'delete', (julianday('now') - 2440587.5) * 86400.0,
            (SELECT IFNULL(MAX(seq), 0) + 1 FROM sync_outbox))
    ON CONFLICT (entity, sync_id) DO UPDATE
        SET op = excluded.op, changed_at = excluded.changed_at, seq = excluded.seq;
END;
