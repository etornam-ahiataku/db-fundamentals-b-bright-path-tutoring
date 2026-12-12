-- Test helpers, in pg_temp so they disappear when the connection closes. ----------------

CREATE TEMP SEQUENCE passed;

CREATE FUNCTION pg_temp.ok(p_label text, p_condition boolean) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
    IF p_condition IS NOT TRUE THEN
        RAISE EXCEPTION 'FAIL %', p_label;
    END IF;
    PERFORM nextval('passed');
    RAISE NOTICE 'PASS %', p_label;
END $$;

-- Runs p_sql and passes only if it fails with a message matching p_message (LIKE pattern).
-- Whatever p_sql did is undone when it fails.
CREATE FUNCTION pg_temp.expect_error(p_label text, p_sql text, p_message text) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    v_succeeded boolean := false;
BEGIN
    BEGIN
        EXECUTE p_sql;
        v_succeeded := true;
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE p_message THEN
            RAISE EXCEPTION 'FAIL % (wrong error: %)', p_label, SQLERRM;
        END IF;
    END;
    IF v_succeeded THEN
        RAISE EXCEPTION 'FAIL % (the statement was accepted)', p_label;
    END IF;
    PERFORM nextval('passed');
    RAISE NOTICE 'PASS %', p_label;
END $$;

CREATE FUNCTION pg_temp.act_as(p_full_name text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM set_config('app.actor_id', (SELECT staff_id::text FROM staff_member WHERE full_name = p_full_name), true);
END $$;

CREATE FUNCTION pg_temp.staff(p_full_name text) RETURNS bigint
LANGUAGE sql AS $$ SELECT staff_id FROM staff_member WHERE full_name = p_full_name $$;

CREATE FUNCTION pg_temp.student(p_full_name text) RETURNS bigint
LANGUAGE sql AS $$ SELECT student_id FROM student WHERE full_name = p_full_name $$;

CREATE FUNCTION pg_temp.subject(p_name text) RETURNS bigint
LANGUAGE sql AS $$ SELECT subject_id FROM subject WHERE name = p_name $$;

CREATE FUNCTION pg_temp.legacy_session(p_legacy_id text) RETURNS bigint
LANGUAGE sql AS $$ SELECT session_id FROM legacy.session_map WHERE legacy_session_id = p_legacy_id $$;

-- Books a session with its students. One student means one-to-one; more means a group.
CREATE FUNCTION pg_temp.book(p_tutor text, p_subject text, p_start timestamptz, p_students text[],
                             p_minutes integer DEFAULT 60, p_capacity integer DEFAULT NULL)
RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
    v_capacity integer := coalesce(p_capacity, cardinality(p_students));
    v_session_id bigint;
    v_name text;
BEGIN
    INSERT INTO session (tutor_id, subject_id, session_format, capacity, starts_at, ends_at)
    VALUES (pg_temp.staff(p_tutor), pg_temp.subject(p_subject),
            CASE WHEN v_capacity = 1 THEN 'ONE_TO_ONE' ELSE 'GROUP' END, v_capacity,
            p_start, p_start + make_interval(mins => p_minutes))
    RETURNING session_id INTO v_session_id;
    FOREACH v_name IN ARRAY p_students LOOP
        INSERT INTO session_participant (session_id, student_id) VALUES (v_session_id, pg_temp.student(v_name));
    END LOOP;
    RETURN v_session_id;
END $$;

-- Net amount charged for one participant.
CREATE FUNCTION pg_temp.net_charge(p_session_id bigint, p_student text) RETURNS numeric
LANGUAGE sql AS $$
    SELECT coalesce(sum(amount_ghs), 0) FROM charge
    WHERE session_id = p_session_id AND student_id = pg_temp.student(p_student)
$$;
