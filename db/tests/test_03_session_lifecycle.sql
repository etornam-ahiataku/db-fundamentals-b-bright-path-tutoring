\echo '--- Session lifecycle and history'
BEGIN;
DO $$
DECLARE
    v_session bigint;
    v_events  text;
    v_event   session_event;
BEGIN
    PERFORM pg_temp.act_as('Centre manager');

    -- Book, reschedule twice, cancel at the student's request, reinstate.
    v_session := pg_temp.book('Ms Owusu', 'English', '2027-04-05 10:00', ARRAY['Abena Osei']);
    UPDATE session SET starts_at = '2027-04-06 10:00', ends_at = '2027-04-06 11:00' WHERE session_id = v_session;
    UPDATE session SET starts_at = '2027-04-07 15:00', ends_at = '2027-04-07 16:00' WHERE session_id = v_session;

    PERFORM set_config('app.initiated_by', 'STUDENT', true);
    PERFORM set_config('app.change_reason', 'Family travelling', true);
    UPDATE session SET status = 'CANCELLED' WHERE session_id = v_session;
    PERFORM set_config('app.initiated_by', '', true);
    PERFORM set_config('app.change_reason', '', true);

    UPDATE session SET status = 'SCHEDULED', starts_at = '2027-04-09 10:00', ends_at = '2027-04-09 11:00'
    WHERE session_id = v_session;

    SELECT string_agg(event_type, ' > ' ORDER BY event_id) INTO v_events FROM session_event WHERE session_id = v_session;
    PERFORM pg_temp.ok('every step is recorded as an event, in order',
        v_events = 'BOOKED > RESCHEDULED > RESCHEDULED > CANCELLED > REINSTATED');

    SELECT * INTO v_event FROM session_event WHERE session_id = v_session AND event_type = 'CANCELLED';
    PERFORM pg_temp.ok('the cancellation records who asked, why, who recorded it and when',
        v_event.initiated_by = 'STUDENT' AND v_event.reason = 'Family travelling'
        AND v_event.recorded_by = pg_temp.staff('Centre manager') AND v_event.recorded_at BETWEEN now() AND clock_timestamp());

    SELECT * INTO v_event FROM session_event WHERE session_id = v_session AND event_type = 'REINSTATED';
    PERFORM pg_temp.ok('each event stores the slot after the change',
        v_event.starts_at = '2027-04-09 10:00'::timestamptz);

    -- Rejected changes.
    PERFORM pg_temp.expect_error('a session that has not started cannot be delivered',
        format($q$UPDATE session SET status = 'DELIVERED' WHERE session_id = %s$q$, v_session),
        '%has not started yet%');
    PERFORM pg_temp.expect_error('cancelling and moving in one step is rejected',
        format($q$UPDATE session SET status = 'CANCELLED', starts_at = '2027-04-10 10:00', ends_at = '2027-04-10 11:00'
                  WHERE session_id = %s$q$, v_session),
        '%separate steps%');
    PERFORM pg_temp.expect_error('a new session cannot be created as delivered',
        format($q$INSERT INTO session (tutor_id, subject_id, starts_at, ends_at, status)
                  VALUES (%s, %s, '2027-04-12 10:00', '2027-04-12 11:00', 'DELIVERED')$q$,
               pg_temp.staff('Ms Owusu'), pg_temp.subject('English')),
        '%must start as SCHEDULED%');

    -- Delivered sessions are fixed (legacy row 38 is the question-4 session).
    v_session := pg_temp.legacy_session('38');
    PERFORM pg_temp.expect_error('a delivered session cannot be rescheduled',
        format($q$UPDATE session SET starts_at = starts_at + interval '1 day', ends_at = ends_at + interval '1 day'
                  WHERE session_id = %s$q$, v_session),
        '%revoke the delivery%');
    PERFORM pg_temp.expect_error('a delivered session cannot be cancelled',
        format($q$UPDATE session SET status = 'CANCELLED' WHERE session_id = %s$q$, v_session),
        '%revoke the delivery first%');
    PERFORM pg_temp.expect_error('a cancelled session cannot be delivered',
        format($q$UPDATE session SET status = 'DELIVERED' WHERE session_id = %s$q$, pg_temp.legacy_session('15')),
        '%reinstate it first%');

    PERFORM pg_temp.expect_error('session events cannot be edited',
        format($q$UPDATE session_event SET reason = 'changed' WHERE session_id = %s$q$, v_session),
        '%cannot be updated%');
    PERFORM pg_temp.expect_error('session events cannot be deleted',
        format('DELETE FROM session_event WHERE session_id = %s', v_session), '%cannot be deleted%');
    PERFORM pg_temp.expect_error('a session event cannot be inserted directly (e.g. a fake cancellation)',
        format($q$INSERT INTO session_event (session_id, event_type, tutor_id, subject_id, session_format, capacity, starts_at, ends_at)
                  SELECT session_id, 'CANCELLED', tutor_id, subject_id, session_format, capacity, starts_at, ends_at
                  FROM session WHERE session_id = %s$q$, v_session),
        '%written by the database itself%');

    -- Question 4's history was rebuilt from legacy rows 36, 37 and 38.
    SELECT string_agg(event_type || ' ' || to_char(starts_at, 'DD Mon HH24:MI'), ' > ' ORDER BY event_id) INTO v_events
    FROM session_event WHERE session_id = v_session;
    PERFORM pg_temp.ok('the disputed session''s history shows every reschedule',
        v_events = 'BOOKED 12 Feb 18:00 > RESCHEDULED 13 Feb 18:00 > RESCHEDULED 19 Feb 18:00 > DELIVERED 19 Feb 18:00');

    -- Changing the subject, format or capacity is recorded too, not only slot and status.
    v_session := pg_temp.book('Ms Owusu', 'English', '2027-04-12 10:00', ARRAY['Kojo Mensah']);
    PERFORM set_config('app.change_reason', 'Switched to French', true);
    UPDATE session SET subject_id = pg_temp.subject('French') WHERE session_id = v_session;
    PERFORM set_config('app.change_reason', '', true);
    UPDATE session SET session_format = 'GROUP', capacity = 3 WHERE session_id = v_session;
    SELECT string_agg(e.event_type || ' ' || sub.name || ' ' || e.session_format || '/' || e.capacity, ' > ' ORDER BY e.event_id)
    INTO v_events
    FROM session_event e JOIN subject sub ON sub.subject_id = e.subject_id
    WHERE e.session_id = v_session;
    PERFORM pg_temp.ok('subject, format and capacity changes are recorded as events',
        v_events = 'BOOKED English ONE_TO_ONE/1 > DETAILS_CHANGED French ONE_TO_ONE/1 > DETAILS_CHANGED French GROUP/3'
        AND EXISTS (SELECT 1 FROM session_event WHERE session_id = v_session AND reason = 'Switched to French'));

    PERFORM pg_temp.expect_error('a change reason longer than 500 characters is refused',
        format($q$SELECT set_config('app.change_reason', repeat('x', 501), true);
                  UPDATE session SET status = 'CANCELLED' WHERE session_id = %s$q$, v_session),
        '%session_event_reason_length%');
END $$;
ROLLBACK;
