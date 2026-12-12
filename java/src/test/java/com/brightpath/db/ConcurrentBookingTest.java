package com.brightpath.db;

import com.brightpath.TestDatabase;
import com.brightpath.demo.SeedRecords;
import org.junit.jupiter.api.Test;

import javax.sql.DataSource;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.Duration;
import java.time.OffsetDateTime;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertInstanceOf;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Two staff members book the same tutor and slot at the same moment, on separate
 * connections. The exclusion constraint makes the second wait for the first, then refuses
 * it: an application-side "is the slot free?" check could not guarantee this.
 */
class ConcurrentBookingTest {

    @Test
    void onlyOneOfTwoSimultaneousBookingsSucceeds() throws Exception {
        DataSource dataSource = TestDatabase.dataSource();
        long tutor = TestDatabase.staffId(SeedRecords.TUTOR_WITHOUT_SESSIONS);
        long french = TestDatabase.subjectId(SeedRecords.SUBJECT_FRENCH);
        OffsetDateTime slot = TestDatabase.freeSlotFor(tutor);
        ExecutorService otherStaffMember = Executors.newSingleThreadExecutor();

        try (Connection first = openAsManager(dataSource); Connection second = openAsManager(dataSource)) {
            book(first, tutor, french, slot, TestDatabase.studentId(SeedRecords.STUDENT_ABENA));  // not committed yet

            int secondBackend = backendPid(second);
            Future<Long> secondBooking = otherStaffMember.submit(
                    () -> book(second, tutor, french, slot, TestDatabase.studentId(SeedRecords.STUDENT_KOJO)));
            assertTrue(TestDatabase.waitsForLockWithin(secondBackend, Duration.ofSeconds(10)),
                    "the second booking waits on the first booking's lock");
            assertFalse(secondBooking.isDone(), "the second booking has not finished while it waits");

            first.commit();

            ExecutionException refused = assertThrows(ExecutionException.class,
                    () -> secondBooking.get(10, TimeUnit.SECONDS));
            SQLException cause = assertInstanceOf(SQLException.class, refused.getCause());
            assertEquals("23P01", cause.getSQLState(), "exclusion_violation from session_no_tutor_overlap");
            second.rollback();
        } finally {
            otherStaffMember.shutdownNow();
        }
    }

    private static int backendPid(Connection connection) throws SQLException {
        try (PreparedStatement select = connection.prepareStatement("SELECT pg_backend_pid()");
             ResultSet row = select.executeQuery()) {
            row.next();
            return row.getInt(1);
        }
    }

    private static Connection openAsManager(DataSource dataSource) throws SQLException {
        Connection connection = dataSource.getConnection();
        connection.setAutoCommit(false);
        Transactions.declareActor(connection, TestDatabase.staffId(SeedRecords.MANAGER));
        return connection;
    }

    private static long book(Connection connection, long tutorId, long subjectId, OffsetDateTime start, long studentId)
            throws SQLException {
        long sessionId;
        try (PreparedStatement insert = connection.prepareStatement(
                "INSERT INTO session (tutor_id, subject_id, starts_at, ends_at) VALUES (?, ?, ?, ?) RETURNING session_id")) {
            insert.setLong(1, tutorId);
            insert.setLong(2, subjectId);
            insert.setObject(3, start);
            insert.setObject(4, start.plusHours(1));
            try (ResultSet key = insert.executeQuery()) {
                key.next();
                sessionId = key.getLong(1);
            }
        }
        try (PreparedStatement participant = connection.prepareStatement(
                "INSERT INTO session_participant (session_id, student_id) VALUES (?, ?)")) {
            participant.setLong(1, sessionId);
            participant.setLong(2, studentId);
            participant.executeUpdate();
        }
        return sessionId;
    }
}
