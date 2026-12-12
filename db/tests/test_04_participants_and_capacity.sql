\echo '--- Participants, capacity and the tutor-subject rule'
BEGIN;
DO $$
DECLARE
    v_group   bigint;
    v_session bigint;
BEGIN
    PERFORM pg_temp.act_as('Centre manager');

    -- Capacity.
    v_group := pg_temp.book('Ms Owusu', 'English', '2027-05-03 15:00',
                            ARRAY['Abena Osei', 'Kojo Mensah', 'Esi Quaye'], 60, 3);
    PERFORM pg_temp.expect_error('a fourth student cannot join a group of capacity 3',
        format('INSERT INTO session_participant (session_id, student_id) VALUES (%s, %s)', v_group, pg_temp.student('Fiifi Tetteh')),
        '%is full%');

    UPDATE session_participant SET attendance = 'WITHDRAWN'
    WHERE session_id = v_group AND student_id = pg_temp.student('Esi Quaye');
    INSERT INTO session_participant (session_id, student_id) VALUES (v_group, pg_temp.student('Fiifi Tetteh'));
    PERFORM pg_temp.ok('a withdrawal frees a place for another student', true);

    PERFORM pg_temp.expect_error('a withdrawn student cannot rejoin a full group',
        format($q$UPDATE session_participant SET attendance = NULL WHERE session_id = %s AND student_id = %s$q$,
               v_group, pg_temp.student('Esi Quaye')),
        '%is full%');
    PERFORM pg_temp.expect_error('capacity cannot drop below the active participants',
        format('UPDATE session SET capacity = 2 WHERE session_id = %s', v_group), '%more than the new capacity%');

    -- Attendance and participant rules.
    PERFORM pg_temp.expect_error('attendance cannot be recorded before the session is delivered',
        format($q$UPDATE session_participant SET attendance = 'ATTENDED' WHERE session_id = %s AND student_id = %s$q$,
               v_group, pg_temp.student('Abena Osei')),
        '%only be recorded on a delivered session%');
    PERFORM pg_temp.expect_error('students cannot be added to a delivered session',
        format('INSERT INTO session_participant (session_id, student_id) VALUES (%s, %s)',
               pg_temp.legacy_session('38'), pg_temp.student('Kojo Mensah')),
        '%only be added to a scheduled session%');
    PERFORM pg_temp.expect_error('participants cannot be deleted',
        format('DELETE FROM session_participant WHERE session_id = %s', v_group), '%cannot be deleted%');

    -- At least one participant, checked at COMMIT.
    PERFORM pg_temp.expect_error('a session with no participants is rejected at COMMIT',
        format($q$INSERT INTO session (tutor_id, subject_id, starts_at, ends_at)
                  VALUES (%s, %s, '2027-05-04 10:00', '2027-05-04 11:00');
                  SET CONSTRAINTS session_needs_participant IMMEDIATE$q$,
               pg_temp.staff('Ms Owusu'), pg_temp.subject('French')),
        '%has no participants%');

    -- Tutor-subject rule (NOT VALID foreign key, decision D2).
    PERFORM pg_temp.expect_error('a new booking for a subject the tutor is not listed for is rejected',
        $q$SELECT pg_temp.book('Ms Owusu', 'Maths', '2027-05-05 10:00', ARRAY['Kojo Mensah'])$q$,
        '%session_tutor_subject_fk%');

    -- Legacy row 15: Mr Tetteh teaching French (unlisted), cancelled. It stays as recorded,
    -- can still change status, but cannot be moved to another unlisted pairing.
    v_session := pg_temp.legacy_session('15');
    UPDATE session SET status = 'SCHEDULED' WHERE session_id = v_session;
    PERFORM pg_temp.ok('a legacy exception can still change status', true);
    PERFORM pg_temp.expect_error('a legacy exception cannot be moved to another unlisted pairing',
        format('UPDATE session SET subject_id = %s WHERE session_id = %s', pg_temp.subject('English'), v_session),
        '%session_tutor_subject_fk%');
    UPDATE session SET tutor_id = pg_temp.staff('Ms Owusu') WHERE session_id = v_session;
    PERFORM pg_temp.ok('a legacy exception can be moved to a listed tutor', true);
END $$;
ROLLBACK;
