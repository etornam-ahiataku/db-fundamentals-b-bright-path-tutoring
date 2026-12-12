package com.brightpath.db;

import com.brightpath.TestDatabase;
import com.brightpath.dao.StudentDao;
import com.brightpath.demo.SeedRecords;
import com.brightpath.model.Relationship;
import org.junit.jupiter.api.Test;

import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Proxy;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

class TransactionsTest {

    private final Transactions transactions = new Transactions(TestDatabase.dataSource());
    private final long manager = TestDatabase.staffId(SeedRecords.MANAGER);
    private final long oseiFamily = TestDatabase.billingGuardianOf(SeedRecords.STUDENT_ABENA);

    @Test
    void workThatFailsHalfwayIsRolledBack() {
        String email = "half.done." + UUID.randomUUID() + "@example.com";

        assertThrows(IllegalStateException.class, () -> transactions.write(manager, insertGuardianThenFail(email)));

        assertEquals(0, TestDatabase.countGuardiansWithEmail(email));
    }

    @Test
    void workThatFailsHalfwayOnAReusedConnectionIsRolledBack() throws Exception {
        String email = "half.done.pooled." + UUID.randomUUID() + "@example.com";
        try (Connection physical = TestDatabase.dataSource().getConnection()) {
            Transactions pooled = new Transactions(TestDatabase.singleReusedConnection(physical));

            assertThrows(IllegalStateException.class, () -> pooled.write(manager, insertGuardianThenFail(email)));
            // The next user of the same connection commits its own work.
            new StudentDao(pooled).create(manager, "Next User " + UUID.randomUUID(), oseiFamily, Relationship.PARENT);
        }

        assertEquals(0, TestDatabase.countGuardiansWithEmail(email),
                "the failed insert was rolled back, not committed by the connection's next user");
    }

    /** Inserts a guardian (a row with no deferred checks, so it would commit cleanly), then fails. */
    private static SqlWork<Void> insertGuardianThenFail(String email) {
        return connection -> {
            try (PreparedStatement insert = connection.prepareStatement(
                    "INSERT INTO guardian (full_name, phone, email) VALUES ('Half Done', '0240000009', ?)")) {
                insert.setString(1, email);
                insert.executeUpdate();
            }
            throw new IllegalStateException("simulated failure after the insert");
        };
    }

    @Test
    void connectionsAreClosedAfterSuccessAndFailure() throws InterruptedException {
        StudentDao students = new StudentDao(transactions);
        students.findAll();
        students.create(manager, "Closed " + UUID.randomUUID(), oseiFamily, Relationship.PARENT);
        assertThrows(EntityNotFoundException.class, () -> students.deactivate(manager, -1));
        assertThrows(RuleViolationException.class,
                () -> students.create(999_999, "Refused " + UUID.randomUUID(), oseiFamily, Relationship.PARENT));

        long open = TestDatabase.openApplicationConnections();
        for (int attempt = 0; open > 0 && attempt < 20; attempt++) {
            Thread.sleep(100);  // a closed connection's server process may take a moment to exit
            open = TestDatabase.openApplicationConnections();
        }
        assertEquals(0, open, "every connection was closed");
    }

    @Test
    void aReusedConnectionCarriesNoActorAndAutoCommitIsRestored() throws Exception {
        try (Connection physical = TestDatabase.dataSource().getConnection()) {
            Transactions pooled = new Transactions(TestDatabase.singleReusedConnection(physical));
            StudentDao students = new StudentDao(pooled);

            students.create(manager, "Pooled " + UUID.randomUUID(), oseiFamily, Relationship.PARENT);
            assertThrows(EntityNotFoundException.class, () -> students.deactivate(manager, -1));

            assertTrue(physical.getAutoCommit(), "autocommit is restored after commit and rollback");
            String actor = pooled.read(connection -> {
                try (PreparedStatement select = connection.prepareStatement(
                        "SELECT coalesce(current_setting('app.actor_id', true), '')");
                     ResultSet row = select.executeQuery()) {
                    row.next();
                    return row.getString(1);
                }
            });
            assertEquals("", actor, "the actor did not survive the earlier transactions");
            assertTrue(physical.getAutoCommit(), "autocommit is restored after a read");
        }
    }

    @Test
    void readsCannotWrite() {
        DataAccessException refused = assertThrows(DataAccessException.class, () -> transactions.read(connection -> {
            try (PreparedStatement update = connection.prepareStatement("UPDATE subject SET name = name WHERE name = ?")) {
                update.setString(1, SeedRecords.SUBJECT_MATHS);
                return update.executeUpdate();
            }
        }));

        assertTrue(refused.getMessage().contains("read-only transaction"), refused.getMessage());
    }

    @Test
    void aCommittedChangeIsNotReportedAsFailedWhenTheConnectionCannotBeRestored() throws Exception {
        String email = "restore.fails." + UUID.randomUUID() + "@example.com";
        AtomicBoolean aborted = new AtomicBoolean();
        try (Connection physical = TestDatabase.dataSource().getConnection()) {
            // A connection that commits normally but then fails when autocommit is switched
            // back on, as a broken network link would.
            Connection failsAfterCommit = (Connection) Proxy.newProxyInstance(
                    Connection.class.getClassLoader(), new Class<?>[]{Connection.class},
                    (proxy, method, args) -> {
                        if (method.getName().equals("setAutoCommit") && Boolean.TRUE.equals(args[0])) {
                            throw new SQLException("simulated failure restoring autocommit");
                        }
                        if (method.getName().equals("abort")) {
                            aborted.set(true);
                        }
                        try {
                            return method.invoke(physical, args);
                        } catch (InvocationTargetException e) {
                            throw e.getCause();
                        }
                    });
            Transactions pooled = new Transactions(TestDatabase.singleReusedConnection(failsAfterCommit));

            String result = pooled.write(manager, connection -> {
                try (PreparedStatement insert = connection.prepareStatement(
                        "INSERT INTO guardian (full_name, phone, email) VALUES ('Saved Anyway', '0240000010', ?)")) {
                    insert.setString(1, email);
                    insert.executeUpdate();
                }
                return "saved";
            });

            assertEquals("saved", result, "the caller is told the change succeeded");
            assertTrue(aborted.get(), "the connection in an unknown state was aborted");
            assertTrue(physical.isClosed(), "the aborted connection cannot be handed out again");
        }
        assertEquals(1, TestDatabase.countGuardiansWithEmail(email), "the change was committed");
    }
}
