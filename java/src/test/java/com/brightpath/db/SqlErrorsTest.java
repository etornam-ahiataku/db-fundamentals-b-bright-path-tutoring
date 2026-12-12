package com.brightpath.db;

import org.junit.jupiter.api.Test;
import org.postgresql.util.PSQLException;
import org.postgresql.util.ServerErrorMessage;

import java.sql.BatchUpdateException;
import java.sql.SQLException;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertInstanceOf;
import static org.junit.jupiter.api.Assertions.assertSame;

/** Checks how database errors are translated, without needing a database. */
class SqlErrorsTest {

    /**
     * Builds the error the PostgreSQL driver raises. A server error message is a series of
     * fields, each a one-letter code followed by its value and a NUL character: S severity,
     * C SQLSTATE, M message, n constraint name.
     */
    private static PSQLException serverError(String sqlState, String message, String constraint) {
        StringBuilder fields = new StringBuilder()
                .append("SERROR").append('\0')
                .append('C').append(sqlState).append('\0')
                .append('M').append(message).append('\0');
        if (constraint != null) {
            fields.append('n').append(constraint).append('\0');
        }
        return new PSQLException(new ServerErrorMessage(fields.toString()));
    }

    @Test
    void anOverlappingBookingBecomesABookingConflictWithAPlainMessage() {
        PSQLException error = serverError("23P01", "conflicting key value violates exclusion constraint", "session_no_tutor_overlap");

        DataAccessException translated = SqlErrors.translate(error);

        assertInstanceOf(BookingConflictException.class, translated);
        assertEquals("The tutor is already booked for an overlapping session (session_no_tutor_overlap)", translated.getMessage());
        assertSame(error, translated.getCause());
    }

    @Test
    void aKnownForeignKeyBecomesARuleViolationWithAPlainMessage() {
        DataAccessException translated = SqlErrors.translate(
                serverError("23503", "insert or update violates foreign key constraint", "session_tutor_subject_fk"));

        assertInstanceOf(RuleViolationException.class, translated);
        assertEquals("The tutor is not listed for this subject (session_tutor_subject_fk)", translated.getMessage());
    }

    @Test
    void aTriggerRefusalKeepsTheDatabasesOwnMessage() {
        DataAccessException translated = SqlErrors.translate(serverError("P0001", "Session 7 is full (capacity 1)", null));

        assertInstanceOf(RuleViolationException.class, translated);
        assertEquals("Session 7 is full (capacity 1)", translated.getMessage());
    }

    @Test
    void aFailedBatchReportsTheErrorInsideIt() {
        BatchUpdateException batch = new BatchUpdateException("Batch entry 1 was aborted", "P0001", new int[0]);
        batch.setNextException(serverError("P0001", "Session 7 is full (capacity 1)", null));

        DataAccessException translated = SqlErrors.translate(batch);

        assertInstanceOf(RuleViolationException.class, translated);
        assertEquals("Session 7 is full (capacity 1)", translated.getMessage());
    }

    @Test
    void anythingElseIsAGeneralDataAccessError() {
        DataAccessException translated = SqlErrors.translate(new SQLException("connection refused", "08001"));

        assertEquals(DataAccessException.class, translated.getClass());
        assertEquals("connection refused", translated.getMessage());
    }
}
