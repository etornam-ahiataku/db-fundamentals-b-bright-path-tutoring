package com.brightpath.dao;

import com.brightpath.db.Transactions;

import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.util.Objects;
import java.util.OptionalLong;

/** Looks up the IDs of reference data (staff, subjects) by name. */
public final class ReferenceDao {

    private static final String STAFF_BY_NAME =
            "SELECT staff_id FROM staff_member WHERE full_name = ? AND is_active";
    private static final String SUBJECT_BY_NAME =
            "SELECT subject_id FROM subject WHERE name = ?";

    private final Transactions transactions;

    public ReferenceDao(Transactions transactions) {
        this.transactions = Objects.requireNonNull(transactions, "transactions");
    }

    public OptionalLong activeStaffId(String fullName) {
        return findId(STAFF_BY_NAME, fullName);
    }

    public OptionalLong subjectId(String name) {
        return findId(SUBJECT_BY_NAME, name);
    }

    private OptionalLong findId(String sql, String name) {
        return transactions.read(connection -> {
            try (PreparedStatement select = connection.prepareStatement(sql)) {
                select.setString(1, name);
                try (ResultSet rows = select.executeQuery()) {
                    return rows.next() ? OptionalLong.of(rows.getLong(1)) : OptionalLong.empty();
                }
            }
        });
    }
}
