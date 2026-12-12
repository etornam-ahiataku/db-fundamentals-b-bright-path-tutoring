# Bright Path Tutoring Centre: Design Rationale

This document explains the key decisions behind the database and the data-access layer,
and why they suit this business. The full model (ERDs, every key, the ambiguity log) is in
[MODEL.md](MODEL.md); the implementation is in [db/](db/) and [java/](java/).

## 1. What the business needed, and the shape of the answer

The manager asked for four things: answers to the business questions, a tutor who can
never be double-booked, the full history of any session including the rate charged, and a
record of who changed a rate or a session and when. Group sessions are coming, and tutors
write free-form notes.

One principle runs through the design: **facts about the past are added, never
overwritten.** Rates, charges, session events, notes and the audit trail are append-only.
A correction is a new row (a voided rate, a reversal, a superseding note), so the original
always survives. Only the current state of a booking and master data such as names change
in place, and every such change is recorded.

## 2. Key modelling decisions

| Decision | Why |
|---|---|
| **Surrogate keys** for every table | Names are not unique: the data has a tutor, a guardian and a student who could all be called "Tetteh". |
| **A session is the tutor's slot; a participant is a student's place in it** | A tutor's time is held once per slot, whether one student or several attend. This is what lets group sessions fit without a rebuild (section 6). |
| **Delivery and attendance are separate facts** | `session.status` (`SCHEDULED`, `DELIVERED`, `CANCELLED`) is the tutor's side; `session_participant.attendance` (`ATTENDED`, `NO_SHOW`, `WITHDRAWN`) is each student's. A group session is delivered even if every student is absent. A *completed* session (question 1) is a delivered one with at least one student attending, which matches the business's own `COMPLETED` status and question 2's revenue. |
| **Tutors are a subtype of staff** | Every change must name the person who made it, and tutors make changes too. One `staff_member` table gives every history row a single, checkable actor. |
| **Guardians are linked many-to-many, with one required billing contact** | Families can have two parents or other authorised adults. `student.billing_guardian_id` is a required column, so "exactly one billing contact" holds by design. A deferred foreign key makes sure that contact is one of the student's own guardians. |
| **Centre time is named in one place** | Instants are stored as `timestamptz`. Converting to and from the centre's calendar (Africa/Accra) goes through three small SQL functions (`centre_instant`, `centre_date`, `centre_month_start`) and one Java constant (`CentreTime.ZONE`), so dates such as "February" or "the day of the session" mean the same thing everywhere. |
| **The legacy files are loaded verbatim into a separate `legacy` schema** | Nothing is discarded or silently changed. The import replays every row through the live rules, records each data-quality problem in `legacy.import_issue`, and the build fails unless 27 reconciliation checks pass (41 source rows = 38 sessions + 2 rows of history + 1 quarantined row; ledger 2,100.00 GHS). |

## 3. How the schema reaches third normal form

The legacy export shows the problems normalisation solves:

- **1NF.** `tutors.csv` packs several subjects into one field (`"Maths; Science"`). They
  become rows of `tutor_subject`.
- **2NF.** In tables with composite keys, every other column depends on the whole key:
  a participant's attendance depends on the session *and* the student; a guardian link's
  relationship depends on the student *and* the guardian.
- **3NF.** `sessions.csv` repeats the guardian's name, phone and email on every row, so
  those facts depend on the guardian, not the session; they live once in `guardian`. The
  rate depends on the student and the date, not the session, so it lives in
  `student_rate`. Whether a session counts as completed is worked out by a query, never
  stored.

**One deliberate exception: the charge line.** `charge` copies the hourly rate and the
length of the session. These are facts about a billing event at a point in time, not
values that should follow later changes. A bill must still say what was charged after a
rate is corrected. A check constraint (`charge_amount_matches`) keeps the amount equal to
rate × minutes ÷ 60, so the copies cannot contradict each other. The slot stored on each
session event and the row snapshots in the audit log are records of the past for the
same reason.

## 4. Business rules enforced by the database

The rules are in the database, not in application code, so no program can forget them.

| Rule | Mechanism |
|---|---|
| A tutor is never double-booked | Exclusion constraint `session_no_tutor_overlap` |
| A tutor teaches only listed subjects (new and changed bookings) | Composite foreign key `session_tutor_subject_fk`, created `NOT VALID` after the import |
| Capacity and format agree; no more students than places | Check `session_format_capacity`; trigger that locks the session row and counts active participants |
| Every session has at least one student | Deferred constraint trigger, checked at `COMMIT` |
| Allowed status changes only; a delivered session is fixed until a manager revokes it | Trigger on `session` |
| Attendance only on delivered sessions; attending creates a charge; un-attending reverses it | Triggers on `session_participant` |
| One valid rate per student per date | Partial unique index on non-voided entries |
| Events, charges and audit entries cannot be inserted directly | Only the database's own triggers can insert them (`pg_trigger_depth()`); a new rate entry cannot arrive already voided |
| History cannot be edited or deleted | One shared trigger on events, charges, notes and the audit log; rate entries may only be voided once |
| Every change names its actor | `app_current_actor()`, called by every history trigger |
| Nothing with history is cascade-deleted | Every foreign key is `ON DELETE RESTRICT`, except the billing-contact key (deferred `NO ACTION`, because PostgreSQL never defers `RESTRICT`) |

## 5. Double-booking: impossible by design

```sql
CONSTRAINT session_no_tutor_overlap EXCLUDE USING gist (
    tutor_id WITH =,
    tstzrange(starts_at, ends_at, '[)') WITH &&
) WHERE (status <> 'CANCELLED')
```

- **What it says:** no two rows may have the same tutor *and* overlapping time ranges,
  among sessions that still hold the slot.
- **Half-open ranges (`'[)'`)**: a session from 17:00 to 18:00 does not include 18:00, so
  back-to-back sessions are allowed.
- **Cancelled sessions free the slot**; delivered sessions keep it, because the tutor's
  time was used even if the student did not come.
- **Rescheduling** moves the session row itself, so the old slot is freed automatically;
  reinstating a cancelled session is checked again and refused if the slot was taken.
- **Why a constraint rather than a check in code:** two staff members booking the same slot
  at the same moment would both pass an application check. The constraint's index makes
  PostgreSQL serialise them, and the second is refused.
- **The legacy double-booking** (rows 39 and 40, Mr Adjei, 25 February 13:00) was found by
  this constraint itself: the import replayed the rows in order and the database refused
  row 40, which was quarantined with its evidence.

## 6. Group sessions without a rebuild

A one-to-one session is simply a session with `capacity = 1` and one participant. A group
session is the same row with `session_format = 'GROUP'` and a larger capacity. Everything
that varies per student is already per participant: attendance, charges (each student at
their own rate), and progress notes. Double-booking, history, billing and reporting work
unchanged; the test suite books, delivers and bills group sessions using the same tables.

If the centre decides that group sessions are priced differently, the change is one
column: add the session format to the rate key in `student_rate`. No table needs
rebuilding.

## 7. Historical rates and bills

- **Rate history.** `student_rate` is insert-only. The rate on a date is the valid entry
  with the latest `effective_from` on or before it (`valid_rate_on()`, and question 5). A
  mistake is fixed by voiding the entry (who, when, why) and adding a correct one; a
  partial unique index stops two valid entries for the same date.
- **Bills never change behind anyone's back.** When attendance is recorded, a trigger adds
  a line to the `charge` ledger with the rate entry it used. Correcting attendance adds a
  reversal; a manager revoking a wrongly marked delivery reverses every charge on it. A
  backdated rate correction changes no existing charge: the rate history says what should
  apply, the ledger says what was billed. Re-billing is a deliberate reversal plus a new
  charge, and both are recorded.
- **The disputed bill (question 4).** Abena Osei's Science session was booked for 12
  February, moved to 13 February, then to 19 February, where it was delivered and charged
  60.00 GHS from the rate entry effective 15 February. Every step is in the timeline.

## 8. Session history and the audit trail

- **`session_event`** is the business history: one row per booking, reschedule, change
  of subject, format or capacity, cancellation, reinstatement, delivery or revoked
  delivery, with the session as it stood after the change, who asked for it, the reason,
  who recorded it and when. Triggers write it, so it cannot be skipped, and nothing else
  can insert into it.
- **`audit_log`** is the technical history of every row changed in place (sessions,
  participants, students, guardians, links, staff, tutor listings): before and after as
  JSON, who and when.
- **Who.** Each write transaction starts with `set_config('app.actor_id', ?, true)`. The
  `true` makes it transaction-local: PostgreSQL clears it at `COMMIT` and `ROLLBACK`, so it
  cannot leak to the next user of a pooled connection, and history rows roll back together
  with the change they describe. A change with no valid actor is refused.
- **When.** History is stamped with `clock_timestamp()`, the moment of each change, so
  several steps in one transaction keep their real order.

## 9. Where the progress notes should live: PostgreSQL

**Recommendation: keep them in PostgreSQL**, in `progress_note`, attached to a
participant (one student in one session).

- **They are always read with relational data.** A note only makes sense next to its
  session, student and tutor. Keeping it in the same database means one query, one
  transaction and one consistent backup.
- **The variety is in the text, not the structure.** Notes vary in length and shape, but
  each is a block of text by one tutor about one student. `text` holds any length, and
  PostgreSQL's full-text search can index it if staff ever need to search notes.
- **The volume is small.** A few notes per student per week is tiny for PostgreSQL; a
  document store's scale-out and schema flexibility would buy nothing here.
- **A second database has real costs**: another system to run, secure and back up, and the
  risk of a note referring to a session the main database no longer agrees about.
- **Auditability comes for free.** Notes are append-only: an amendment supersedes the old
  note, which stays readable.

A document store would become worth considering only if notes grew into large, richly
structured documents (attachments, rubrics, media) read on their own, without sessions.
Even then, PostgreSQL's `jsonb` would be the first step, before a second database.

## 10. The data-access layer (JDBC)

**Entities: `Student` and `Session`.** They are the two the business runs on, and each
exercises the database rules that matter:

| Operation | Student | Session |
|---|---|---|
| Create | Enrol a student and link their billing guardian, in one transaction (the deferred key is checked at commit) | Book a session and its students, in one transaction |
| Read | By id; all students | By id (with its students); a tutor's sessions in a period |
| Update | Rename; change billing contact (must be a linked guardian) | Reschedule: new time and/or tutor |
| Delete | **Deactivate**: the student's sessions, charges and rates must stay explainable | **Cancel**: the session is billing and dispute history; cancelling frees the slot and is recorded |

**Structure** (`java/src/main/java/com/brightpath`):

- `config.DatabaseConfig` builds the `DataSource` from `BP_DB_URL`, `BP_DB_USER` and
  `BP_DB_PASSWORD`; there are no credentials in the code or the repository.
- `db.Transactions` is the one place that opens connections, runs a read in a read-only
  transaction or a write in a transaction with the actor (it also owns the names of the
  `app.*` settings), commits or rolls back, restores the connection for reuse, and
  translates `SQLException` into `BookingConflictException`, `RuleViolationException` or
  `DataAccessException`. Every DAO gets this behaviour without repeating it.
- `dao.StudentDao`, `dao.SessionDao` (and `dao.IdLookupDao` for finding ids by name) hold the SQL.
  Every statement is a `PreparedStatement` with bound parameters, and every `Connection`,
  `PreparedStatement` and `ResultSet` is closed by try-with-resources.
- `model` holds immutable records; `demo.Demo` is the runnable demonstration, and
  `demo.SeedRecords` names the imported records the demo and the tests use.
- Refusals by the common rules (double-booking, unlisted subject, billing contact) are
  reported in plain language with the constraint name in brackets; messages from the
  database's rule triggers are already plain language and are passed on as they are.
  Rollback failures are logged as warnings with `java.util.logging`, so no logging
  library is needed.
- **No connection pool, deliberately.** The demo and tests run a handful of short
  transactions, so `PGSimpleDataSource` (a new connection each time) is enough. Because
  everything depends on `javax.sql.DataSource`, a pool such as HikariCP can be swapped in
  without changing any other class, and the tests already prove the layer is safe on a
  reused connection.

**SOLID, where it earns its place.** Each class has one job (connections and transactions;
SQL for one entity; mapping rows). DAOs depend on the `DataSource` abstraction, which the
tests swap for a reused connection to simulate a pool. There are no DAO interfaces: with
one implementation each, they would add files without adding a seam the code needs.

**Tested against the real database** (27 tests): CRUD for both entities, hostile input
stored as plain text, refused double-bookings, rule violations, rollback of half-done work,
reads that cannot write, closed connections, a reused connection that keeps no actor and
gets autocommit back, and two simultaneous bookings of one slot, where the second waits and
is then refused.

## 11. Improvement beyond the brief: monthly family statements

The centre bills families, yet the brief's own example of failure is a parent disputing a
bill that staff cannot explain. Two views now answer a billing query from one place:

- `family_monthly_statement`: per billing contact and month, the sessions billed, the
  amount due (net of corrections), how many corrections there were, and the missed and
  cancelled sessions for context.
- `family_statement_line`: every charge and correction behind that total, with the
  student, date, subject, tutor, length and hourly rate.

They are built on the charge ledger, so statements show exactly what was charged, and
corrections are visible rather than hidden. February's statements add up to February's
revenue (2,100.00 GHS), and the Osei family's statement shows the rate rising from 50 to 60
GHS on 15 February. Example queries are in `db/queries/family_statement.sql`.

## 12. Known limitations

- **A student can still be booked into two sessions at once.** The brief only requires the
  tutor rule; enforcing it per participant would need the slot copied onto participants or
  another locking trigger.
- **Statements are addressed to the student's current billing contact.** If a family
  changes billing contact, past statements move with the student.
- **The database trusts the application's login.** It checks that the actor is an active
  staff member, not who is typing, so a client that can connect could claim to be another
  staff member. In production, separate database roles per application and staff login
  would close this.
- **Legacy history times are import times**, because the real times were never recorded;
  the reasons on each imported event name the legacy row it came from.
