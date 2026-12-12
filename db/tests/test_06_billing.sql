\echo '--- Charges, corrections and revoking a delivery'
BEGIN;
DO $$
DECLARE
    v_session bigint;
    v_charge  charge;
    v_lines   integer;
    v_events  text;
    v_guardian bigint;
    v_student  bigint;
BEGIN
    PERFORM pg_temp.act_as('Centre manager');

    -- The disputed question-4 session was charged at the rate of the day it took place.
    SELECT c.* INTO v_charge FROM charge c WHERE c.session_id = pg_temp.legacy_session('38');
    PERFORM pg_temp.ok('the question-4 session was charged 60.00 GHS at the rate from 2025-02-15',
        v_charge.amount_ghs = 60.00 AND v_charge.hourly_rate_ghs = 60
        AND (SELECT effective_from FROM student_rate WHERE rate_id = v_charge.rate_id) = '2025-02-15');

    -- Attending creates a charge at the rate valid on the session's date.
    v_session := pg_temp.book('Ms Owusu', 'English', '2025-03-04 10:00', ARRAY['Kojo Mensah'], 90);
    UPDATE session SET status = 'DELIVERED' WHERE session_id = v_session;
    UPDATE session_participant SET attendance = 'ATTENDED' WHERE session_id = v_session;
    PERFORM pg_temp.ok('a 90-minute session at 70 GHS/h is charged 105.00 GHS',
        pg_temp.net_charge(v_session, 'Kojo Mensah') = 105.00);

    -- Correcting attendance adds a reversal; nothing is edited.
    UPDATE session_participant SET attendance = 'NO_SHOW' WHERE session_id = v_session;
    PERFORM pg_temp.ok('changing ATTENDED to NO_SHOW reverses the charge (net 0)',
        pg_temp.net_charge(v_session, 'Kojo Mensah') = 0);
    UPDATE session_participant SET attendance = 'ATTENDED' WHERE session_id = v_session;
    SELECT count(*) INTO v_lines FROM charge WHERE session_id = v_session;
    PERFORM pg_temp.ok('marking ATTENDED again adds a new charge; all 3 lines are kept',
        v_lines = 3 AND pg_temp.net_charge(v_session, 'Kojo Mensah') = 105.00);

    PERFORM pg_temp.expect_error('charges cannot be edited',
        format('UPDATE charge SET amount_ghs = 1 WHERE session_id = %s', v_session), '%cannot be updated%');
    PERFORM pg_temp.expect_error('charges cannot be deleted',
        format('DELETE FROM charge WHERE session_id = %s', v_session), '%cannot be deleted%');

    -- A backdated rate correction does not change charges already made.
    UPDATE student_rate SET void_reason = 'Agreed rate was 75'
    WHERE student_id = pg_temp.student('Kojo Mensah') AND effective_from = '2025-02-15';
    INSERT INTO student_rate (student_id, hourly_rate_ghs, effective_from)
    VALUES (pg_temp.student('Kojo Mensah'), 75, '2025-02-15');
    PERFORM pg_temp.ok('past charges keep their rate after a backdated correction',
        pg_temp.net_charge(v_session, 'Kojo Mensah') = 105.00
        AND pg_temp.net_charge(pg_temp.legacy_session('24'), 'Kojo Mensah') = 70.00);

    -- Revoking a wrongly marked delivery (A31).
    PERFORM pg_temp.act_as('Data migration');
    PERFORM pg_temp.expect_error('only a manager can revoke a delivery',
        format($q$UPDATE session SET status = 'SCHEDULED' WHERE session_id = %s$q$, v_session), '%Only a manager%');
    PERFORM pg_temp.act_as('Centre manager');
    PERFORM pg_temp.expect_error('revoking a delivery needs a reason',
        format($q$UPDATE session SET status = 'SCHEDULED' WHERE session_id = %s$q$, v_session), '%reason%required%');

    PERFORM set_config('app.change_reason', 'Session did not take place', true);
    UPDATE session SET status = 'SCHEDULED' WHERE session_id = v_session;
    PERFORM set_config('app.initiated_by', 'CENTRE', true);
    UPDATE session SET status = 'CANCELLED' WHERE session_id = v_session;
    PERFORM set_config('app.change_reason', '', true);
    PERFORM set_config('app.initiated_by', '', true);

    SELECT string_agg(event_type, ' > ' ORDER BY event_id) INTO v_events FROM session_event WHERE session_id = v_session;
    SELECT count(*) INTO v_lines FROM charge WHERE session_id = v_session;
    PERFORM pg_temp.ok('revoking reverses the charge, clears attendance and is recorded',
        pg_temp.net_charge(v_session, 'Kojo Mensah') = 0
        AND v_lines = 4
        AND (SELECT attendance FROM session_participant WHERE session_id = v_session) IS NULL
        AND v_events = 'BOOKED > DELIVERED > DELIVERY_REVOKED > CANCELLED');

    -- Ledger integrity. Charges come only from attendance, never from a direct INSERT.
    PERFORM pg_temp.expect_error('a charge cannot be inserted directly (e.g. billing a no-show)',
        format($q$INSERT INTO charge (session_id, student_id, rate_id, hourly_rate_ghs, duration_minutes, amount_ghs)
                  SELECT sp.session_id, sp.student_id, v.rate_id, v.hourly_rate_ghs, 60, v.hourly_rate_ghs
                  FROM session_participant sp
                  CROSS JOIN LATERAL valid_rate_on(sp.student_id, '2025-02-20') v
                  WHERE sp.session_id = %s$q$, pg_temp.legacy_session('25')),
        '%written by the database itself%');

    -- Second line of defence, tested with the direct-insert guard switched off for one
    -- statement (undone with it).
    PERFORM pg_temp.expect_error('a reversal must mirror the charge it reverses',
        format($q$ALTER TABLE charge DISABLE TRIGGER charge_written_by_database;
                  INSERT INTO charge (session_id, student_id, rate_id, hourly_rate_ghs, duration_minutes, amount_ghs, reverses_charge_id)
                  SELECT session_id, student_id, rate_id, hourly_rate_ghs, duration_minutes, -1.00, charge_id
                  FROM charge WHERE session_id = %s AND reverses_charge_id IS NULL LIMIT 1$q$, pg_temp.legacy_session('1')),
        '%must mirror%');
    PERFORM pg_temp.expect_error('a charge cannot use another student''s rate',
        format($q$ALTER TABLE charge DISABLE TRIGGER charge_written_by_database;
                  INSERT INTO charge (session_id, student_id, rate_id, hourly_rate_ghs, duration_minutes, amount_ghs,
                                      billed_guardian_id, session_starts_at, subject_id, tutor_id)
                  SELECT c.session_id, c.student_id, r.rate_id, c.hourly_rate_ghs, c.duration_minutes, c.amount_ghs,
                         c.billed_guardian_id, c.session_starts_at, c.subject_id, c.tutor_id
                  FROM charge c, student_rate r
                  WHERE c.session_id = %s AND r.student_id <> c.student_id LIMIT 1$q$, pg_temp.legacy_session('1')),
        '%charge_rate_fk%');

    -- A student with no rate cannot be marked as attended.
    INSERT INTO guardian (full_name, phone, email) VALUES ('Mrs Test', '0240000003', 'no.rate@example.com')
    RETURNING guardian_id INTO v_guardian;
    INSERT INTO student (full_name, billing_guardian_id) VALUES ('No Rate', v_guardian) RETURNING student_id INTO v_student;
    INSERT INTO student_guardian (student_id, guardian_id, relationship) VALUES (v_student, v_guardian, 'PARENT');
    v_session := pg_temp.book('Ms Owusu', 'French', '2025-03-05 10:00', ARRAY['No Rate']);
    UPDATE session SET status = 'DELIVERED' WHERE session_id = v_session;
    PERFORM pg_temp.expect_error('attendance cannot be charged without a valid rate',
        format($q$UPDATE session_participant SET attendance = 'ATTENDED' WHERE session_id = %s$q$, v_session),
        '%no valid rate%');
END $$;
ROLLBACK;
