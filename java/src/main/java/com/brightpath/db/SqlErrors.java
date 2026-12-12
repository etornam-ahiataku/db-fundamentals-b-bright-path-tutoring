package com.brightpath.db;

import org.postgresql.util.PSQLException;
import org.postgresql.util.ServerErrorMessage;

import java.sql.BatchUpdateException;
import java.sql.SQLException;

/** Turns a {@link SQLException} into an unchecked exception that says what went wrong. */
final class SqlErrors {

    private static final String EXCLUSION_VIOLATION = "23P01";
    private static final String INTEGRITY_VIOLATION_CLASS = "23";
    private static final String RAISED_BY_TRIGGER = "P0001";

    private SqlErrors() {
    }

    static DataAccessException translate(SQLException e) {
        SQLException cause = rootCause(e);
        String state = cause.getSQLState();
        String message = serverMessage(cause);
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

    /** The database's own message, without the driver's "ERROR:" prefix and context lines. */
    private static String serverMessage(SQLException e) {
        if (e instanceof PSQLException psql) {
            ServerErrorMessage server = psql.getServerErrorMessage();
            if (server != null && server.getMessage() != null) {
                return server.getMessage();
            }
        }
        return e.getMessage();
    }
}
