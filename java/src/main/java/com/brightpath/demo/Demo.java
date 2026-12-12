package com.brightpath.demo;

import com.brightpath.config.CentreTime;
import com.brightpath.config.DatabaseConfig;
import com.brightpath.dao.IdLookupDao;
import com.brightpath.dao.SessionDao;
import com.brightpath.dao.StudentDao;
import com.brightpath.db.BookingConflictException;
import com.brightpath.db.RuleViolationException;
import com.brightpath.db.Transactions;
import com.brightpath.model.ChangeReason;
import com.brightpath.model.ChangeReason.Initiator;
import com.brightpath.model.NewSession;
import com.brightpath.model.Relationship;
import com.brightpath.model.Session;
import com.brightpath.model.Student;

import java.time.LocalDate;
import java.time.LocalTime;
import java.time.OffsetDateTime;
import java.time.format.DateTimeFormatter;
import java.util.List;

/**
 * Exercises create, read, update and delete for students and sessions against the
 * bright_path database, including the cases the database refuses. Safe to run repeatedly:
 * it books into the first free day for the tutor.
 */
public final class Demo {

    private static final int MAX_DAYS_AHEAD = 366;
    private static final DateTimeFormatter WHEN = DateTimeFormatter.ofPattern("EEE d MMM yyyy HH:mm");

    private Demo() {
    }

    public static void main(String[] args) {
        Transactions transactions = new Transactions(DatabaseConfig.fromEnvironment());
        IdLookupDao lookup = new IdLookupDao(transactions);
        StudentDao students = new StudentDao(transactions);
        SessionDao sessions = new SessionDao(transactions);

        long manager = lookup.activeStaffId(SeedRecords.MANAGER).orElseThrow();
        long tutor = lookup.activeStaffId(SeedRecords.TUTOR_WITHOUT_SESSIONS).orElseThrow();
        long french = lookup.subjectId(SeedRecords.SUBJECT_FRENCH).orElseThrow();
        Student abena = students.findAll().stream()
                .filter(student -> student.fullName().equals(SeedRecords.STUDENT_ABENA))
                .findFirst().orElseThrow();

        heading("Students: create, read, update");
        Student kwame = students.create(manager, "Kwame Osei", abena.billingGuardianId(), Relationship.PARENT);
        show("Created", kwame);
        show("Read back", students.findById(kwame.id()).orElseThrow());
        kwame = students.update(manager, kwame.withFullName("Kwame A. Osei"));
        show("Renamed", kwame);
        show("Students on record", students.findAll().size());

        heading("Sessions: create, read, update, delete (cancel)");
        OffsetDateTime start = firstFreeDay(sessions, tutor).atTime(LocalTime.of(16, 0)).atZone(CentreTime.ZONE).toOffsetDateTime();

        Session booked = sessions.book(manager,
                NewSession.oneToOne(tutor, french, start, start.plusHours(1), kwame.id()),
                new ChangeReason("First French lesson", Initiator.GUARDIAN));
        show("Booked", describe(booked));

        try {
            sessions.book(manager,
                    NewSession.oneToOne(tutor, french, start.plusMinutes(30), start.plusMinutes(90), abena.id()),
                    ChangeReason.NONE);
        } catch (BookingConflictException refused) {
            show("Refused, overlapping booking", refused.getMessage());
        }

        try {
            sessions.book(manager,
                    new NewSession(tutor, french, start.plusHours(3), start.plusHours(4), 1, List.of(kwame.id(), abena.id())),
                    ChangeReason.NONE);
        } catch (RuleViolationException refused) {
            show("Refused, two students in a one-to-one", refused.getMessage());
            show("Sessions saved that day", sessions.findForTutor(tutor, start.minusHours(16), start.plusHours(8)).size()
                    + " (the failed booking left nothing behind)");
        }

        Session moved = sessions.reschedule(manager, booked.id(), tutor, start.plusHours(1), start.plusHours(2),
                new ChangeReason("Clash with a school event", Initiator.STUDENT));
        show("Rescheduled", describe(moved));

        Session cancelled = sessions.cancel(manager, booked.id(), new ChangeReason("Family travelling", Initiator.GUARDIAN));
        show("Cancelled", describe(cancelled));
        show("Read back", describe(sessions.findById(booked.id()).orElseThrow()));

        heading("Students: delete (deactivate)");
        show("Deactivated", students.deactivate(manager, kwame.id()));
    }

    /** The first day, from tomorrow and within a year, on which the tutor has no sessions. */
    private static LocalDate firstFreeDay(SessionDao sessions, long tutorId) {
        LocalDate tomorrow = LocalDate.now(CentreTime.ZONE).plusDays(1);
        for (int offset = 0; offset < MAX_DAYS_AHEAD; offset++) {
            LocalDate day = tomorrow.plusDays(offset);
            if (sessions.findForTutor(tutorId, startOf(day), startOf(day.plusDays(1))).isEmpty()) {
                return day;
            }
        }
        throw new IllegalStateException("The tutor has no free day in the next " + MAX_DAYS_AHEAD + " days");
    }

    private static OffsetDateTime startOf(LocalDate day) {
        return day.atStartOfDay(CentreTime.ZONE).toOffsetDateTime();
    }

    private static String describe(Session session) {
        return "session " + session.id() + ", " + session.status() + ", "
                + WHEN.format(session.startsAt().atZoneSameInstant(CentreTime.ZONE)) + " to "
                + session.endsAt().atZoneSameInstant(CentreTime.ZONE).toLocalTime()
                + ", tutor " + session.tutorId() + ", students " + session.studentIds();
    }

    private static void heading(String title) {
        System.out.println();
        System.out.println("== " + title);
    }

    private static void show(String label, Object value) {
        System.out.printf("%-38s %s%n", label + ":", value);
    }
}
