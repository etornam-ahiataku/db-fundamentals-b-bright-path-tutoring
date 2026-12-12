-- History is added, never overwritten.

-- Rejects UPDATE and DELETE on tables that keep history.
CREATE FUNCTION forbid_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'Rows in % cannot be %: this table keeps history',
        TG_TABLE_NAME, CASE TG_OP WHEN 'UPDATE' THEN 'updated' ELSE 'deleted' END;
END $$;

-- Stamps who recorded a row and when, from the transaction's actor. Any value supplied by
-- the caller is ignored, so the stamp cannot be forged.
CREATE FUNCTION stamp_recorded_by() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    NEW.recorded_by := app_current_actor();
    NEW.recorded_at := clock_timestamp();
    RETURN NEW;
END $$;

-- Events, charges and audit entries are written only by the database's own triggers. A
-- trigger's own inserts run at trigger depth 2 or more; a direct INSERT from a client runs
-- at depth 1 and is refused, so these histories cannot be forged.
CREATE FUNCTION only_written_by_database() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF pg_trigger_depth() < 2 THEN
        RAISE EXCEPTION 'Rows in % are written by the database itself and cannot be inserted directly', TG_TABLE_NAME;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER session_event_written_by_database BEFORE INSERT ON session_event FOR EACH ROW EXECUTE FUNCTION only_written_by_database();
CREATE TRIGGER charge_written_by_database        BEFORE INSERT ON charge        FOR EACH ROW EXECUTE FUNCTION only_written_by_database();
CREATE TRIGGER audit_log_written_by_database     BEFORE INSERT ON audit_log     FOR EACH ROW EXECUTE FUNCTION only_written_by_database();

CREATE TRIGGER student_rate_stamp  BEFORE INSERT ON student_rate  FOR EACH ROW EXECUTE FUNCTION stamp_recorded_by();
CREATE TRIGGER session_event_stamp BEFORE INSERT ON session_event FOR EACH ROW EXECUTE FUNCTION stamp_recorded_by();
CREATE TRIGGER charge_stamp        BEFORE INSERT ON charge        FOR EACH ROW EXECUTE FUNCTION stamp_recorded_by();
CREATE TRIGGER progress_note_stamp BEFORE INSERT ON progress_note FOR EACH ROW EXECUTE FUNCTION stamp_recorded_by();

CREATE TRIGGER session_event_append_only BEFORE UPDATE OR DELETE ON session_event FOR EACH ROW EXECUTE FUNCTION forbid_change();
CREATE TRIGGER charge_append_only        BEFORE UPDATE OR DELETE ON charge        FOR EACH ROW EXECUTE FUNCTION forbid_change();
CREATE TRIGGER progress_note_append_only BEFORE UPDATE OR DELETE ON progress_note FOR EACH ROW EXECUTE FUNCTION forbid_change();
CREATE TRIGGER audit_log_append_only     BEFORE UPDATE OR DELETE ON audit_log     FOR EACH ROW EXECUTE FUNCTION forbid_change();
CREATE TRIGGER student_rate_no_delete    BEFORE DELETE ON student_rate            FOR EACH ROW EXECUTE FUNCTION forbid_change();
CREATE TRIGGER session_participant_no_delete BEFORE DELETE ON session_participant FOR EACH ROW EXECUTE FUNCTION forbid_change();
CREATE TRIGGER session_no_delete         BEFORE DELETE ON session                 FOR EACH ROW EXECUTE FUNCTION forbid_change();

-- A new rate entry starts valid. Voiding is a separate, stamped step, so nobody can insert
-- an entry that claims to have been voided by someone else.
CREATE FUNCTION student_rate_starts_valid() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.voided_by IS NOT NULL OR NEW.voided_at IS NOT NULL OR NEW.void_reason IS NOT NULL THEN
        RAISE EXCEPTION 'A new rate entry cannot already be voided: add it, then void it';
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER student_rate_new_is_valid BEFORE INSERT ON student_rate FOR EACH ROW EXECUTE FUNCTION student_rate_starts_valid();

-- A rate entry may change in one way only: being voided once, with a reason.
CREATE FUNCTION student_rate_void_only() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.voided_at IS NOT NULL THEN
        RAISE EXCEPTION 'Rate entry % is already voided', OLD.rate_id;
    END IF;
    IF (NEW.student_id, NEW.hourly_rate_ghs, NEW.effective_from, NEW.recorded_by, NEW.recorded_at)
       IS DISTINCT FROM (OLD.student_id, OLD.hourly_rate_ghs, OLD.effective_from, OLD.recorded_by, OLD.recorded_at) THEN
        RAISE EXCEPTION 'Rate entries cannot be edited: void entry % and add a new one', OLD.rate_id;
    END IF;
    IF nullif(btrim(NEW.void_reason), '') IS NULL THEN
        RAISE EXCEPTION 'A reason is required to void rate entry %', OLD.rate_id;
    END IF;
    NEW.voided_by := app_current_actor();
    NEW.voided_at := clock_timestamp();
    RETURN NEW;
END $$;

CREATE TRIGGER student_rate_void BEFORE UPDATE ON student_rate FOR EACH ROW EXECUTE FUNCTION student_rate_void_only();

-- The valid rate for a student on a date: the latest effective_from on or before it,
-- ignoring voided entries.
CREATE FUNCTION valid_rate_on(p_student_id bigint, p_on date)
RETURNS TABLE (rate_id bigint, hourly_rate_ghs numeric)
LANGUAGE sql STABLE AS $$
    SELECT r.rate_id, r.hourly_rate_ghs
    FROM student_rate r
    WHERE r.student_id = p_student_id
      AND r.voided_at IS NULL
      AND r.effective_from <= p_on
    ORDER BY r.effective_from DESC
    LIMIT 1
$$;
