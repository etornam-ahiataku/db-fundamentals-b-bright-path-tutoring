\echo '--- Group sessions use the same tables'
BEGIN;
DO $$
DECLARE
    v_group  bigint;
    v_empty  bigint;
BEGIN
    PERFORM pg_temp.act_as('Centre manager');

    v_group := pg_temp.book('Ms Owusu', 'French', '2025-03-06 15:00',
                            ARRAY['Abena Osei', 'Kojo Mensah', 'Selorm Agbeko'], 60, 4);
    UPDATE session SET status = 'DELIVERED' WHERE session_id = v_group;
    UPDATE session_participant SET attendance = 'ATTENDED'
    WHERE session_id = v_group AND student_id IN (pg_temp.student('Abena Osei'), pg_temp.student('Kojo Mensah'));
    UPDATE session_participant SET attendance = 'NO_SHOW'
    WHERE session_id = v_group AND student_id = pg_temp.student('Selorm Agbeko');

    PERFORM pg_temp.ok('each attending student is charged at their own rate; the no-show is not',
        pg_temp.net_charge(v_group, 'Abena Osei') = 60.00
        AND pg_temp.net_charge(v_group, 'Kojo Mensah') = 70.00
        AND pg_temp.net_charge(v_group, 'Selorm Agbeko') = 0);

    INSERT INTO progress_note (session_id, student_id, author_id, body)
    VALUES (v_group, pg_temp.student('Abena Osei'), pg_temp.staff('Ms Owusu'), 'Confident with past tense.'),
           (v_group, pg_temp.student('Kojo Mensah'), pg_temp.staff('Ms Owusu'), 'Needs work on verb endings.');
    PERFORM pg_temp.ok('each student in a group gets their own note',
        (SELECT count(*) FROM progress_note WHERE session_id = v_group) = 2);

    -- Everyone absent: delivered by the tutor, but not a completed session.
    v_empty := pg_temp.book('Ms Owusu', 'French', '2025-03-07 15:00', ARRAY['Esi Quaye', 'Fiifi Tetteh'], 60, 2);
    UPDATE session SET status = 'DELIVERED' WHERE session_id = v_empty;
    UPDATE session_participant SET attendance = 'NO_SHOW' WHERE session_id = v_empty;
    PERFORM pg_temp.ok('a group where everyone is absent is delivered but not completed, and earns nothing',
        (SELECT status FROM session WHERE session_id = v_empty) = 'DELIVERED'
        AND NOT EXISTS (SELECT 1 FROM session_participant WHERE session_id = v_empty AND attendance = 'ATTENDED')
        AND NOT EXISTS (SELECT 1 FROM charge WHERE session_id = v_empty));
END $$;
ROLLBACK;
