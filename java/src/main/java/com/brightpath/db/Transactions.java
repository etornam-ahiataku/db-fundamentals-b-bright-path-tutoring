package com.brightpath.db;

import javax.sql.DataSource;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.SQLException;
import java.util.Objects;
import java.util.logging.Level;
import java.util.logging.Logger;

/**
 * Opens connections and runs work on them in a transaction, so every data-access class
 * handles connections, transactions and errors the same way.
 *
 * <ul>
 *   <li>Reads run in a {@code READ ONLY} transaction: the database refuses any write.</li>
 *   <li>Writes run in one transaction that first declares the acting staff member. The
 *       database requires that actor for every change and forgets it at COMMIT or ROLLBACK,
 *       so it can never leak to the next user of a connection.</li>
 * </ul>
 * Either way the connection is handed back with its original autocommit setting, as a
 * connection pool expects. If that setting cannot be restored, or a rollback fails, the
 * connection is in an unknown state: it is aborted so it can never be handed out again.
 * A failure after a successful COMMIT is logged but not reported as a failed change,
 * because the change is already saved.
 */
public final class Transactions {

    private static final Logger LOG = Logger.getLogger(Transactions.class.getName());

    /** The transaction-local settings the database's triggers read. */
    private static final String ACTOR_SETTING = "app.actor_id";
    private static final String CHANGE_REASON_SETTING = "app.change_reason";
    private static final String INITIATED_BY_SETTING = "app.initiated_by";

    private final DataSource dataSource;

    public Transactions(DataSource dataSource) {
        this.dataSource = Objects.requireNonNull(dataSource, "dataSource");
    }

    /** Runs work that only reads. The database refuses any write it attempts. */
    public <T> T read(SqlWork<T> work) {
        return inTransaction(connection -> {
            try (PreparedStatement readOnly = connection.prepareStatement("SET TRANSACTION READ ONLY")) {
                readOnly.execute();
            }
            return work.execute(connection);
        });
    }

    /**
     * Runs work on behalf of a staff member: everything is committed together, or
     * everything is rolled back.
     */
    public <T> T write(long actorId, SqlWork<T> work) {
        return inTransaction(connection -> {
            declareActor(connection, actorId);
            return work.execute(connection);
        });
    }

    /**
     * Declares who is acting in the current transaction. The database checks that this is an
     * active staff member and records it on every change; it trusts the application to have
     * authenticated that person.
     */
    public static void declareActor(Connection connection, long actorId) throws SQLException {
        setLocal(connection, ACTOR_SETTING, Long.toString(actorId));
    }

    /** Declares why a session is changing and who asked for it; either may be null. */
    public static void declareChange(Connection connection, String reason, String initiatedBy) throws SQLException {
        setLocal(connection, CHANGE_REASON_SETTING, reason);
        setLocal(connection, INITIATED_BY_SETTING, initiatedBy);
    }

    private <T> T inTransaction(SqlWork<T> work) {
        try (Connection connection = dataSource.getConnection()) {
            boolean autoCommit = connection.getAutoCommit();
            connection.setAutoCommit(false);
            T result;
            try {
                result = work.execute(connection);
                connection.commit();  // deferred constraints are checked here
            } catch (SQLException | RuntimeException e) {
                boolean rolledBack = rollbackQuietly(connection, e);
                boolean restored = restoreQuietly(connection, autoCommit, e);
                if (!rolledBack || !restored) {
                    discard(connection);
                }
                throw e;
            }
            // The change is committed. Failing to restore the connection is not a failed
            // change, so it is logged and the connection discarded instead of reported.
            if (!restoreQuietly(connection, autoCommit, null)) {
                discard(connection);
            }
            return result;
        } catch (SQLException e) {
            throw SqlErrors.translate(e);
        }
    }

    private static void setLocal(Connection connection, String name, String value) throws SQLException {
        try (PreparedStatement statement = connection.prepareStatement("SELECT set_config(?, ?, true)")) {
            statement.setString(1, name);
            statement.setString(2, value == null ? "" : value);
            statement.execute();
        }
    }

    /** Rolls back; on failure logs it, attaches it to {@code cause}, and returns false. */
    private static boolean rollbackQuietly(Connection connection, Exception cause) {
        try {
            connection.rollback();
            return true;
        } catch (SQLException rollbackFailure) {
            LOG.log(Level.WARNING, "Rollback failed after: " + cause, rollbackFailure);
            cause.addSuppressed(rollbackFailure);
            return false;
        }
    }

    /**
     * Restores autocommit; on failure logs it, attaches it to {@code cause} when there is
     * one (there is none after a successful commit), and returns false.
     */
    private static boolean restoreQuietly(Connection connection, boolean autoCommit, Exception cause) {
        try {
            connection.setAutoCommit(autoCommit);
            return true;
        } catch (SQLException restoreFailure) {
            LOG.log(Level.WARNING, cause == null
                    ? "Could not restore autocommit after a committed transaction"
                    : "Could not restore autocommit after: " + cause, restoreFailure);
            if (cause != null) {
                cause.addSuppressed(restoreFailure);
            }
            return false;
        }
    }

    /** Aborts a connection in an unknown state, so no pool can hand it out again. */
    private static void discard(Connection connection) {
        try {
            connection.abort(Runnable::run);
        } catch (SQLException | RuntimeException abortFailure) {
            LOG.log(Level.WARNING, "Could not abort a connection in an unknown state", abortFailure);
        }
    }
}
