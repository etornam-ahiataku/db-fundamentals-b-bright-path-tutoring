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
    -- Who may write a note, and when.
    PERFORM pg_temp.expect_error('a staff member who is not a tutor cannot author a note',
        format($q$INSERT INTO progress_note (session_id, student_id, author_id, body) VALUES (%s, %s, %s, 'Note')$q$,
               v_session, v_abena, pg_temp.staff('Centre manager')),
        '%Only the tutor who taught session%');
    PERFORM pg_temp.expect_error('a tutor who did not teach the session cannot write its note',
        format($q$INSERT INTO progress_note (session_id, student_id, author_id, body) VALUES (%s, %s, %s, 'Not my session')$q$,
               v_session, v_abena, pg_temp.staff('Mr Tetteh')),
        '%Only the tutor who taught session%');
    PERFORM pg_temp.expect_error('a tutor who did not teach the session cannot amend its note either',
        format($q$INSERT INTO progress_note (session_id, student_id, author_id, body, supersedes_note_id)
                  VALUES (%s, %s, %s, 'Amended by someone else', %s)$q$,
               v_session, v_abena, pg_temp.staff('Mr Tetteh'), v_amended),
        '%Only the tutor who taught session%');
END $$;
ROLLBACK;

BEGIN;
DO $$
DECLARE
    v_session bigint;
BEGIN
    PERFORM pg_temp.act_as('Ms Owusu');
    v_session := pg_temp.book('Ms Owusu', 'English', '2027-07-05 10:00', ARRAY['Kojo Mensah']);
    PERFORM pg_temp.expect_error('a note cannot be written before the session is delivered',
        format($q$INSERT INTO progress_note (session_id, student_id, author_id, body) VALUES (%s, %s, %s, 'Written in advance')$q$,
               v_session, pg_temp.student('Kojo Mensah'), pg_temp.staff('Ms Owusu')),
        '%only be written for a delivered session%');

    -- Once delivered, the session's own tutor can write the note.
    UPDATE session SET starts_at = '2025-03-10 10:00', ends_at = '2025-03-10 11:00' WHERE session_id = v_session;
    UPDATE session SET status = 'DELIVERED' WHERE session_id = v_session;
    INSERT INTO progress_note (session_id, student_id, author_id, body)
    VALUES (v_session, pg_temp.student('Kojo Mensah'), pg_temp.staff('Ms Owusu'), 'Good use of past tenses.');
    PERFORM pg_temp.ok('the session''s own tutor can write a note once it is delivered',
        (SELECT count(*) FROM progress_note WHERE session_id = v_session) = 1);
END $$;
ROLLBACK;
