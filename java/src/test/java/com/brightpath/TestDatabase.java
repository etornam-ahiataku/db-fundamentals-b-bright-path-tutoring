package com.brightpath;

import com.brightpath.config.DatabaseConfig;
import org.postgresql.ds.PGSimpleDataSource;

import javax.sql.DataSource;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Proxy;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.LocalDate;
import java.time.LocalTime;
import java.time.OffsetDateTime;
import java.time.ZoneId;

/**
 * Test support for the integration tests, which run against a built bright_path database
 * (db/build.sql) using the same BP_DB_* environment variables as the application.
 */
public final class TestDatabase {

    public static final ZoneId CENTRE_TIME = ZoneId.of("Africa/Accra");

    private TestDatabase() {
    }

    /** The application's data source. */
    public static DataSource dataSource() {
        return DatabaseConfig.fromEnvironment();
    }

    public static long staffId(String fullName) {
        return queryLong("SELECT staff_id FROM staff_member WHERE full_name = ?", fullName);
    }

    public static long subjectId(String name) {
        return queryLong("SELECT subject_id FROM subject WHERE name = ?", name);
    }

    public static long studentId(String fullName) {
        return queryLong("SELECT min(student_id) FROM student WHERE full_name = ?", fullName);
    }

    public static long billingGuardianOf(String studentName) {
        return queryLong("SELECT billing_guardian_id FROM student WHERE full_name = ? ORDER BY student_id LIMIT 1", studentName);
    }

    /** A guardian who is not linked to the given student. */
    public static long guardianNotLinkedTo(long studentId) {
        return queryLong("""
                SELECT min(guardian_id) FROM guardian g
                WHERE NOT EXISTS (SELECT 1 FROM student_guardian sg
                                  WHERE sg.student_id = ?::bigint AND sg.guardian_id = g.guardian_id)
                """, Long.toString(studentId));
    }

    /**
     * 16:00 on the first free day for the tutor, from 2030 on so it never meets the SQL
     * tests' dates. Each run moves later, so the tests can be rerun without a rebuild.
     */
    public static OffsetDateTime freeSlotFor(long tutorId) {
        LocalDate day = LocalDate.parse(queryString("""
                SELECT greatest(DATE '2030-01-01',
                                coalesce(max((ends_at AT TIME ZONE 'Africa/Accra')::date) + 1, DATE '2030-01-01'))::text
                FROM session WHERE tutor_id = ?::bigint
                """, Long.toString(tutorId)));
        return day.atTime(LocalTime.of(16, 0)).atZone(CENTRE_TIME).toOffsetDateTime();
    }

    /** Connections the application currently holds open, seen from a separate connection. */
    public static long openApplicationConnections() {
        return queryLong("SELECT count(*) FROM pg_stat_activity WHERE application_name = ?", DatabaseConfig.APPLICATION_NAME);
    }

    public static long countStudentsNamed(String fullName) {
        return queryLong("SELECT count(*) FROM student WHERE full_name = ?", fullName);
    }

    public static long countGuardiansWithEmail(String email) {
        return queryLong("SELECT count(*) FROM guardian WHERE email = ?", email);
    }

    /**
     * A data source that always hands out the same physical connection and ignores close(),
     * the way a connection pool reuses connections.
     */
    public static DataSource singleReusedConnection(Connection physical) {
        Connection reused = (Connection) Proxy.newProxyInstance(
                Connection.class.getClassLoader(), new Class<?>[]{Connection.class},
                (proxy, method, args) -> {
                    if (method.getName().equals("close")) {
                        return null;
                    }
                    try {
                        return method.invoke(physical, args);
                    } catch (InvocationTargetException e) {
                        throw e.getCause();
                    }
                });
        return (DataSource) Proxy.newProxyInstance(
                DataSource.class.getClassLoader(), new Class<?>[]{DataSource.class},
                (proxy, method, args) -> {
                    if (method.getName().equals("getConnection")) {
                        return reused;
                    }
                    throw new UnsupportedOperationException(method.getName());
                });
    }

    private static long queryLong(String sql, String parameter) {
        return Long.parseLong(queryString(sql, parameter));
    }

    private static String queryString(String sql, String parameter) {
        try (Connection connection = inspector().getConnection();
             PreparedStatement statement = connection.prepareStatement(sql)) {
            statement.setString(1, parameter);
            try (ResultSet row = statement.executeQuery()) {
                if (!row.next() || row.getString(1) == null) {
                    throw new IllegalStateException("No result for: " + sql + " [" + parameter + "]");
                }
                return row.getString(1);
            }
        } catch (SQLException e) {
            throw new IllegalStateException(e);
        }
    }

    /** A separate data source for test checks, so it is not counted as an application connection. */
    private static DataSource inspector() {
        PGSimpleDataSource dataSource = new PGSimpleDataSource();
        dataSource.setURL(System.getenv("BP_DB_URL"));
        dataSource.setUser(System.getenv("BP_DB_USER"));
        dataSource.setPassword(System.getenv("BP_DB_PASSWORD"));
        dataSource.setApplicationName("bright-path-tests");
        return dataSource;
    }
}
