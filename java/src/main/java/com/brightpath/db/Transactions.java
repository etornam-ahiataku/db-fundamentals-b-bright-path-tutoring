package com.brightpath.db;

import javax.sql.DataSource;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.SQLException;
import java.util.Objects;

/**
 * Opens connections and runs work on them, so every data-access class handles connections,
 * transactions and errors the same way.
 *
 * <p>Writes always run in an explicit transaction that first declares the acting staff
 * member with {@code set_config('app.actor_id', ?, true)}. The database requires that actor
 * for every change and forgets it at COMMIT or ROLLBACK, so it can never leak to the next
 * user of a connection.
 */
public final class Transactions {

    private final DataSource dataSource;

    public Transactions(DataSource dataSource) {
        this.dataSource = Objects.requireNonNull(dataSource, "dataSource");
    }

    /** Runs read-only work. The connection is closed afterwards, whatever happens. */
    public <T> T read(SqlWork<T> work) {
        try (Connection connection = dataSource.getConnection()) {
            return work.execute(connection);
        } catch (SQLException e) {
            throw SqlErrors.translate(e);
        }
    }

    /**
     * Runs work in one transaction on behalf of a staff member: everything is committed
     * together, or everything is rolled back.
     */
    public <T> T write(long actorId, SqlWork<T> work) {
        try (Connection connection = dataSource.getConnection()) {
            boolean autoCommit = connection.getAutoCommit();
            connection.setAutoCommit(false);
            T result;
            try {
                setLocal(connection, "app.actor_id", Long.toString(actorId));
                result = work.execute(connection);
                connection.commit();  // deferred constraints are checked here
            } catch (SQLException | RuntimeException e) {
                rollbackQuietly(connection, e);
                restoreQuietly(connection, autoCommit, e);
                throw e;
            }
            // A pooled connection must go back exactly as it came out.
            connection.setAutoCommit(autoCommit);
            return result;
        } catch (SQLException e) {
            throw SqlErrors.translate(e);
        }
    }

    /** Sets a transaction-local setting such as {@code app.change_reason}. */
    public static void setLocal(Connection connection, String name, String value) throws SQLException {
        try (PreparedStatement statement = connection.prepareStatement("SELECT set_config(?, ?, true)")) {
            statement.setString(1, name);
            statement.setString(2, value == null ? "" : value);
            statement.execute();
        }
    }

    private static void rollbackQuietly(Connection connection, Exception cause) {
        try {
            connection.rollback();
        } catch (SQLException rollbackFailure) {
            cause.addSuppressed(rollbackFailure);
        }
    }

    private static void restoreQuietly(Connection connection, boolean autoCommit, Exception cause) {
        try {
            connection.setAutoCommit(autoCommit);
        } catch (SQLException restoreFailure) {
            cause.addSuppressed(restoreFailure);
        }
    }
}
