-- =====================================================================
-- MindAnki / Memtree — local schema, version 1
-- Engine : SQLite >= 3.38 (iOS 17 / macOS 14 ship 3.39+), via GRDB.swift
-- Times  : REAL unix seconds (UTC). Booleans: INTEGER 0/1.
-- Order  : REAL fractional indices (insert between siblings without renumbering).
-- Connection-level pragmas (set by AppDatabase, not here):
--   foreign_keys = ON, journal_mode = WAL, synchronous = NORMAL
-- =====================================================================

-- ---------------------------------------------------------------------
-- folders: hierarchical containers
-- ---------------------------------------------------------------------
CREATE TABLE folders (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    parent_id   INTEGER REFERENCES folders(id) ON DELETE CASCADE,
    name        TEXT    NOT NULL CHECK (length(trim(name)) > 0),
    sort_order  REAL    NOT NULL DEFAULT 0,
    created_at  REAL    NOT NULL,
    CHECK (parent_id IS NULL OR parent_id <> id)
);
CREATE INDEX idx_folders_parent ON folders(parent_id, sort_order);

-- ---------------------------------------------------------------------
-- documents: one outline == one deck. folder_id NULL = library root.
-- ---------------------------------------------------------------------
CREATE TABLE documents (
    id               INTEGER PRIMARY KEY AUTOINCREMENT,
    folder_id        INTEGER REFERENCES folders(id) ON DELETE CASCADE,
    title            TEXT    NOT NULL,
    sort_order       REAL    NOT NULL DEFAULT 0,
    daily_new_limit  INTEGER NOT NULL DEFAULT 20 CHECK (daily_new_limit >= 0),
    created_at       REAL    NOT NULL,
    updated_at       REAL    NOT NULL
);
CREATE INDEX idx_documents_folder ON documents(folder_id, sort_order);

-- ---------------------------------------------------------------------
-- outline_nodes: SINGLE SOURCE OF TRUTH for outline, mind map and cards
-- ---------------------------------------------------------------------
CREATE TABLE outline_nodes (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    document_id   INTEGER NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
    parent_id     INTEGER REFERENCES outline_nodes(id) ON DELETE CASCADE,
    sort_order    REAL    NOT NULL,
    content       TEXT    NOT NULL DEFAULT '',
    note          TEXT,
    is_collapsed  INTEGER NOT NULL DEFAULT 0 CHECK (is_collapsed IN (0, 1)),
    qa_card_mode  TEXT    NOT NULL DEFAULT 'none'
                  CHECK (qa_card_mode IN ('none', 'note', 'children')),
    created_at    REAL    NOT NULL,
    updated_at    REAL    NOT NULL,
    CHECK (parent_id IS NULL OR parent_id <> id)
);
-- Ordered children of a parent within a document (outline render, tree walk).
CREATE INDEX idx_nodes_tree   ON outline_nodes(document_id, parent_id, sort_order);
-- FK lookups for cascades / recursive CTE descent.
CREATE INDEX idx_nodes_parent ON outline_nodes(parent_id);

-- A child must live in the same document as its parent.
CREATE TRIGGER trg_nodes_parent_same_doc_ins
BEFORE INSERT ON outline_nodes
WHEN NEW.parent_id IS NOT NULL
 AND (SELECT document_id FROM outline_nodes WHERE id = NEW.parent_id) IS NOT NEW.document_id
BEGIN
    SELECT RAISE(ABORT, 'outline_nodes: parent belongs to another document');
END;

CREATE TRIGGER trg_nodes_parent_same_doc_upd
BEFORE UPDATE OF parent_id, document_id ON outline_nodes
WHEN NEW.parent_id IS NOT NULL
 AND (SELECT document_id FROM outline_nodes WHERE id = NEW.parent_id) IS NOT NEW.document_id
BEGIN
    SELECT RAISE(ABORT, 'outline_nodes: parent belongs to another document');
END;

-- Moving a node to another document drags its cards along (denormalised document_id).
CREATE TRIGGER trg_nodes_move_document
AFTER UPDATE OF document_id ON outline_nodes
WHEN NEW.document_id IS NOT OLD.document_id
BEGIN
    UPDATE flashcards SET document_id = NEW.document_id WHERE node_id = NEW.id;
END;

-- Any node change bumps the owning document's updated_at.
CREATE TRIGGER trg_nodes_touch_doc_ins AFTER INSERT ON outline_nodes
BEGIN
    UPDATE documents SET updated_at = NEW.updated_at WHERE id = NEW.document_id;
END;
CREATE TRIGGER trg_nodes_touch_doc_upd AFTER UPDATE ON outline_nodes
BEGIN
    UPDATE documents SET updated_at = NEW.updated_at WHERE id = NEW.document_id;
END;

-- ---------------------------------------------------------------------
-- flashcards: scheduling projection of a node (holds NO text)
--   slot identity = (node_id, cloze_index):  0 = Q&A, N>=1 = {{cN::}}
-- ---------------------------------------------------------------------
CREATE TABLE flashcards (
    id              INTEGER PRIMARY KEY AUTOINCREMENT,
    document_id     INTEGER NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
    node_id         INTEGER NOT NULL REFERENCES outline_nodes(id) ON DELETE CASCADE,
    card_type       TEXT    NOT NULL CHECK (card_type IN ('qa_note', 'qa_children', 'cloze')),
    cloze_index     INTEGER NOT NULL DEFAULT 0 CHECK (cloze_index >= 0),
    is_suspended    INTEGER NOT NULL DEFAULT 0 CHECK (is_suspended IN (0, 1)),
    -- FSRS state
    state           TEXT    NOT NULL DEFAULT 'new'
                    CHECK (state IN ('new', 'learning', 'review', 'relearning')),
    due_at          REAL    NOT NULL,
    stability       REAL    NOT NULL DEFAULT 0 CHECK (stability >= 0),
    difficulty      REAL    NOT NULL DEFAULT 0 CHECK (difficulty >= 0 AND difficulty <= 10),
    elapsed_days    INTEGER NOT NULL DEFAULT 0,
    scheduled_days  INTEGER NOT NULL DEFAULT 0,
    learning_steps  INTEGER NOT NULL DEFAULT 0,
    reps            INTEGER NOT NULL DEFAULT 0,
    lapses          INTEGER NOT NULL DEFAULT 0,
    last_review_at  REAL,
    created_at      REAL    NOT NULL,
    CHECK ((card_type = 'cloze') = (cloze_index > 0))
);
CREATE UNIQUE INDEX idx_cards_slot     ON flashcards(node_id, cloze_index);
-- Daily queue: WHERE is_suspended = 0 AND state = ? AND due_at <= ?
CREATE INDEX        idx_cards_queue    ON flashcards(is_suspended, state, due_at);
-- Per-document counts / deck queues.
CREATE INDEX        idx_cards_document ON flashcards(document_id, state, due_at);
-- Mistake book: lapses >= 2.
CREATE INDEX        idx_cards_lapses   ON flashcards(lapses) WHERE lapses >= 2;

-- Guard: a card's document must equal its node's document.
CREATE TRIGGER trg_cards_doc_consistency
BEFORE INSERT ON flashcards
WHEN (SELECT document_id FROM outline_nodes WHERE id = NEW.node_id) IS NOT NEW.document_id
BEGIN
    SELECT RAISE(ABORT, 'flashcards: document_id does not match node');
END;

-- ---------------------------------------------------------------------
-- review_logs: append-only history. card_id SET NULL keeps stats after deletes.
-- ---------------------------------------------------------------------
CREATE TABLE review_logs (
    id                  INTEGER PRIMARY KEY AUTOINCREMENT,
    card_id             INTEGER REFERENCES flashcards(id) ON DELETE SET NULL,
    rating              INTEGER NOT NULL CHECK (rating BETWEEN 1 AND 4),
    state_before        TEXT    NOT NULL
                        CHECK (state_before IN ('new', 'learning', 'review', 'relearning')),
    stability_before    REAL    NOT NULL,
    difficulty_before   REAL    NOT NULL,
    elapsed_days        INTEGER NOT NULL,
    scheduled_days      INTEGER NOT NULL,
    review_duration_ms  INTEGER NOT NULL DEFAULT 0 CHECK (review_duration_ms >= 0),
    reviewed_at         REAL    NOT NULL
);
CREATE INDEX idx_logs_card ON review_logs(card_id, reviewed_at);
CREATE INDEX idx_logs_time ON review_logs(reviewed_at);

-- ---------------------------------------------------------------------
-- node_tags: #tag index maintained by the repository (TagParser)
-- ---------------------------------------------------------------------
CREATE TABLE node_tags (
    node_id  INTEGER NOT NULL REFERENCES outline_nodes(id) ON DELETE CASCADE,
    tag      TEXT    NOT NULL COLLATE NOCASE,
    PRIMARY KEY (node_id, tag)
) WITHOUT ROWID;
CREATE INDEX idx_tags_tag ON node_tags(tag, node_id);

-- ---------------------------------------------------------------------
-- media_assets: files in <AppSupport>/Media (imported from .apkg etc.)
-- ---------------------------------------------------------------------
CREATE TABLE media_assets (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    filename    TEXT    NOT NULL UNIQUE,
    sha1        TEXT    NOT NULL,
    byte_size   INTEGER NOT NULL CHECK (byte_size >= 0),
    created_at  REAL    NOT NULL
);
CREATE INDEX idx_media_sha1 ON media_assets(sha1);

-- ---------------------------------------------------------------------
-- anki_note_links: provenance of imported nodes → idempotent re-import / export guid
-- ---------------------------------------------------------------------
CREATE TABLE anki_note_links (
    node_id     INTEGER PRIMARY KEY REFERENCES outline_nodes(id) ON DELETE CASCADE,
    anki_guid   TEXT    NOT NULL UNIQUE,
    imported_at REAL    NOT NULL
);

-- ---------------------------------------------------------------------
-- app_settings: key/value JSON (FSRS parameters, retention, UI prefs)
-- ---------------------------------------------------------------------
CREATE TABLE app_settings (
    key    TEXT PRIMARY KEY,
    value  TEXT NOT NULL
) WITHOUT ROWID;

-- ---------------------------------------------------------------------
-- Full-text search (external-content FTS5 over outline_nodes)
-- trigram tokenizer: substring search that works for CJK (no word breaks).
-- Queries shorter than 3 characters fall back to LIKE in the repository.
-- ---------------------------------------------------------------------
CREATE VIRTUAL TABLE outline_nodes_fts USING fts5(
    content,
    note,
    content = 'outline_nodes',
    content_rowid = 'id',
    tokenize = 'trigram'
);

CREATE TRIGGER trg_nodes_fts_ins AFTER INSERT ON outline_nodes
BEGIN
    INSERT INTO outline_nodes_fts(rowid, content, note)
    VALUES (NEW.id, NEW.content, NEW.note);
END;

CREATE TRIGGER trg_nodes_fts_del AFTER DELETE ON outline_nodes
BEGIN
    INSERT INTO outline_nodes_fts(outline_nodes_fts, rowid, content, note)
    VALUES ('delete', OLD.id, OLD.content, OLD.note);
END;

CREATE TRIGGER trg_nodes_fts_upd AFTER UPDATE OF content, note ON outline_nodes
BEGIN
    INSERT INTO outline_nodes_fts(outline_nodes_fts, rowid, content, note)
    VALUES ('delete', OLD.id, OLD.content, OLD.note);
    INSERT INTO outline_nodes_fts(rowid, content, note)
    VALUES (NEW.id, NEW.content, NEW.note);
END;
