package com.brightpath.db;

import org.postgresql.util.PSQLException;
import org.postgresql.util.ServerErrorMessage;

import java.sql.BatchUpdateException;
import java.sql.SQLException;
import java.util.Map;

/**
 * Turns a {@link SQLException} into an unchecked exception that says what went wrong.
 *
 * <p>Refusals by the business rules people meet most often get a plain-language message,
 * followed by the constraint name in brackets so support staff can trace it. Messages
 * raised by the database's own rule triggers are already written for people and are kept.
 */
final class SqlErrors {

    private static final String EXCLUSION_VIOLATION = "23P01";
    private static final String INTEGRITY_VIOLATION_CLASS = "23";
    private static final String RAISED_BY_TRIGGER = "P0001";

    private static final Map<String, String> RULE_MESSAGES = Map.of(
            "session_no_tutor_overlap", "The tutor is already booked for an overlapping session",
            "session_tutor_subject_fk", "The tutor is not listed for this subject",
            "student_billing_contact_fk", "The billing contact must be one of the student's linked guardians",
            "session_event_reason_length", "A change reason is limited to 500 characters");

    private SqlErrors() {
    }

    static DataAccessException translate(SQLException e) {
        SQLException cause = rootCause(e);
        String state = cause.getSQLState();
        String message = describe(cause);
        if (EXCLUSION_VIOLATION.equals(state)) {
            return new BookingConflictException(message, e);
        }
        if (state != null && (state.startsWith(INTEGRITY_VIOLATION_CLASS) || RAISED_BY_TRIGGER.equals(state))) {
            return new RuleViolationException(message, e);
        }
        return new DataAccessException(message, e);
    }

    /** A failed batch wraps the database's error; use that error instead. */
    private static SQLException rootCause(SQLException e) {
        if (e instanceof BatchUpdateException && e.getNextException() != null) {
            return e.getNextException();
        }
        return e;
    }

    /** A plain-language message for known rules, otherwise the database's own message. */
    private static String describe(SQLException e) {
        if (e instanceof PSQLException psql && psql.getServerErrorMessage() != null) {
            ServerErrorMessage server = psql.getServerErrorMessage();
            String constraint = server.getConstraint();
            if (constraint != null && RULE_MESSAGES.containsKey(constraint)) {
                return RULE_MESSAGES.get(constraint) + " (" + constraint + ")";
            }
            if (server.getMessage() != null) {
                return server.getMessage();
            }
        }
        return e.getMessage();
    }
}
