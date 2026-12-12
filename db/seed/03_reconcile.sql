-- Reconciliation checks R1-R11 (MODEL.md section 9.5). Each compares what the legacy files
-- say with what was imported. The build fails if any check fails.

CREATE TEMP TABLE reconciliation (
    check_id    text,
    description text,
    expected    text,
    actual      text
);

WITH
raw AS (
    SELECT sr.*, m.disposition, m.session_id AS new_session_id
    FROM legacy.session_row sr
    LEFT JOIN legacy.session_map m ON m.legacy_session_id = sr.session_id
),
priced AS (  -- imported COMPLETED rows, priced at the rate of their day
    SELECT raw.hourly_rate_ghs::numeric AS csv_rate,
           vr.hourly_rate_ghs           AS day_rate,
           raw.duration_min::int        AS minutes
    FROM raw
    JOIN student st ON st.full_name = raw.student_name
    CROSS JOIN LATERAL valid_rate_on(st.student_id, raw.scheduled_for::timestamp::date) vr
    WHERE raw.status = 'COMPLETED' AND raw.disposition = 'IMPORTED'
),
money AS (
    SELECT
        (SELECT sum(hourly_rate_ghs::numeric * duration_min::int / 60.0) FROM raw WHERE status = 'COMPLETED')::numeric(10,2) AS naive,
        (SELECT sum(hourly_rate_ghs::numeric * duration_min::int / 60.0) FROM raw
         WHERE status = 'COMPLETED' AND disposition = 'QUARANTINED')::numeric(10,2)                                   AS quarantined,
        (SELECT sum((csv_rate - day_rate) * minutes / 60.0) FROM priced)::numeric(10,2)                                AS corrections,
        (SELECT sum(day_rate * minutes / 60.0) FROM priced)::numeric(10,2)                                             AS expected_ledger,
        (SELECT sum(amount_ghs) FROM charge)::numeric(10,2)                                                            AS ledger
)
INSERT INTO reconciliation (check_id, description, expected, actual)
VALUES
('R1a', 'Legacy session rows loaded',            '41', (SELECT count(*) FROM legacy.session_row)::text),
('R1b', 'Legacy rate-change rows loaded',        '2',  (SELECT count(*) FROM legacy.rate_change_row)::text),
('R1c', 'Legacy tutor rows loaded',              '4',  (SELECT count(*) FROM legacy.tutor_row)::text),

('R2a', 'Every legacy row has one disposition',  (SELECT count(*) FROM raw)::text, (SELECT count(*) FROM legacy.session_map)::text),
('R2b', 'Rows imported as sessions',             '38', (SELECT count(*) FROM raw WHERE disposition = 'IMPORTED')::text),
('R2c', 'Rows merged into a session history',    '2',  (SELECT count(*) FROM raw WHERE disposition = 'MERGED_AS_HISTORY')::text),
('R2d', 'Rows quarantined',                      '1',  (SELECT count(*) FROM raw WHERE disposition = 'QUARANTINED')::text),

('R3a', 'COMPLETED rows = attended participants + quarantined',
        (SELECT count(*) FROM raw WHERE status = 'COMPLETED')::text,
        ((SELECT count(*) FROM session_participant WHERE attendance = 'ATTENDED')
         + (SELECT count(*) FROM raw WHERE status = 'COMPLETED' AND disposition = 'QUARANTINED'))::text),
('R3b', 'NO_SHOW rows = no-show participants',
        (SELECT count(*) FROM raw WHERE status = 'NO_SHOW')::text,
        (SELECT count(*) FROM session_participant WHERE attendance = 'NO_SHOW')::text),
('R3c', 'CANCELLED rows = cancelled sessions',
        (SELECT count(*) FROM raw WHERE status = 'CANCELLED')::text,
        (SELECT count(*) FROM session WHERE status = 'CANCELLED')::text),
('R3d', 'RESCHEDULED rows = RESCHEDULED events',
        (SELECT count(*) FROM raw WHERE status = 'RESCHEDULED')::text,
        (SELECT count(*) FROM session_event WHERE event_type = 'RESCHEDULED')::text),

('R4',  'Imported sessions that differ from their source row', '0',
        (SELECT count(*)
         FROM raw
         JOIN session s       ON s.session_id = raw.new_session_id
         JOIN session_participant sp ON sp.session_id = s.session_id
         JOIN student st      ON st.student_id = sp.student_id
         JOIN staff_member t  ON t.staff_id = s.tutor_id
         JOIN subject sub     ON sub.subject_id = s.subject_id
         WHERE raw.disposition = 'IMPORTED'
           AND (st.full_name, t.full_name, sub.name, s.starts_at, s.ends_at)
               IS DISTINCT FROM
               (raw.student_name, raw.tutor, raw.subject,
                raw.scheduled_for::timestamp AT TIME ZONE 'Africa/Accra',
                (raw.scheduled_for::timestamp + make_interval(mins => raw.duration_min::int)) AT TIME ZONE 'Africa/Accra'))::text),

('R5a', 'Students',  (SELECT count(DISTINCT student_name) FROM raw)::text,          (SELECT count(*) FROM student)::text),
('R5b', 'Guardians (emails ignoring letter case)',
        (SELECT count(DISTINCT lower(guardian_email)) FROM raw)::text,              (SELECT count(*) FROM guardian)::text),
('R5c', 'Tutors',    (SELECT count(*) FROM legacy.tutor_row)::text,                  (SELECT count(*) FROM tutor)::text),
('R5d', 'Subjects',  '4',                                                            (SELECT count(*) FROM subject)::text),
('R5e', 'Tutor-subject listings',
        (SELECT count(*) FROM legacy.tutor_row, unnest(string_to_array(subjects, ';')))::text,
        (SELECT count(*) FROM tutor_subject)::text),

('R6a', 'Rows whose CSV rate differs from the student''s current rate', '0',
        (SELECT count(*)
         FROM raw
         JOIN student st ON st.full_name = raw.student_name
         CROSS JOIN LATERAL valid_rate_on(st.student_id, current_date) vr
         WHERE vr.hourly_rate_ghs <> raw.hourly_rate_ghs::numeric)::text),
('R6b', 'Rate entries (one opening rate per student + one per logged change)',
        ((SELECT count(*) FROM student) + (SELECT count(*) FROM legacy.rate_change_row))::text,
        (SELECT count(*) FROM student_rate)::text),
('R6c', 'Logged rate changes recorded by the staff member named in the log',
        (SELECT count(*) FROM legacy.rate_change_row)::text,
        (SELECT count(*)
         FROM student_rate r
         JOIN student st      ON st.student_id = r.student_id
         JOIN staff_member sm ON sm.staff_id = r.recorded_by
         JOIN legacy.rate_change_row rc ON rc.student_name = st.full_name
                                       AND rc.changed_by = sm.full_name
                                       AND rc.effective_from::date = r.effective_from
                                       AND rc.new_rate_ghs::numeric = r.hourly_rate_ghs)::text),

('R7a', 'Ledger total = imported completed sessions at the rate of the day',
        (SELECT expected_ledger FROM money)::text, (SELECT ledger FROM money)::text),
('R7b', 'Money bridge: naive CSV revenue - quarantined - rate corrections = ledger',
        '2220.00 - 70.00 - 50.00 = 2100.00',
        (SELECT format('%s - %s - %s = %s', naive, quarantined, corrections, ledger) FROM money)),

('R8',  'Notes: imported + kept with quarantined rows = non-empty legacy notes',
        (SELECT count(*) FROM raw WHERE progress_notes IS NOT NULL)::text,
        ((SELECT count(*) FROM progress_note)
         + (SELECT count(*) FROM raw WHERE progress_notes IS NOT NULL AND disposition = 'QUARANTINED'))::text),

('R9',  'Session events (BOOKED, RESCHEDULED, DELIVERED, CANCELLED)',
        'BOOKED 38, CANCELLED 2, DELIVERED 36, RESCHEDULED 2',
        (SELECT string_agg(event_type || ' ' || n, ', ' ORDER BY event_type)
         FROM (SELECT event_type, count(*) AS n FROM session_event GROUP BY event_type) e)),

('R10', 'Data-quality issues by type',
        'DOUBLE_BOOKING 1, EMAIL_CASE_VARIANT 1, NOTE_SUBJECT_MISMATCH 7, RATE_NOT_HISTORICAL 7, SUBJECT_NOT_LISTED 18',
        (SELECT string_agg(issue_type || ' ' || n, ', ' ORDER BY issue_type)
         FROM (SELECT issue_type, count(*) AS n FROM legacy.import_issue GROUP BY issue_type) i)),

('R11a', 'Legacy sessions kept with an unlisted tutor-subject pairing', '18',
        (SELECT count(*) FROM session s
         WHERE NOT EXISTS (SELECT 1 FROM tutor_subject ts
                           WHERE ts.tutor_id = s.tutor_id AND ts.subject_id = s.subject_id))::text),
('R11b', 'Tutor-subject rule installed for new rows only (NOT VALID)', 'NOT VALID',
        (SELECT CASE WHEN convalidated THEN 'VALIDATED' ELSE 'NOT VALID' END
         FROM pg_constraint WHERE conname = 'session_tutor_subject_fk'));

\pset footer off
SELECT check_id, description, expected, actual,
       CASE WHEN expected IS NOT DISTINCT FROM actual THEN 'PASS' ELSE 'FAIL' END AS result
FROM reconciliation
ORDER BY substring(check_id FROM '[0-9]+')::int, check_id;

DO $$
DECLARE
    v_failed text;
BEGIN
    SELECT string_agg(check_id, ', ' ORDER BY check_id) INTO v_failed
    FROM reconciliation
    WHERE expected IS DISTINCT FROM actual;
    IF v_failed IS NOT NULL THEN
        RAISE EXCEPTION 'Reconciliation failed: %', v_failed;
    END IF;
END $$;

DROP TABLE reconciliation;
