-- Shared schema for mobile (sqflite) and desktop (rusqlite/sqlx).
-- Rules: UUID text ids, UTC ISO-8601 timestamps, dates stored as Gregorian
-- yyyy-mm-dd (UI shows Jalali), soft deletes only (deleted = 1) so sync can merge.

CREATE TABLE cases (
  id          TEXT PRIMARY KEY,
  archive_no  TEXT NOT NULL,
  branch      TEXT NOT NULL,
  notified_on TEXT NOT NULL,
  duty        TEXT,
  description TEXT,
  expert_type TEXT NOT NULL DEFAULT 'single',
  expert_names TEXT NOT NULL DEFAULT '[]',  -- JSON array of expert full names (panel of experts)
  parties     TEXT,                          -- rendered party lines "نام - تلفن" (kept for search/export)
  party_contacts TEXT NOT NULL DEFAULT '[]', -- JSON array of {name, phone}: one entry per party
  phone       TEXT,                          -- contact phone number(s), separate field
  location    TEXT,
  fee_status  TEXT NOT NULL DEFAULT 'unpaid',
  status      TEXT NOT NULL DEFAULT 'open',
  branch_of   TEXT,                          -- legacy: old supplementary flow created a child case
  duties      TEXT NOT NULL DEFAULT '[]',    -- JSON array [{n,text,at}]: duty chain, n=0 initial, n>0 supplementary
  pinned      INTEGER NOT NULL DEFAULT 0,    -- pinned cases stay on top of the list
  pin_order   INTEGER NOT NULL DEFAULT 0,    -- manual order among pinned cases (smaller = first)
  created_at  TEXT NOT NULL,
  updated_at  TEXT NOT NULL,
  deleted     INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE notices (
  id          TEXT PRIMARY KEY,
  case_id     TEXT NOT NULL REFERENCES cases(id),
  kind        TEXT NOT NULL,
  received_on TEXT NOT NULL,
  due_on      TEXT,                       -- optional deadline for acting on this notice
  urgent      INTEGER NOT NULL DEFAULT 0,
  text        TEXT,
  done        INTEGER NOT NULL DEFAULT 0,
  created_at  TEXT NOT NULL,
  updated_at  TEXT NOT NULL,
  deleted     INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE actions (
  id          TEXT PRIMARY KEY,
  case_id     TEXT NOT NULL REFERENCES cases(id),
  kind        TEXT NOT NULL,
  done_on     TEXT NOT NULL,
  note        TEXT,
  result      TEXT,
  created_at  TEXT NOT NULL,
  updated_at  TEXT NOT NULL,
  deleted     INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE attachments (
  id          TEXT PRIMARY KEY,
  case_id     TEXT NOT NULL REFERENCES cases(id),
  notice_id   TEXT,
  action_id   TEXT,                        -- attachments can belong to an action too
  file_name   TEXT NOT NULL,
  stored_name TEXT NOT NULL,
  created_at  TEXT NOT NULL,
  updated_at  TEXT NOT NULL,
  deleted     INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE payments (
  id          TEXT PRIMARY KEY,
  case_id     TEXT NOT NULL REFERENCES cases(id),
  amount      TEXT NOT NULL,               -- free-form amount text (any currency / wording)
  paid_on     TEXT,                        -- Gregorian yyyy-mm-dd (UI shows Jalali)
  destination TEXT,                        -- kanoon | markaz (which expert body the fee went to)
  note        TEXT,
  created_at  TEXT NOT NULL,
  updated_at  TEXT NOT NULL,
  deleted     INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE templates (                    -- user-made text templates (نظریه، توضیحات، ...)
  id          TEXT PRIMARY KEY,
  name        TEXT NOT NULL,
  kind        TEXT NOT NULL,               -- which task it belongs to (opinion / description / ...)
  body        TEXT NOT NULL,               -- the text that gets inserted
  is_default  INTEGER NOT NULL DEFAULT 0,  -- at most one default per kind (set by the app)
  created_at  TEXT NOT NULL,
  updated_at  TEXT NOT NULL,
  deleted     INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE notes (                       -- free-form notes; case_id NULL = universal note
  id          TEXT PRIMARY KEY,
  case_id     TEXT,                        -- NULL for the app-wide scratchpad
  body        TEXT NOT NULL,
  created_at  TEXT NOT NULL,
  updated_at  TEXT NOT NULL,
  deleted     INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE todos (                       -- checklists; case_id NULL = universal to-do list
  id          TEXT PRIMARY KEY,
  case_id     TEXT,                        -- NULL for the app-wide to-do list
  text        TEXT NOT NULL,
  done        INTEGER NOT NULL DEFAULT 0,
  created_at  TEXT NOT NULL,
  updated_at  TEXT NOT NULL,
  deleted     INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX idx_notices_case ON notices(case_id);
CREATE INDEX idx_notes_case ON notes(case_id);
CREATE INDEX idx_todos_case ON todos(case_id);
CREATE INDEX idx_actions_case ON actions(case_id);
CREATE INDEX idx_attach_case  ON attachments(case_id);
CREATE INDEX idx_attach_action ON attachments(action_id);
CREATE INDEX idx_payments_case ON payments(case_id);
CREATE INDEX idx_templates_kind ON templates(kind, is_default);
CREATE INDEX idx_cases_status ON cases(status, deleted);
CREATE INDEX idx_cases_archive ON cases(archive_no);
CREATE INDEX idx_cases_branch ON cases(branch);
CREATE INDEX idx_notices_due ON notices(due_on);
