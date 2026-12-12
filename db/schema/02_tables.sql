-- Tables, keys and constraints for the approved model (MODEL.md).
-- Every foreign key is ON DELETE RESTRICT except student_billing_contact_fk (F6), which
-- is NO ACTION DEFERRABLE INITIALLY DEFERRED because PostgreSQL never defers RESTRICT.

-- People -------------------------------------------------------------------------------

CREATE TABLE staff_member (
    staff_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name  text    NOT NULL CHECK (btrim(full_name) <> ''),
    role       text    NOT NULL CHECK (role IN ('MANAGER', 'ADMIN', 'TUTOR', 'SYSTEM')),
    is_active  boolean NOT NULL DEFAULT true,
    -- Target of tutor_is_tutor_staff_fk, so only TUTOR staff can be tutors.
    CONSTRAINT staff_member_id_role_unique UNIQUE (staff_id, role)
);
COMMENT ON TABLE staff_member IS 'Everyone who changes data, including the "Data migration" system account. Every recorded change names one of these rows.';

CREATE TABLE tutor (
    tutor_id bigint PRIMARY KEY,
    role     text   NOT NULL DEFAULT 'TUTOR' CHECK (role = 'TUTOR'),
    -- A tutor must be a staff member whose role is TUTOR. The same key stops that staff
    -- member's role being changed while they are a tutor.
    CONSTRAINT tutor_is_tutor_staff_fk FOREIGN KEY (tutor_id, role)
        REFERENCES staff_member (staff_id, role) ON DELETE RESTRICT
);
COMMENT ON TABLE tutor IS 'Subtype of staff_member: a tutor is a staff member, with the TUTOR role, who teaches.';

CREATE TABLE subject (
    subject_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name       text NOT NULL UNIQUE CHECK (btrim(name) <> '')
);

CREATE TABLE tutor_subject (
    tutor_id   bigint NOT NULL REFERENCES tutor (tutor_id) ON DELETE RESTRICT,
    subject_id bigint NOT NULL REFERENCES subject (subject_id) ON DELETE RESTRICT,
    PRIMARY KEY (tutor_id, subject_id)
);
COMMENT ON TABLE tutor_subject IS 'Subjects each tutor is officially listed for (tutors.csv).';

CREATE TABLE guardian (
    guardian_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name   text    NOT NULL CHECK (btrim(full_name) <> ''),
    phone       text    NOT NULL CONSTRAINT guardian_phone_format CHECK (phone ~ '^0[0-9]{9}$'),
    email       text    NOT NULL CONSTRAINT guardian_email_unique UNIQUE
                        CONSTRAINT guardian_email_lower_case CHECK (email = lower(email))
                        CONSTRAINT guardian_email_format CHECK (email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
    is_active   boolean NOT NULL DEFAULT true
);
COMMENT ON TABLE guardian IS 'Parents, legal guardians and other authorised contacts. Emails are stored lower-case so uniqueness ignores letter case.';

CREATE TABLE student (
    student_id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name           text    NOT NULL CHECK (btrim(full_name) <> ''),
    billing_guardian_id bigint  NOT NULL,
    is_active           boolean NOT NULL DEFAULT true
);

CREATE TABLE student_guardian (
    student_id   bigint NOT NULL REFERENCES student (student_id) ON DELETE RESTRICT,
    guardian_id  bigint NOT NULL REFERENCES guardian (guardian_id) ON DELETE RESTRICT,
    relationship text   NOT NULL CHECK (relationship IN ('PARENT', 'GUARDIAN', 'AUTHORISED_CONTACT')),
    PRIMARY KEY (student_id, guardian_id)
);

-- F6: the billing contact must be one of the student's own guardians. Deferred to COMMIT
-- so a student and their first guardian link can be created, or the billing contact
-- swapped, inside one transaction.
ALTER TABLE student
    ADD CONSTRAINT student_billing_contact_fk
    FOREIGN KEY (student_id, billing_guardian_id)
    REFERENCES student_guardian (student_id, guardian_id)
    ON DELETE NO ACTION DEFERRABLE INITIALLY DEFERRED;

-- Rates --------------------------------------------------------------------------------

CREATE TABLE student_rate (
    rate_id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    student_id      bigint       NOT NULL REFERENCES student (student_id) ON DELETE RESTRICT,
    hourly_rate_ghs numeric(8,2) NOT NULL CHECK (hourly_rate_ghs >= 0),
    effective_from  date         NOT NULL,
    recorded_by     bigint       NOT NULL REFERENCES staff_member (staff_id) ON DELETE RESTRICT,
    recorded_at     timestamptz  NOT NULL,
    voided_by       bigint       REFERENCES staff_member (staff_id) ON DELETE RESTRICT,
    voided_at       timestamptz,
    void_reason     text CONSTRAINT student_rate_void_reason_length CHECK (char_length(void_reason) <= 500),
    -- Target of charge_rate_fk (F15), so a charge can only use its own student's rate.
    CONSTRAINT student_rate_id_student_unique UNIQUE (rate_id, student_id),
    CONSTRAINT student_rate_void_complete CHECK (
        (voided_by IS NULL AND voided_at IS NULL AND void_reason IS NULL)
        OR (voided_by IS NOT NULL AND voided_at IS NOT NULL AND btrim(void_reason) <> ''))
);
COMMENT ON TABLE student_rate IS 'Insert-only hourly-rate history. A wrong entry is voided (who, when, why), never edited or deleted.';

-- At most one valid (not voided) rate per student per effective date.
CREATE UNIQUE INDEX student_rate_one_valid_per_date
    ON student_rate (student_id, effective_from)
    WHERE voided_at IS NULL;

-- Sessions -----------------------------------------------------------------------------

CREATE TABLE session (
    session_id     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tutor_id       bigint      NOT NULL REFERENCES tutor (tutor_id) ON DELETE RESTRICT,
    subject_id     bigint      NOT NULL REFERENCES subject (subject_id) ON DELETE RESTRICT,
    session_format text        NOT NULL DEFAULT 'ONE_TO_ONE' CHECK (session_format IN ('ONE_TO_ONE', 'GROUP')),
    capacity       smallint    NOT NULL DEFAULT 1,
    starts_at      timestamptz NOT NULL,
    ends_at        timestamptz NOT NULL,
    status         text        NOT NULL DEFAULT 'SCHEDULED' CHECK (status IN ('SCHEDULED', 'DELIVERED', 'CANCELLED')),
    CONSTRAINT session_ends_after_start CHECK (ends_at > starts_at),
    CONSTRAINT session_format_capacity CHECK (
        (session_format = 'ONE_TO_ONE' AND capacity = 1)
        OR (session_format = 'GROUP' AND capacity >= 2)),
    -- The rule that must never break: a tutor is never in two overlapping sessions that
    -- hold the slot. '[)' makes ranges half-open, so 17:00-18:00 and 18:00-19:00 do not
    -- clash. Cancelled sessions free the slot.
    CONSTRAINT session_no_tutor_overlap EXCLUDE USING gist (
        tutor_id WITH =,
        tstzrange(starts_at, ends_at, '[)') WITH &&
    ) WHERE (status <> 'CANCELLED')
);
COMMENT ON TABLE session IS 'A booked slot for one tutor. status is the tutor''s side: SCHEDULED, DELIVERED or CANCELLED.';

CREATE TABLE session_event (
    event_id     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    session_id   bigint      NOT NULL REFERENCES session (session_id) ON DELETE RESTRICT,
    event_type     text        NOT NULL CHECK (event_type IN ('BOOKED', 'RESCHEDULED', 'DETAILS_CHANGED',
                       'CANCELLED', 'REINSTATED', 'DELIVERED', 'DELIVERY_REVOKED')),
    tutor_id       bigint      NOT NULL REFERENCES tutor (tutor_id) ON DELETE RESTRICT,
    subject_id     bigint      NOT NULL REFERENCES subject (subject_id) ON DELETE RESTRICT,
    session_format text        NOT NULL,
    capacity       smallint    NOT NULL,
    starts_at      timestamptz NOT NULL,
    ends_at        timestamptz NOT NULL,
    initiated_by   text        CHECK (initiated_by IN ('STUDENT', 'GUARDIAN', 'TUTOR', 'CENTRE')),
    reason         text        CONSTRAINT session_event_reason_length CHECK (char_length(reason) <= 500),
    recorded_by    bigint      NOT NULL REFERENCES staff_member (staff_id) ON DELETE RESTRICT,
    recorded_at    timestamptz NOT NULL
);
COMMENT ON TABLE session_event IS 'Business history of each session, written only by triggers. Each row holds the session as it stood after the event.';

CREATE TABLE session_participant (
    session_id bigint NOT NULL REFERENCES session (session_id) ON DELETE RESTRICT,
    student_id bigint NOT NULL REFERENCES student (student_id) ON DELETE RESTRICT,
    attendance text   CHECK (attendance IN ('ATTENDED', 'NO_SHOW', 'WITHDRAWN')),
    PRIMARY KEY (session_id, student_id)
);
COMMENT ON COLUMN session_participant.attendance IS 'Empty until recorded. WITHDRAWN means this student''s own place was cancelled.';

-- Billing ------------------------------------------------------------------------------

CREATE TABLE charge (
    charge_id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    session_id         bigint        NOT NULL,
    student_id         bigint        NOT NULL,
    rate_id            bigint        NOT NULL,
    hourly_rate_ghs    numeric(8,2)  NOT NULL,
    duration_minutes   integer       NOT NULL CHECK (duration_minutes > 0),
    amount_ghs         numeric(10,2) NOT NULL,
    -- What was billed, as it stood when the charge was made, so later changes to the
    -- session or to the student's billing contact never rewrite an old statement line.
    billed_guardian_id bigint        NOT NULL REFERENCES guardian (guardian_id) ON DELETE RESTRICT,
    session_starts_at  timestamptz   NOT NULL,
    subject_id         bigint        NOT NULL REFERENCES subject (subject_id) ON DELETE RESTRICT,
    tutor_id           bigint        NOT NULL REFERENCES tutor (tutor_id) ON DELETE RESTRICT,
    reverses_charge_id bigint        UNIQUE REFERENCES charge (charge_id) ON DELETE RESTRICT,
    recorded_by        bigint        NOT NULL REFERENCES staff_member (staff_id) ON DELETE RESTRICT,
    recorded_at        timestamptz   NOT NULL,
    CONSTRAINT charge_participant_fk FOREIGN KEY (session_id, student_id)
        REFERENCES session_participant (session_id, student_id) ON DELETE RESTRICT,
    CONSTRAINT charge_rate_fk FOREIGN KEY (rate_id, student_id)
        REFERENCES student_rate (rate_id, student_id) ON DELETE RESTRICT,
    CONSTRAINT charge_amount_matches CHECK (abs(amount_ghs) = round(hourly_rate_ghs * duration_minutes / 60.0, 2)),
    CONSTRAINT charge_sign CHECK (
        (reverses_charge_id IS NULL AND amount_ghs >= 0)
        OR (reverses_charge_id IS NOT NULL AND amount_ghs <= 0))
);
COMMENT ON TABLE charge IS 'Append-only billing ledger. A charge is added when a participant is marked ATTENDED; a correction adds a reversal line. Each line keeps who was billed and the session''s date, subject and tutor as they were at billing time.';

-- Notes --------------------------------------------------------------------------------

CREATE TABLE progress_note (
    note_id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    session_id         bigint      NOT NULL,
    student_id         bigint      NOT NULL,
    author_id          bigint      NOT NULL REFERENCES tutor (tutor_id) ON DELETE RESTRICT,
    body               text        NOT NULL CHECK (btrim(body) <> ''),
    supersedes_note_id bigint      UNIQUE,
    recorded_by        bigint      NOT NULL REFERENCES staff_member (staff_id) ON DELETE RESTRICT,
    recorded_at        timestamptz NOT NULL,
    CONSTRAINT progress_note_participant_fk FOREIGN KEY (session_id, student_id)
        REFERENCES session_participant (session_id, student_id) ON DELETE RESTRICT,
    CONSTRAINT progress_note_id_participant_unique UNIQUE (note_id, session_id, student_id),
    -- An amendment must belong to the same participant as the note it supersedes.
    CONSTRAINT progress_note_supersedes_fk FOREIGN KEY (supersedes_note_id, session_id, student_id)
        REFERENCES progress_note (note_id, session_id, student_id) ON DELETE RESTRICT
);
COMMENT ON TABLE progress_note IS 'Append-only free-form notes. An amendment is a new note that supersedes the old one.';

-- Audit --------------------------------------------------------------------------------

CREATE TABLE audit_log (
    audit_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    table_name text        NOT NULL,
    row_key    jsonb       NOT NULL,
    action     text        NOT NULL CHECK (action IN ('INSERT', 'UPDATE', 'DELETE')),
    old_row    jsonb,
    new_row    jsonb,
    changed_by bigint      NOT NULL REFERENCES staff_member (staff_id) ON DELETE RESTRICT,
    changed_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
COMMENT ON TABLE audit_log IS 'Technical history of every row changed in place. No foreign key to the audited row, so the log outlives it.';

-- Legacy import ------------------------------------------------------------------------

-- The three CSV files, every field as text, exactly as supplied.
CREATE TABLE legacy.session_row (
    session_id       text PRIMARY KEY,
    student_name     text,
    guardian_name    text,
    guardian_phone   text,
    guardian_email   text,
    tutor            text,
    subject          text,
    scheduled_for    text,
    duration_min     text,
    status           text,
    rescheduled_from text,
    hourly_rate_ghs  text,
    progress_notes   text
);

CREATE TABLE legacy.rate_change_row (
    student_name   text,
    old_rate_ghs   text,
    new_rate_ghs   text,
    effective_from text,
    changed_by     text
);

CREATE TABLE legacy.tutor_row (
    tutor    text,
    subjects text
);

CREATE TABLE legacy.session_map (
    legacy_session_id text PRIMARY KEY REFERENCES legacy.session_row (session_id) ON DELETE RESTRICT,
    disposition       text   NOT NULL CHECK (disposition IN ('IMPORTED', 'MERGED_AS_HISTORY', 'QUARANTINED')),
    session_id        bigint REFERENCES public.session (session_id) ON DELETE RESTRICT,
    CONSTRAINT session_map_target CHECK ((disposition = 'QUARANTINED') = (session_id IS NULL))
);
COMMENT ON TABLE legacy.session_map IS 'What each legacy session row became.';

CREATE TABLE legacy.import_issue (
    issue_id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    source_file       text NOT NULL,
    legacy_session_id text REFERENCES legacy.session_row (session_id) ON DELETE RESTRICT,
    issue_type        text NOT NULL CHECK (issue_type IN ('DOUBLE_BOOKING', 'SUBJECT_NOT_LISTED',
                          'RATE_NOT_HISTORICAL', 'NOTE_SUBJECT_MISMATCH', 'EMAIL_CASE_VARIANT')),
    detail            text NOT NULL,
    resolution        text NOT NULL
);
COMMENT ON TABLE legacy.import_issue IS 'Every data-quality problem found in the legacy files, with the decision taken.';

-- Indexes on foreign keys, for joins and for the checks RESTRICT makes when a parent row is
-- deleted. Primary keys, unique constraints and the exclusion constraint (tutor_id first)
-- already cover the rest. The staff "who" columns (recorded_by, voided_by, changed_by) are
-- deliberately not indexed: staff are deactivated, never deleted, and nothing looks rows up
-- by who recorded them, so an index would only slow every insert.

CREATE INDEX student_billing_guardian_idx   ON student (billing_guardian_id);
CREATE INDEX student_guardian_guardian_idx  ON student_guardian (guardian_id);
CREATE INDEX session_subject_idx            ON session (subject_id);
CREATE INDEX session_starts_at_idx          ON session (starts_at);
CREATE INDEX session_event_session_idx      ON session_event (session_id);
CREATE INDEX session_participant_student_idx ON session_participant (student_id);
CREATE INDEX charge_participant_idx         ON charge (session_id, student_id);
CREATE INDEX progress_note_participant_idx  ON progress_note (session_id, student_id);
CREATE INDEX progress_note_author_idx       ON progress_note (author_id);
CREATE INDEX tutor_subject_subject_idx      ON tutor_subject (subject_id);
CREATE INDEX session_event_tutor_idx        ON session_event (tutor_id);
CREATE INDEX session_event_subject_idx      ON session_event (subject_id);
CREATE INDEX charge_rate_idx                ON charge (rate_id);
CREATE INDEX charge_billed_guardian_idx     ON charge (billed_guardian_id);
CREATE INDEX charge_subject_idx             ON charge (subject_id);
CREATE INDEX charge_tutor_idx               ON charge (tutor_id);
