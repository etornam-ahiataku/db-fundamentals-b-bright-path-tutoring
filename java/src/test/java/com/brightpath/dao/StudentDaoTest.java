package com.brightpath.dao;

import com.brightpath.TestDatabase;
import com.brightpath.db.EntityNotFoundException;
import com.brightpath.db.RuleViolationException;
import com.brightpath.db.Transactions;
import com.brightpath.demo.SeedRecords;
import com.brightpath.model.Relationship;
import com.brightpath.model.Student;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;

import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

class StudentDaoTest {

    private static StudentDao students;
    private static long manager;
    private static long oseiFamily;

    @BeforeAll
    static void connect() {
        students = new StudentDao(new Transactions(TestDatabase.dataSource()));
        manager = TestDatabase.staffId(SeedRecords.MANAGER);
        oseiFamily = TestDatabase.billingGuardianOf(SeedRecords.STUDENT_ABENA);
    }

    private static String uniqueName(String base) {
        return base + " " + UUID.randomUUID().toString().substring(0, 8);
    }

    @Test
    void createdStudentCanBeReadBack() {
        Student created = students.create(manager, uniqueName("Kwame Osei"), oseiFamily, Relationship.PARENT);

        Student read = students.findById(created.id()).orElseThrow();

        assertEquals(created, read);
        assertTrue(read.active());
        assertEquals(oseiFamily, read.billingGuardianId());
    }

    @Test
    void findAllIncludesLegacyAndNewStudents() {
        Student created = students.create(manager, uniqueName("Efua Osei"), oseiFamily, Relationship.PARENT);

        var all = students.findAll();

        assertTrue(all.contains(created));
        assertTrue(all.stream().anyMatch(student -> student.fullName().equals(SeedRecords.STUDENT_KOJO)));
    }

    @Test
    void findByIdOfUnknownStudentIsEmpty() {
        assertTrue(students.findById(-1).isEmpty());
    }

    @Test
    void updateChangesTheNameAndKeepsTheId() {
        Student created = students.create(manager, uniqueName("Yaw Osei"), oseiFamily, Relationship.PARENT);
        String newName = uniqueName("Yaw K. Osei");

        Student updated = students.update(manager, created.withFullName(newName));

        assertEquals(created.id(), updated.id());
        assertEquals(newName, students.findById(created.id()).orElseThrow().fullName());
    }

    @Test
    void updatingAnUnknownStudentThrowsNotFound() {
        Student ghost = new Student(-1, "Nobody", oseiFamily, true);

        assertThrows(EntityNotFoundException.class, () -> students.update(manager, ghost));
    }

    @Test
    void deleteDeactivatesAndKeepsTheRow() {
        Student created = students.create(manager, uniqueName("Akosua Osei"), oseiFamily, Relationship.PARENT);

        Student deactivated = students.deactivate(manager, created.id());

        assertFalse(deactivated.active());
        assertFalse(students.findById(created.id()).orElseThrow().active());
    }

    @Test
    void deletingAnUnknownStudentThrowsNotFound() {
        assertThrows(EntityNotFoundException.class, () -> students.deactivate(manager, -1));
    }

    @Test
    void sqlInInputIsStoredAsPlainText() {
        String hostile = "Robert'); DROP TABLE student; -- " + UUID.randomUUID();

        Student created = students.create(manager, hostile, oseiFamily, Relationship.PARENT);

        assertEquals(hostile, students.findById(created.id()).orElseThrow().fullName());
        assertTrue(students.findAll().size() > 1, "the student table is intact");
    }

    @Test
    void billingGuardianMustBeLinkedToTheStudent() {
        Student created = students.create(manager, uniqueName("Ama Osei"), oseiFamily, Relationship.PARENT);
        long stranger = TestDatabase.guardianNotLinkedTo(created.id());

        RuleViolationException refused = assertThrows(RuleViolationException.class,
                () -> students.update(manager, created.withBillingGuardianId(stranger)));

        assertTrue(refused.getMessage().contains("student_billing_contact_fk"), refused.getMessage());
        assertEquals(oseiFamily, students.findById(created.id()).orElseThrow().billingGuardianId(),
                "the refused update was rolled back");
    }

    @Test
    void changesWithoutAValidActorAreRefusedAndNothingIsSaved() {
        String name = uniqueName("No Actor");

        RuleViolationException refused = assertThrows(RuleViolationException.class,
                () -> students.create(999_999, name, oseiFamily, Relationship.PARENT));

        assertTrue(refused.getMessage().contains("does not exist or is not active"), refused.getMessage());
        assertEquals(0, TestDatabase.countStudentsNamed(name));
    }
}
