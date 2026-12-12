-- Builds the operational data from the legacy rows using the same rules and triggers as
-- live use: sessions are booked, rescheduled, delivered or cancelled step by step, and
-- recording attendance creates the charges. One transaction: all or nothing.

BEGIN;

DO $$
BEGIN
    PERFORM set_config('app.actor_id', (SELECT staff_id::text FROM staff_member WHERE role = 'SYSTEM'), true);
END $$;

-- Staff ---------------------------------------------------------------------------------

-- rate_changes.csv names its actor by role ("Centre manager"); it becomes a MANAGER staff
-- row with that name (A12).
INSERT INTO staff_member (full_name, role)
SELECT DISTINCT changed_by, 'MANAGER' FROM legacy.rate_change_row ORDER BY 1;

WITH new_tutor AS (
    INSERT INTO staff_member (full_name, role)
    SELECT tutor, 'TUTOR' FROM legacy.tutor_row ORDER BY tutor
    RETURNING staff_id
)
INSERT INTO tutor (tutor_id) SELECT staff_id FROM new_tutor;

-- Subjects and tutor listings -------------------------------------------------------------

INSERT INTO subject (name)
SELECT btrim(listed) FROM legacy.tutor_row, unnest(string_to_array(subjects, ';')) AS listed
UNION
SELECT subject FROM legacy.session_row
ORDER BY 1;

INSERT INTO tutor_subject (tutor_id, subject_id)
SELECT sm.staff_id, sub.subject_id
FROM legacy.tutor_row tr
CROSS JOIN LATERAL unnest(string_to_array(tr.subjects, ';')) AS listed(name)
JOIN staff_member sm ON sm.full_name = tr.tutor AND sm.role = 'TUTOR'
JOIN subject sub ON sub.name = btrim(listed.name);

-- Guardians and students ------------------------------------------------------------------

-- One guardian per distinct email, ignoring letter case (D4).
INSERT INTO guardian (full_name, phone, email)
SELECT DISTINCT ON (lower(guardian_email)) guardian_name, guardian_phone, lower(guardian_email)
FROM legacy.session_row
ORDER BY lower(guardian_email), session_id::int;

INSERT INTO student (full_name, billing_guardian_id)
SELECT DISTINCT ON (sr.student_name) sr.student_name, g.guardian_id
FROM legacy.session_row sr
JOIN guardian g ON g.email = lower(sr.guardian_email)
ORDER BY sr.student_name, sr.session_id::int;

-- The billing contact must be a linked guardian; checked at COMMIT (F6).
INSERT INTO student_guardian (student_id, guardian_id, relationship)
SELECT student_id, billing_guardian_id, 'PARENT' FROM student;

-- Rates (D3) ------------------------------------------------------------------------------

-- Opening rates from 2025-02-01, the earliest evidence: the old rate where a change was
-- logged, otherwise the CSV rate. A student with two different CSV rates would break the
-- unique index and stop the import.
INSERT INTO student_rate (student_id, hourly_rate_ghs, effective_from)
SELECT st.student_id, coalesce(first_change.old_rate_ghs, csv.hourly_rate_ghs)::numeric, DATE '2025-02-01'
FROM student st
JOIN (SELECT DISTINCT student_name, hourly_rate_ghs FROM legacy.session_row) csv
  ON csv.student_name = st.full_name
LEFT JOIN (SELECT DISTINCT ON (student_name) student_name, old_rate_ghs
           FROM legacy.rate_change_row
           ORDER BY student_name, effective_from::date) first_change
  ON first_change.student_name = st.full_name;

-- Logged changes, recorded as the staff member named in changed_by.
DO $$
DECLARE
    c record;
BEGIN
    FOR c IN
        SELECT st.student_id, rc.new_rate_ghs, rc.effective_from, sm.staff_id
        FROM legacy.rate_change_row rc
        JOIN student st      ON st.full_name = rc.student_name
        JOIN staff_member sm ON sm.full_name = rc.changed_by
        ORDER BY rc.effective_from::date, rc.student_name
    LOOP
        PERFORM set_config('app.actor_id', c.staff_id::text, true);
        INSERT INTO student_rate (student_id, hourly_rate_ghs, effective_from)
        VALUES (c.student_id, c.new_rate_ghs::numeric, c.effective_from::date);
    END LOOP;
    PERFORM set_config('app.actor_id', (SELECT staff_id::text FROM staff_member WHERE role = 'SYSTEM'), true);
END $$;

-- Sessions ----------------------------------------------------------------------------------

-- Each legacy row (except RESCHEDULED rows, which become history) is replayed:
--   1. book it at the first slot of its reschedule chain, with its student;
--   2. move it through each later slot (RESCHEDULED events);
--   3. deliver or cancel it, and record attendance (which creates the charge);
--   4. attach its progress note.
-- Rows are processed in legacy ID order. If the exclusion constraint rejects a row, the
-- tutor is already booked by an earlier row: the row is quarantined, not imported (D1).
DO $$
DECLARE
    r            legacy.session_row;
    v_step       record;
    v_session_id bigint;
    v_student_id bigint;
    v_tutor_id   bigint;
    v_subject_id bigint;
    v_conflict   text;
BEGIN
    FOR r IN SELECT * FROM legacy.session_row WHERE status <> 'RESCHEDULED' ORDER BY session_id::int LOOP
        SELECT student_id INTO v_student_id FROM student WHERE full_name = r.student_name;
        SELECT staff_id   INTO v_tutor_id   FROM staff_member WHERE full_name = r.tutor AND role = 'TUTOR';
        SELECT subject_id INTO v_subject_id FROM subject WHERE name = r.subject;
        v_session_id := NULL;

        BEGIN
            FOR v_step IN
                WITH RECURSIVE chain AS (
                    SELECT sr.session_id, sr.student_name, sr.tutor, sr.subject, sr.scheduled_for,
                           sr.duration_min, sr.rescheduled_from, 0 AS depth
                    FROM legacy.session_row sr
                    WHERE sr.session_id = r.session_id
                    UNION ALL
                    SELECT prev.session_id, prev.student_name, prev.tutor, prev.subject, prev.scheduled_for,
                           prev.duration_min, prev.rescheduled_from, chain.depth + 1
                    FROM chain
                    JOIN legacy.session_row prev
                      ON prev.status = 'RESCHEDULED'
                     AND prev.student_name = chain.student_name
                     AND prev.tutor = chain.tutor
                     AND prev.subject = chain.subject
                     AND prev.scheduled_for = chain.rescheduled_from
                )
                SELECT session_id, rescheduled_from,
                       scheduled_for::timestamp AT TIME ZONE 'Africa/Accra' AS starts_at,
                       (scheduled_for::timestamp + make_interval(mins => duration_min::int)) AT TIME ZONE 'Africa/Accra' AS ends_at
                FROM chain
                ORDER BY depth DESC
            LOOP
                IF v_session_id IS NULL THEN
                    PERFORM set_config('app.change_reason', format('Imported from legacy row %s', v_step.session_id), true);
                    INSERT INTO session (tutor_id, subject_id, starts_at, ends_at)
                    VALUES (v_tutor_id, v_subject_id, v_step.starts_at, v_step.ends_at)
                    RETURNING session_id INTO v_session_id;
                    INSERT INTO session_participant (session_id, student_id) VALUES (v_session_id, v_student_id);
                ELSE
                    PERFORM set_config('app.change_reason',
                        format('Legacy row %s: rescheduled from %s', v_step.session_id, v_step.rescheduled_from), true);
                    UPDATE session SET starts_at = v_step.starts_at, ends_at = v_step.ends_at
                    WHERE session_id = v_session_id;
                END IF;

                IF v_step.session_id <> r.session_id THEN
                    INSERT INTO legacy.session_map (legacy_session_id, disposition, session_id)
                    VALUES (v_step.session_id, 'MERGED_AS_HISTORY', v_session_id);
                END IF;
            END LOOP;

            PERFORM set_config('app.change_reason', format('Legacy row %s: %s', r.session_id, r.status), true);
            IF r.status IN ('COMPLETED', 'NO_SHOW') THEN
                UPDATE session SET status = 'DELIVERED' WHERE session_id = v_session_id;
                UPDATE session_participant
                SET attendance = CASE r.status WHEN 'COMPLETED' THEN 'ATTENDED' ELSE 'NO_SHOW' END
                WHERE session_id = v_session_id AND student_id = v_student_id;
            ELSIF r.status = 'CANCELLED' THEN
                UPDATE session SET status = 'CANCELLED' WHERE session_id = v_session_id;
            ELSE
                RAISE EXCEPTION 'Legacy row % has an unknown status %', r.session_id, r.status;
            END IF;

            IF r.progress_notes IS NOT NULL THEN
                INSERT INTO progress_note (session_id, student_id, author_id, body)
                VALUES (v_session_id, v_student_id, v_tutor_id, r.progress_notes);
            END IF;

            INSERT INTO legacy.session_map (legacy_session_id, disposition, session_id)
            VALUES (r.session_id, 'IMPORTED', v_session_id);

        EXCEPTION WHEN exclusion_violation THEN
            SELECT m.legacy_session_id INTO v_conflict
            FROM session s
            JOIN legacy.session_map m ON m.session_id = s.session_id AND m.disposition = 'IMPORTED'
            WHERE s.tutor_id = v_tutor_id
              AND s.status <> 'CANCELLED'
              AND tstzrange(s.starts_at, s.ends_at, '[)') &&
                  tstzrange(r.scheduled_for::timestamp AT TIME ZONE 'Africa/Accra',
                            (r.scheduled_for::timestamp + make_interval(mins => r.duration_min::int)) AT TIME ZONE 'Africa/Accra', '[)')
            ORDER BY m.legacy_session_id::int
            LIMIT 1;

            INSERT INTO legacy.session_map (legacy_session_id, disposition, session_id)
            VALUES (r.session_id, 'QUARANTINED', NULL);
            INSERT INTO legacy.import_issue (source_file, legacy_session_id, issue_type, detail, resolution)
            VALUES ('sessions.csv', r.session_id, 'DOUBLE_BOOKING',
                    format('%s is already booked at %s by legacy row %s', r.tutor, r.scheduled_for, v_conflict),
                    'Not imported as a booking; kept in legacy.session_row for the manager to investigate (D1).');
        END;
    END LOOP;
    PERFORM set_config('app.change_reason', '', true);
END $$;

-- Data-quality issues -----------------------------------------------------------------------

INSERT INTO legacy.import_issue (source_file, legacy_session_id, issue_type, detail, resolution)
SELECT 'sessions.csv', sr.session_id, 'SUBJECT_NOT_LISTED',
       format('%s is not listed for %s in tutors.csv', sr.tutor, sr.subject),
       'Kept as recorded; the tutor-subject rule applies to new and changed bookings only (D2).'
FROM legacy.session_row sr
WHERE NOT EXISTS (
    SELECT 1
    FROM legacy.tutor_row tr, unnest(string_to_array(tr.subjects, ';')) AS listed
    WHERE tr.tutor = sr.tutor AND btrim(listed) = sr.subject)
ORDER BY sr.session_id::int;

INSERT INTO legacy.import_issue (source_file, legacy_session_id, issue_type, detail, resolution)
SELECT 'sessions.csv', sr.session_id, 'RATE_NOT_HISTORICAL',
       format('CSV shows %s GHS, but the rate on %s was %s GHS',
              sr.hourly_rate_ghs, sr.scheduled_for::timestamp::date, vr.hourly_rate_ghs),
       'The CSV rate column holds the current rate; charges use the rebuilt rate history (D3).'
FROM legacy.session_row sr
JOIN student st ON st.full_name = sr.student_name
CROSS JOIN LATERAL valid_rate_on(st.student_id, sr.scheduled_for::timestamp::date) vr
WHERE vr.hourly_rate_ghs <> sr.hourly_rate_ghs::numeric
ORDER BY sr.session_id::int;

-- A note names another subject's topic: fractions or decimals outside Maths, or essays or
-- reading aloud in Maths or Science.
INSERT INTO legacy.import_issue (source_file, legacy_session_id, issue_type, detail, resolution)
SELECT 'sessions.csv', sr.session_id, 'NOTE_SUBJECT_MISMATCH',
       format('%s session note reads: %s', sr.subject, sr.progress_notes),
       CASE WHEN m.disposition = 'QUARANTINED'
            THEN 'Kept with the quarantined legacy row (D1, D5).'
            ELSE 'Imported exactly as written and flagged; never moved or rewritten (D5).' END
FROM legacy.session_row sr
JOIN legacy.session_map m ON m.legacy_session_id = sr.session_id
WHERE sr.progress_notes IS NOT NULL
  AND (   (sr.progress_notes ~* '(fraction|decimal)' AND sr.subject <> 'Maths')
       OR (sr.progress_notes ~* '(essay|reading aloud)' AND sr.subject IN ('Maths', 'Science')))
ORDER BY sr.session_id::int;

INSERT INTO legacy.import_issue (source_file, legacy_session_id, issue_type, detail, resolution)
SELECT 'sessions.csv', sr.session_id, 'EMAIL_CASE_VARIANT',
       format('Guardian email written as %s', sr.guardian_email),
       'Stored lower-case and matched to the same guardian (D4).'
FROM legacy.session_row sr
WHERE sr.guardian_email <> lower(sr.guardian_email)
ORDER BY sr.session_id::int;

COMMIT;
