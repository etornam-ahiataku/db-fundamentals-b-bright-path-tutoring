\echo '--- Progress notes'
BEGIN;
DO $$
DECLARE
    v_session  bigint := pg_temp.legacy_session('27');  -- Abena Osei, Science, Mr Adjei
    v_abena    bigint := pg_temp.student('Abena Osei');
    v_original bigint;
    v_amended  bigint;
BEGIN
    PERFORM pg_temp.act_as('Mr Adjei');

    SELECT note_id INTO v_original FROM progress_note WHERE session_id = v_session;
    INSERT INTO progress_note (session_id, student_id, author_id, body, supersedes_note_id)
    VALUES (v_session, v_abena, pg_temp.staff('Mr Adjei'), 'Excellent progress on cells; ahead of the class.', v_original)
    RETURNING note_id INTO v_amended;

    PERFORM pg_temp.ok('an amendment supersedes the note and the original text is kept',
        (SELECT body FROM progress_note WHERE note_id = v_original) = 'Excellent progress, ahead of the class.'
        AND (SELECT note_id FROM progress_note p
             WHERE p.session_id = v_session
               AND NOT EXISTS (SELECT 1 FROM progress_note n WHERE n.supersedes_note_id = p.note_id)) = v_amended);

    PERFORM pg_temp.expect_error('a note version can only be superseded once',
        format($q$INSERT INTO progress_note (session_id, student_id, author_id, body, supersedes_note_id)
                  VALUES (%s, %s, %s, 'Second amendment', %s)$q$, v_session, v_abena, pg_temp.staff('Mr Adjei'), v_original),
        '%duplicate key value%');
    PERFORM pg_temp.expect_error('an amendment must belong to the same student and session',
        format($q$INSERT INTO progress_note (session_id, student_id, author_id, body, supersedes_note_id)
                  VALUES (%s, %s, %s, 'Wrong session', %s)$q$,
               pg_temp.legacy_session('29'), pg_temp.student('Kojo Mensah'), pg_temp.staff('Mr Adjei'), v_amended),
        '%progress_note_supersedes_fk%');
    PERFORM pg_temp.expect_error('notes cannot be edited',
        format($q$UPDATE progress_note SET body = 'rewritten' WHERE note_id = %s$q$, v_original), '%cannot be updated%');
    PERFORM pg_temp.expect_error('only a tutor can author a note',
        format($q$INSERT INTO progress_note (session_id, student_id, author_id, body) VALUES (%s, %s, %s, 'Note')$q$,
               v_session, v_abena, pg_temp.staff('Centre manager')),
        '%progress_note_author_id_fkey%');
END $$;
ROLLBACK;
