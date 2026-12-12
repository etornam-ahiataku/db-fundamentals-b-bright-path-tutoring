package com.brightpath.model;

import java.util.Objects;

/** A student and the guardian their sessions are billed to. */
public record Student(long id, String fullName, long billingGuardianId, boolean active) {

    public Student {
        Objects.requireNonNull(fullName, "fullName");
    }

    public Student withFullName(String newFullName) {
        return new Student(id, newFullName, billingGuardianId, active);
    }

    public Student withBillingGuardianId(long newBillingGuardianId) {
        return new Student(id, fullName, newBillingGuardianId, active);
    }
}
