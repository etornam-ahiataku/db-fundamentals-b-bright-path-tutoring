# Test Report

All results below come from one run, in the order the README gives, on a freshly built
database.

**Environment:** PostgreSQL 17.12 (Docker image `postgres:17`, `psql` inside the
container), Java 21 with Maven 3.10.1, PostgreSQL JDBC driver 42.7.15, JUnit 5.13.4, on
Windows 11.

## Summary

| Area | Checks | Passed | Failed | Not tested | Blocked |
|---|---|---|---|---|---|
| Build and legacy-import reconciliation (`db/build.sql`) | 27 | 27 | 0 | 0 | 0 |
| Database tests (`db/tests/run_tests.sql`) | 122 | 122 | 0 | 0 | 0 |
| Business-question answers checked against the CSV evidence | 5 | 5 | 0 | 0 | 0 |
| Java tests (`mvn test`: integration and unit) | 37 | 37 | 0 | 0 | 0 |
| Java demo (`mvn compile exec:java`) | 1 | 1 | 0 | 0 | 0 |
| Items not covered | 5 | | | 5 | 0 |

No test failed in the final run, and nothing was blocked.

## Database

### Build and reconciliation

The build creates the schema, loads the three CSV files, imports them and runs 27
reconciliation checks (R1a to R11b, MODEL.md section 9.5). All passed, including:

- 41 legacy session rows = 38 imported + 2 merged into history + 1 quarantined;
- every imported session matches its source row (student, tutor, subject, start, end);
- the CSV rate column equals each student's current rate on all 41 rows;
- ledger total 2,100.00 GHS = 2,220.00 (naive CSV) − 70.00 (quarantined row 40) − 50.00
  (historical rate corrections);
- 34 data-quality issues recorded, by type.

### Database tests, by area

| Required area | File | Checks | Result |
|---|---|---|---|
| Primary and foreign keys, check constraints, delete rules, deferred billing-contact key, tutors must have the TUTOR role | `test_01_keys_and_constraints.sql` | 19 | Passed |
| Overlapping booking rejection, back-to-back slots, cancel frees the slot, reinstating and rescheduling into taken slots | `test_02_double_booking.sql` | 9 | Passed |
| Valid rescheduling, cancel, reinstate, deliver; refused transitions; event history including subject, format and capacity changes; change reasons limited to 500 characters; events cannot be inserted directly; the question-4 history | `test_03_session_lifecycle.sql` | 15 | Passed |
| Capacity, withdrawal, minimum one participant (at COMMIT), attendance rules, tutor-subject rule and the legacy exceptions | `test_04_participants_and_capacity.sql` | 12 | Passed |
| Historical rate on a date, one valid rate per date, voiding, forged stamps and pre-voided entries refused | `test_05_rates.sql` | 12 | Passed |
| Charges at the historical rate, reversals, backdated corrections, manager-only revocation, charges cannot be inserted directly, ledger integrity | `test_06_billing.sql` | 14 | Passed |
| Audit history, actor required, rollback leaves no audit entry, audit entries cannot be inserted directly, actor cleared at COMMIT and ROLLBACK | `test_07_actor_and_audit.sql` | 10 | Passed |
| Progress notes amended without losing the original; only the session's own tutor may write or amend a note, and only once the session is delivered | `test_08_notes.sql` | 9 | Passed |
| Group sessions: per-student charges and notes, all-absent group | `test_09_group_sessions.sql` | 3 | Passed |
| The five business queries, run from their own files; tutors and students with the same name stay separate (Q1, Q3); each session's history stays separate when several sessions match (Q4) | `test_10_business_questions.sql` | 11 | Passed |
| Family statements (the improvement); old lines keep the billed date, subject, tutor and billing contact after a correction or a change of billing contact | `test_11_family_statements.sql` | 8 | Passed |

### Business-question answers

Each answer matches an independent calculation from the raw CSV files (done outside the
database):

| # | Answer |
|---|---|
| Q1 | Completed sessions: Mr Adjei 13, Mr Tetteh 12, Ms Bonsu 7, **Ms Owusu 0** (delivered: 14, 12, 10, 0) |
| Q2 | English 700.00, Science 620.00, French 440.00, Maths 340.00 GHS |
| Q3 | Selorm Agbeko: 2 cancelled + 2 missed = 4 |
| Q4 | Booked 12 Feb 18:00 → rescheduled to 13 Feb 18:00 → rescheduled to 19 Feb 18:00 → delivered → charged 60.00 GHS (rate entry effective 15 Feb) |
| Q5 | Kojo Mensah on 2025-02-10: 60.00 GHS |

## Java

| Required area | Test | Checks | Result |
|---|---|---|---|
| Database connectivity | every integration test class | 30 | Passed |
| Create, read, update, delete: students (delete deactivates) | `StudentDaoTest` | 10 | Passed |
| Create, read, update, delete: sessions (update reschedules, delete cancels); finding sessions that overlap a period | `SessionDaoTest` | 12 | Passed |
| Parameterised queries: hostile input stored as plain text | `StudentDaoTest.sqlInInputIsStoredAsPlainText` | 1 | Passed |
| Exception handling: double-booking, rule violations, unknown ids, missing actor | `SessionDaoTest`, `StudentDaoTest` | 9 | Passed |
| Transactions: half-done work rolled back, on a fresh and on a reused connection | `TransactionsTest` | 2 | Passed |
| Resource handling: every connection closed after success and failure | `TransactionsTest` | 1 | Passed |
| Reused (pooled) connection: no actor left over, autocommit restored | `TransactionsTest` | 1 | Passed |
| Reads run read-only: a write inside a read is refused | `TransactionsTest` | 1 | Passed |
| A change committed before autocommit could be restored is reported as saved, and the connection is aborted rather than reused | `TransactionsTest` | 1 | Passed |
| Two simultaneous bookings of one slot on separate connections: the second waits on a lock, then is refused (`23P01`) | `ConcurrentBookingTest` | 1 | Passed |
| Two students joining the last place in a group at the same moment: the second waits on the session row, then is refused; the group never exceeds its capacity | `ConcurrentBookingTest` | 1 | Passed |
| Error translation: plain-language messages, batch errors unwrapped, error types (no database needed) | `SqlErrorsTest` | 5 | Passed |
| A change reason over 500 characters is refused before reaching the database | `ChangeReasonTest` | 2 | Passed |

The demo ran end to end. It created, read, renamed and deactivated a student. It booked,
rescheduled and cancelled a session, and showed the database refusing an overlapping
booking and a two-student one-to-one booking.

## Checking that the tests can fail

A test that never fails proves little, so each of these defects was introduced on
purpose, the tests were run, and the code was restored:

| Defect introduced | Caught by |
|---|---|
| Dropped the double-booking exclusion constraint | `test_02` |
| Dropped the attendance billing trigger | `test_06` |
| Made the actor setting outlive its transaction | `test_07` |
| Turned question 1's LEFT JOIN into an inner join | `test_10` (both Q1 checks) |
| Stopped `Transactions` restoring autocommit | `TransactionsTest` |
| Stopped `Transactions` rolling back | `TransactionsTest` (both rollback tests) |
| Dropped the direct-insert guard on `charge` | `test_06` |
| Dropped the check that new rate entries start valid | `test_05` |
| Dropped the TUTOR-role key on `tutor` | `test_01` |
| Removed `SET TRANSACTION READ ONLY` from `Transactions.read` | `TransactionsTest` |
| Made `SessionDao.findForTutor` match only sessions starting in the period | `SessionDaoTest` |
| Removed the plain-language messages from `SqlErrors` | `SqlErrorsTest` (2 tests) |
| Removed the trigger that checks a note's author and session | `test_08` |
| Ran the previous Q1, Q3 and Q4 (grouping by name; `LAG` without `PARTITION BY`) | `test_10` (one check each) |
| Restored the previous statement view (current session and billing contact) | `test_11` |
| Restored the previous `Transactions` (autocommit restored outside the protected block) | `TransactionsTest` |
| Removed the session-row lock from the capacity trigger | `ConcurrentBookingTest` (group-place race) |

## Defects found during testing, and fixed

| Defect | Fix |
|---|---|
| Reconciliation check R6c matched rate changes without matching the student | The check was corrected; the data was right |
| History was stamped with `now()`, the transaction's start time, so steps in one transaction (revoke and re-deliver) could be listed out of order | History is stamped with `clock_timestamp()` |
| `Transactions.write` left autocommit off, so a pooled connection would be handed to the next user inside a transaction | Autocommit is restored after commit and after rollback; a test simulates a pooled connection |
| A failed batch insert hid the database's message inside the driver's batch error | Batch errors are unwrapped to the database's own message |
| The first rollback test could not detect a missing rollback, because its half-done row would also have failed a deferred check | The test now uses a row with no deferred checks |
| A family-statement test depended on the database's locale sort order | The test sorts with `COLLATE "C"` |
| Events, charges and audit entries could be forged with a direct INSERT (found in review) | Only the database's own triggers may insert them (`pg_trigger_depth()`) |
| A rate entry could be inserted already voided, in another staff member's name (found in review) | New rate entries must start valid |
| A manager could be registered as a tutor (found in review) | `tutor(tutor_id, role)` references `staff_member(staff_id, role)`, with role fixed to `TUTOR` |
| Changing a session's subject, format or capacity left no session event (found in review) | A `DETAILS_CHANGED` event records it |
| `Transactions.read` could write to tables without an actor (found in review) | Reads run in a `READ ONLY` transaction |
| `SessionDao.findForTutor` missed a session that started before the period but ran into it (found in review) | It now returns every session overlapping the period |
| The concurrency test proved "the second booking waits" with a fixed half-second sleep (found in review) | It now waits until PostgreSQL reports the second connection blocked on a lock |
| A tutor could write a note on another tutor's session, or on a session not yet delivered (found in review) | A trigger on `progress_note` requires the session's own tutor and a delivered session |
| Q1 and Q3 grouped by name, so two people with the same name would be merged; Q4's `LAG` was not partitioned by session (found in review) | Q1 and Q3 group by id and name; Q4 uses `PARTITION BY e.session_id` |
| Statement lines read the session and billing contact as they are now, so a correction or a change of billing contact rewrote old lines (found in review) | Each charge records its billing contact and the session's start, subject and tutor; statements read those |
| A failure to restore autocommit after a successful commit was reported as a failed change, and the connection could be reused (found in review) | It is logged, the caller gets the result, and the connection is aborted |

## Not tested

| Item | Why |
|---|---|
| The README's PowerShell commands (`docker run` with `${PWD}`, setting `$env:` variables) | The equivalent bash commands were run instead, from Git Bash |
| Java versions other than 21 | Only Java 21 was used to build and run |
| Performance with large data volumes | The data set is 41 sessions; no load testing was done. Kept as a documented limitation (DESIGN.md section 12) |
| Database roles and privileges | Everything ran as the `postgres` superuser. Kept as a documented limitation (DESIGN.md section 12): a production role without schema or trigger rights was not set up or tested |
| Running the business-question tests with a Windows-native `psql` | They read the query files with `cat`, so they are run inside the container |

## Code review

| Check | Result |
|---|---|
| SQL injection | Every Java statement is a `PreparedStatement` built from constant SQL text; no input is concatenated |
| Hardcoded credentials | None in code; Java reads `BP_DB_*` environment variables. The only password is the local Docker default `lab` in the README |
| Resource handling | Every `Connection`, `PreparedStatement` and `ResultSet` is closed by try-with-resources; arrays are freed |
| Dead code | Every Java method and SQL function is used |
| Duplication | Connection, transaction and error handling live in one class (`Transactions`); the centre's time zone is named once in SQL (three helper functions) and once in Java (`CentreTime`); seed names live in `SeedRecords`; each query file states its own period so it runs on its own |
| Observability | Rollback and restore failures are logged as warnings (`java.util.logging`); common rule refusals reach users in plain language with the constraint name |
| Unnecessary abstraction | No DAO interfaces (one implementation each); `DataSource` is the seam the tests use |
| Missing constraints | Every business rule in MODEL.md has a database mechanism, including protection of history against forged inserts; the known gap (a student in two sessions at once) is documented in DESIGN.md |
