\echo '--- Business questions (runs the query files themselves)'

-- Each query file is read into a variable and its result captured in a temporary table, so
-- these checks test exactly the SQL in db/queries. Paths are relative to the repository root.
\set q1 `cat db/queries/q1_completed_sessions_per_tutor.sql`
\set q2 `cat db/queries/q2_revenue_by_subject.sql`
\set q3 `cat db/queries/q3_students_slipping_on_attendance.sql`
\set q4 `cat db/queries/q4_disputed_session_history.sql`
\set q5 `cat db/queries/q5_student_rate_on_date.sql`

BEGIN;
CREATE TEMP TABLE q1_result ON COMMIT DROP AS :q1
CREATE TEMP TABLE q2_result ON COMMIT DROP AS :q2
CREATE TEMP TABLE q3_result ON COMMIT DROP AS :q3
CREATE TEMP TABLE q4_result ON COMMIT DROP AS :q4
CREATE TEMP TABLE q5_result ON COMMIT DROP AS :q5

DO $$
BEGIN
    PERFORM pg_temp.ok('Q1 lists every tutor, including Ms Owusu with no sessions (LEFT JOIN)',
        (SELECT string_agg(format('%s %s/%s', tutor, completed_sessions, delivered_sessions), ', ' ORDER BY tutor) FROM q1_result)
        = 'Mr Adjei 13/14, Mr Tetteh 12/12, Ms Bonsu 7/10, Ms Owusu 0/0');

    PERFORM pg_temp.ok('Q2 revenue by subject at the rate of the day totals 2,100.00 GHS',
        (SELECT string_agg(format('%s %s', subject, revenue_ghs), ', ' ORDER BY subject) FROM q2_result)
        = 'English 700.00, French 440.00, Maths 340.00, Science 620.00');

    PERFORM pg_temp.ok('Q3 finds Selorm Agbeko with 2 cancelled and 2 missed sessions',
        (SELECT string_agg(format('%s %s+%s=%s', student, cancelled, missed, cancelled_or_missed), ', ') FROM q3_result)
        = 'Selorm Agbeko 2+2=4');

    PERFORM pg_temp.ok('Q4 shows every reschedule of the disputed session and the 60.00 GHS charge',
        (SELECT string_agg(entry || coalesce(' from ' || to_char(moved_from, 'DD Mon HH24:MI'), '')
                                 || coalesce(' at ' || to_char(slot_start, 'DD Mon HH24:MI'), '')
                                 || coalesce(' ' || amount_ghs, ''), ' > ' ORDER BY step)
         FROM q4_result)
        = 'BOOKED at 12 Feb 18:00 > RESCHEDULED from 12 Feb 18:00 at 13 Feb 18:00 > '
          'RESCHEDULED from 13 Feb 18:00 at 19 Feb 18:00 > DELIVERED at 19 Feb 18:00 > CHARGE 60.00');

    PERFORM pg_temp.ok('Q5 gives Kojo Mensah''s rate on 2025-02-10 as 60.00 GHS',
        (SELECT format('%s %s %s', student, hourly_rate_ghs, effective_from) FROM q5_result)
        = 'Kojo Mensah 60.00 2025-02-01');
END $$;
ROLLBACK;

-- Q1 must still list a tutor with no sessions at all, and Q4 must follow a later
-- correction: revoke and re-deliver the session, then check the timeline again.
BEGIN;
DO $$
DECLARE
    v_session bigint := pg_temp.legacy_session('38');
BEGIN
    PERFORM pg_temp.act_as('Centre manager');
    INSERT INTO staff_member (full_name, role) VALUES ('Mr New', 'TUTOR');
    INSERT INTO tutor (tutor_id) VALUES (pg_temp.staff('Mr New'));

    PERFORM set_config('app.change_reason', 'Delivery recorded against the wrong day', true);
    UPDATE session SET status = 'SCHEDULED' WHERE session_id = v_session;
    PERFORM set_config('app.change_reason', '', true);
    UPDATE session SET status = 'DELIVERED' WHERE session_id = v_session;
    UPDATE session_participant SET attendance = 'ATTENDED' WHERE session_id = v_session;
END $$;
CREATE TEMP TABLE q1_result ON COMMIT DROP AS :q1
CREATE TEMP TABLE q2_result ON COMMIT DROP AS :q2
CREATE TEMP TABLE q4_result ON COMMIT DROP AS :q4
DO $$
BEGIN
    PERFORM pg_temp.ok('Q1 includes a new tutor with no sessions',
        EXISTS (SELECT 1 FROM q1_result WHERE tutor = 'Mr New' AND completed_sessions = 0 AND delivered_sessions = 0));
    PERFORM pg_temp.ok('Q2 is unchanged after a revoke and re-delivery (the reversal and new charge net out)',
        (SELECT sum(revenue_ghs) FROM q2_result) = 2100.00);
    PERFORM pg_temp.ok('Q4 shows the revocation, the reversal and the new charge in order',
        (SELECT string_agg(entry || coalesce(' ' || amount_ghs, ''), ' > ' ORDER BY step) FROM q4_result)
        = 'BOOKED > RESCHEDULED > RESCHEDULED > DELIVERED > CHARGE 60.00 > '
          'DELIVERY_REVOKED > REVERSAL -60.00 > DELIVERED > CHARGE 60.00');
END $$;
ROLLBACK;
