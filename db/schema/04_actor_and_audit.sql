-- Who is acting. The application declares the staff member at the start of every write
-- transaction:
--     SELECT set_config('app.actor_id', '<staff_id>', true);
-- The third argument (true) makes the setting transaction-local: PostgreSQL discards it at
-- COMMIT and at ROLLBACK, so it can never carry over to the next user of a pooled
-- connection. Every history trigger calls app_current_actor(), so a change without an
-- actor is rejected.
--
-- The actor is asserted by the application, not authenticated here: the database checks
-- that it is an active staff member, but anyone with the application's database account
-- could name another one. Binding it to a login would need one database login per staff
-- member (compared with session_user), which is outside this design (DESIGN.md sec. 12).

CREATE FUNCTION app_current_actor() RETURNS bigint
LANGUAGE plpgsql STABLE AS $$
DECLARE
    v_setting text := nullif(current_setting('app.actor_id', true), '');
    v_actor   bigint;
BEGIN
    IF v_setting IS NULL THEN
        RAISE EXCEPTION 'No acting staff member: call set_config(''app.actor_id'', <staff_id>, true) in this transaction';
    END IF;

    SELECT staff_id INTO v_actor
    FROM staff_member
    WHERE staff_id = v_setting::bigint AND is_active;

    IF v_actor IS NULL THEN
        RAISE EXCEPTION 'Acting staff member % does not exist or is not active', v_setting;
    END IF;
    RETURN v_actor;
END $$;

-- Optional context for session events, passed the same transaction-local way.
CREATE FUNCTION app_change_reason() RETURNS text
LANGUAGE sql STABLE AS $$
    SELECT nullif(btrim(current_setting('app.change_reason', true)), '')
$$;

CREATE FUNCTION app_initiated_by() RETURNS text
LANGUAGE sql STABLE AS $$
    SELECT nullif(btrim(current_setting('app.initiated_by', true)), '')
$$;

-- Generic audit trigger. Arguments are the primary-key column names of the audited table.
CREATE FUNCTION audit_row() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_old jsonb := CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN to_jsonb(OLD) END;
    v_new jsonb := CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN to_jsonb(NEW) END;
    v_key jsonb := '{}';
    v_column text;
BEGIN
    IF TG_OP = 'UPDATE' AND v_old = v_new THEN
        RETURN NULL;  -- nothing actually changed
    END IF;

    FOREACH v_column IN ARRAY TG_ARGV LOOP
        v_key := v_key || jsonb_build_object(v_column, coalesce(v_new, v_old) -> v_column);
    END LOOP;

    INSERT INTO audit_log (table_name, row_key, action, old_row, new_row, changed_by)
    VALUES (TG_TABLE_NAME, v_key, TG_OP, v_old, v_new, app_current_actor());
    RETURN NULL;
END $$;

-- Tables whose rows are changed in place. Append-only tables (rates, events, charges,
-- notes) record who and when on each row instead.
CREATE TRIGGER staff_member_audit AFTER INSERT OR UPDATE OR DELETE ON staff_member
    FOR EACH ROW EXECUTE FUNCTION audit_row('staff_id');
CREATE TRIGGER tutor_audit AFTER INSERT OR UPDATE OR DELETE ON tutor
    FOR EACH ROW EXECUTE FUNCTION audit_row('tutor_id');
CREATE TRIGGER tutor_subject_audit AFTER INSERT OR UPDATE OR DELETE ON tutor_subject
    FOR EACH ROW EXECUTE FUNCTION audit_row('tutor_id', 'subject_id');
CREATE TRIGGER guardian_audit AFTER INSERT OR UPDATE OR DELETE ON guardian
    FOR EACH ROW EXECUTE FUNCTION audit_row('guardian_id');
CREATE TRIGGER student_audit AFTER INSERT OR UPDATE OR DELETE ON student
    FOR EACH ROW EXECUTE FUNCTION audit_row('student_id');
CREATE TRIGGER student_guardian_audit AFTER INSERT OR UPDATE OR DELETE ON student_guardian
    FOR EACH ROW EXECUTE FUNCTION audit_row('student_id', 'guardian_id');
CREATE TRIGGER session_audit AFTER INSERT OR UPDATE OR DELETE ON session
    FOR EACH ROW EXECUTE FUNCTION audit_row('session_id');
CREATE TRIGGER session_participant_audit AFTER INSERT OR UPDATE OR DELETE ON session_participant
    FOR EACH ROW EXECUTE FUNCTION audit_row('session_id', 'student_id');
