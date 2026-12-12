package com.brightpath.dao;

import com.brightpath.db.EntityNotFoundException;
import com.brightpath.db.Transactions;
import com.brightpath.model.ChangeReason;
import com.brightpath.model.NewSession;
import com.brightpath.model.Session;
import com.brightpath.model.SessionFormat;
import com.brightpath.model.SessionStatus;

import java.sql.Array;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.OffsetDateTime;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Objects;
import java.util.Optional;

/**
 * Create, read, update and delete for sessions, using bound parameters only.
 *
 * <ul>
 *   <li>Create books a session and its students in one transaction.</li>
 *   <li>Update reschedules it: a new time, tutor or both.</li>
 *   <li>Delete cancels it. A session is part of the billing and dispute history, so it is
 *       never removed; cancelling frees the tutor's slot and is recorded as an event.</li>
 * </ul>
 * The database enforces the rules (no tutor double-booking, capacity, listed subjects) and
 * records every change; this class reports any refusal as an exception.
 */
public final class SessionDao {

    private static final String SELECT_SESSION = """
            SELECT s.session_id, s.tutor_id, s.subject_id, s.session_format, s.capacity,
                   s.starts_at, s.ends_at, s.status,
                   array_agg(sp.student_id ORDER BY sp.student_id) AS student_ids
            FROM session s
            JOIN session_participant sp ON sp.session_id = s.session_id
            """;
    private static final String GROUP_BY = " GROUP BY s.session_id";

    private static final String FIND_BY_ID = SELECT_SESSION + " WHERE s.session_id = ?" + GROUP_BY;
    private static final String FIND_FOR_TUTOR = SELECT_SESSION
            + " WHERE s.tutor_id = ? AND s.starts_at < ? AND s.ends_at > ?" + GROUP_BY + " ORDER BY s.starts_at";

    private static final String INSERT_SESSION = """
            INSERT INTO session (tutor_id, subject_id, session_format, capacity, starts_at, ends_at)
            VALUES (?, ?, ?, ?, ?, ?)
            RETURNING session_id
            """;
    private static final String INSERT_PARTICIPANT =
            "INSERT INTO session_participant (session_id, student_id) VALUES (?, ?)";
    private static final String RESCHEDULE =
            "UPDATE session SET tutor_id = ?, starts_at = ?, ends_at = ? WHERE session_id = ?";
    private static final String CANCEL =
            "UPDATE session SET status = 'CANCELLED' WHERE session_id = ?";

    private final Transactions transactions;

    public SessionDao(Transactions transactions) {
        this.transactions = Objects.requireNonNull(transactions, "transactions");
    }

    /** Books a session with its students. Nothing is saved unless every step succeeds. */
    public Session book(long actorId, NewSession booking, ChangeReason why) {
        return transactions.write(actorId, connection -> {
            recordReason(connection, why);
            long sessionId;
            try (PreparedStatement insert = connection.prepareStatement(INSERT_SESSION)) {
                insert.setLong(1, booking.tutorId());
                insert.setLong(2, booking.subjectId());
                insert.setString(3, booking.format().name());
                insert.setInt(4, booking.capacity());
                insert.setObject(5, booking.startsAt());
                insert.setObject(6, booking.endsAt());
                try (ResultSet key = insert.executeQuery()) {
                    if (!key.next()) {
                        throw new IllegalStateException("INSERT ... RETURNING returned no session id");
                    }
                    sessionId = key.getLong(1);
                }
            }
            try (PreparedStatement participant = connection.prepareStatement(INSERT_PARTICIPANT)) {
                for (long studentId : booking.studentIds()) {
                    participant.setLong(1, sessionId);
                    participant.setLong(2, studentId);
                    participant.addBatch();
                }
                participant.executeBatch();
            }
            return load(connection, sessionId);
        });
    }

    public Optional<Session> findById(long sessionId) {
        return transactions.read(connection -> find(connection, sessionId));
    }

    /**
     * A tutor's sessions that overlap [from, to), in time order, including any that start
     * before {@code from} and run into the period.
     */
    public List<Session> findForTutor(long tutorId, OffsetDateTime from, OffsetDateTime to) {
        return transactions.read(connection -> {
            try (PreparedStatement select = connection.prepareStatement(FIND_FOR_TUTOR)) {
                select.setLong(1, tutorId);
                select.setObject(2, to);
                select.setObject(3, from);
                try (ResultSet rows = select.executeQuery()) {
                    List<Session> sessions = new ArrayList<>();
                    while (rows.next()) {
                        sessions.add(map(rows));
                    }
                    return sessions;
                }
            }
        });
    }

    /** The update operation: moves a session to a new slot and/or tutor. */
    public Session reschedule(long actorId, long sessionId, long tutorId,
                              OffsetDateTime startsAt, OffsetDateTime endsAt, ChangeReason why) {
        return transactions.write(actorId, connection -> {
            recordReason(connection, why);
            try (PreparedStatement update = connection.prepareStatement(RESCHEDULE)) {
                update.setLong(1, tutorId);
                update.setObject(2, startsAt);
                update.setObject(3, endsAt);
                update.setLong(4, sessionId);
                requireOneRow(update.executeUpdate(), sessionId);
            }
            return load(connection, sessionId);
        });
    }

    /** The delete operation: cancels the session, freeing the tutor's slot and keeping its history. */
    public Session cancel(long actorId, long sessionId, ChangeReason why) {
        return transactions.write(actorId, connection -> {
            recordReason(connection, why);
            try (PreparedStatement update = connection.prepareStatement(CANCEL)) {
                update.setLong(1, sessionId);
                requireOneRow(update.executeUpdate(), sessionId);
            }
            return load(connection, sessionId);
        });
    }

    private static void recordReason(Connection connection, ChangeReason why) throws SQLException {
        ChangeReason reason = why == null ? ChangeReason.NONE : why;
        Transactions.declareChange(connection, reason.reason(),
                reason.initiatedBy() == null ? null : reason.initiatedBy().name());
    }

    private static void requireOneRow(int rowsChanged, long sessionId) {
        if (rowsChanged != 1) {
            throw new EntityNotFoundException("Session", sessionId);
        }
    }

    private static Session load(Connection connection, long sessionId) throws SQLException {
        return find(connection, sessionId).orElseThrow(() -> new EntityNotFoundException("Session", sessionId));
    }

    private static Optional<Session> find(Connection connection, long sessionId) throws SQLException {
        try (PreparedStatement select = connection.prepareStatement(FIND_BY_ID)) {
            select.setLong(1, sessionId);
            try (ResultSet rows = select.executeQuery()) {
                return rows.next() ? Optional.of(map(rows)) : Optional.empty();
            }
        }
    }

    private static Session map(ResultSet row) throws SQLException {
        return new Session(
                row.getLong("session_id"),
                row.getLong("tutor_id"),
                row.getLong("subject_id"),
                SessionFormat.valueOf(row.getString("session_format")),
                row.getInt("capacity"),
                row.getObject("starts_at", OffsetDateTime.class),
                row.getObject("ends_at", OffsetDateTime.class),
                SessionStatus.valueOf(row.getString("status")),
                studentIds(row.getArray("student_ids")));
    }

    private static List<Long> studentIds(Array array) throws SQLException {
        try {
            return Arrays.asList((Long[]) array.getArray());
        } finally {
            array.free();
        }
    }
}
