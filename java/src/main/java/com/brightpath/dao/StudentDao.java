package com.brightpath.dao;

import com.brightpath.db.EntityNotFoundException;
import com.brightpath.db.Transactions;
import com.brightpath.model.Relationship;
import com.brightpath.model.Student;

import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.Optional;

/**
 * Create, read, update and delete for students. Every statement is a PreparedStatement with
 * bound parameters; no input is ever pasted into SQL text.
 *
 * <p>"Delete" means deactivate: a student's sessions, charges and rate history must stay
 * explainable, so the row is kept and marked inactive.
 */
public final class StudentDao {

    private static final String COLUMNS = "student_id, full_name, billing_guardian_id, is_active";

    private static final String INSERT_STUDENT =
            "INSERT INTO student (full_name, billing_guardian_id) VALUES (?, ?) RETURNING " + COLUMNS;
    private static final String INSERT_GUARDIAN_LINK =
            "INSERT INTO student_guardian (student_id, guardian_id, relationship) VALUES (?, ?, ?)";
    private static final String FIND_BY_ID =
            "SELECT " + COLUMNS + " FROM student WHERE student_id = ?";
    private static final String FIND_ALL =
            "SELECT " + COLUMNS + " FROM student ORDER BY full_name, student_id";
    private static final String UPDATE =
            "UPDATE student SET full_name = ?, billing_guardian_id = ? WHERE student_id = ? RETURNING " + COLUMNS;
    private static final String DEACTIVATE =
            "UPDATE student SET is_active = false WHERE student_id = ? RETURNING " + COLUMNS;

    private final Transactions transactions;

    public StudentDao(Transactions transactions) {
        this.transactions = Objects.requireNonNull(transactions, "transactions");
    }

    /**
     * Enrols a student and links their billing guardian in one transaction. The database
     * checks at COMMIT that the billing guardian is linked to the student.
     */
    public Student create(long actorId, String fullName, long billingGuardianId, Relationship relationship) {
        Objects.requireNonNull(relationship, "relationship");
        return transactions.write(actorId, connection -> {
            Student student;
            try (PreparedStatement insert = connection.prepareStatement(INSERT_STUDENT)) {
                insert.setString(1, fullName);
                insert.setLong(2, billingGuardianId);
                student = single(insert).orElseThrow();
            }
            try (PreparedStatement link = connection.prepareStatement(INSERT_GUARDIAN_LINK)) {
                link.setLong(1, student.id());
                link.setLong(2, billingGuardianId);
                link.setString(3, relationship.name());
                link.executeUpdate();
            }
            return student;
        });
    }

    public Optional<Student> findById(long studentId) {
        return transactions.read(connection -> {
            try (PreparedStatement select = connection.prepareStatement(FIND_BY_ID)) {
                select.setLong(1, studentId);
                return single(select);
            }
        });
    }

    public List<Student> findAll() {
        return transactions.read(connection -> {
            try (PreparedStatement select = connection.prepareStatement(FIND_ALL);
                 ResultSet rows = select.executeQuery()) {
                List<Student> students = new ArrayList<>();
                while (rows.next()) {
                    students.add(map(rows));
                }
                return students;
            }
        });
    }

    /** Changes the name and billing guardian. The new billing guardian must already be linked. */
    public Student update(long actorId, Student student) {
        return transactions.write(actorId, connection -> {
            try (PreparedStatement update = connection.prepareStatement(UPDATE)) {
                update.setString(1, student.fullName());
                update.setLong(2, student.billingGuardianId());
                update.setLong(3, student.id());
                return single(update).orElseThrow(() -> new EntityNotFoundException("Student", student.id()));
            }
        });
    }

    /** The "delete" operation: keeps the student's history and marks the student inactive. */
    public Student deactivate(long actorId, long studentId) {
        return transactions.write(actorId, connection -> {
            try (PreparedStatement update = connection.prepareStatement(DEACTIVATE)) {
                update.setLong(1, studentId);
                return single(update).orElseThrow(() -> new EntityNotFoundException("Student", studentId));
            }
        });
    }

    private static Optional<Student> single(PreparedStatement statement) throws SQLException {
        try (ResultSet rows = statement.executeQuery()) {
            return rows.next() ? Optional.of(map(rows)) : Optional.empty();
        }
    }

    private static Student map(ResultSet row) throws SQLException {
        return new Student(
                row.getLong("student_id"),
                row.getString("full_name"),
                row.getLong("billing_guardian_id"),
                row.getBoolean("is_active"));
    }
}
