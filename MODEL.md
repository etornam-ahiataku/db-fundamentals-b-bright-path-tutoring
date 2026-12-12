# Bright Path Tutoring Centre: Data Model

This document holds the conceptual ERD, the logical ERD, what each entity means, how
entities relate, how each business rule will be enforced, a check that every business
question can be answered, the ambiguity log, and the reasons behind the design. The
physical schema (PostgreSQL DDL) is built from it.

## 1. What the model must do

The manager needs a database that can:

1. answer the five questions in `BUSINESS_QUESTIONS.md`;
2. **never double-book a tutor**, enforced by the database itself;
3. rebuild any session's full history, including every reschedule, cancellation and
   reinstatement, and the rate that was charged;
4. record **who** changed a rate or a session, and **when**;
5. add **group sessions** (one tutor, several students) without a rebuild;
6. hold the tutors' free-form **progress notes**.

The supplied CSV files are treated as historical evidence, not as the truth. Their
problems, and how each is handled, are in section 10.

### The principle behind the design

**Facts about the past are added, never overwritten.** Rates, charges, session events,
progress notes and the audit log are *append-only*: a correction is a new row that
points at, or voids, the old one, and the old content stays readable. Only the current
state of a booking (its time, tutor and status) and master data (names, contacts) are
updated in place, and every such update is recorded.

## 2. Conceptual ERD

The conceptual ERD shows the business concepts and how they relate, without attributes.

```mermaid
erDiagram
    GUARDIAN }o--|{ STUDENT : "is a guardian or contact of"
    GUARDIAN ||--o{ STUDENT : "is billing contact for"
    STUDENT ||--o{ RATE_ENTRY : "is charged at"
    STUDENT ||--o{ SESSION_PARTICIPANT : "takes part as"
    SESSION ||--|{ SESSION_PARTICIPANT : "is attended by"
    SESSION ||--|{ SESSION_EVENT : "has a history of"
    TUTOR ||--o{ SESSION : "teaches"
    SUBJECT ||--o{ SESSION : "is the topic of"
    TUTOR }o--o{ SUBJECT : "is listed for"
    STAFF_MEMBER ||--o| TUTOR : "may be a"
    SESSION_PARTICIPANT ||--o{ CHARGE : "is billed by"
    RATE_ENTRY ||--o{ CHARGE : "is applied in"
    SESSION_PARTICIPANT ||--o{ PROGRESS_NOTE : "is described by"
    TUTOR ||--o{ PROGRESS_NOTE : "writes"
    STAFF_MEMBER ||--o{ CHANGE_RECORD : "makes"
```

How to read it: `||--o{` means "exactly one on the left, zero or more on the right".
`}o--|{` means "zero or more on the left, one or more on the right", a many-to-many
relationship. `||--o|` means "zero or one".

Every append-only record (rate entry, event, charge, note) also names the staff member
who recorded it. Those lines are left out of the diagram to keep it readable.
`CHANGE_RECORD` (the technical audit trail) can describe a change to any mutable row,
so its link to that row is described in section 7 rather than drawn.

## 3. Entities: what each one means

| Entity | Business meaning |
|---|---|
| **Staff member** | Anyone who changes data at the centre: the manager, administrators, tutors, and one **system account** ("Data migration") used only for importing the legacy files. It exists so every change can name a person. |
| **Tutor** | A staff member with the `TUTOR` role who teaches. Modelled as a *subtype* of staff member: a tutor *is* a staff member, so records can name a tutor like any other staff member. |
| **Subject** | Something taught: Maths, Science, English, French. |
| **Tutor–subject** | The subjects a tutor is officially listed for (from `tutors.csv`). |
| **Guardian** | An adult connected to a student: a parent, legal guardian or other authorised contact. Holds name, phone and email. |
| **Student–guardian** | Links a student to each of their guardians and says how they are related. A student can have several. |
| **Billing contact** | The one guardian a student's sessions are billed to. Every student has exactly one, and that person must be one of the student's linked guardians. |
| **Student** | A child enrolled at the centre. |
| **Rate entry** | One entry in a student's hourly-rate history: the rate, the date it takes effect, who recorded it and when. A wrong entry is *voided* (with who, when and why), never edited or deleted. |
| **Session** | A booked slot: one tutor, one subject, a start and end time, a format (one-to-one or group) and the tutor's status for the slot. It is the thing that occupies the tutor's time. |
| **Session event** | One step in a session's business history: booked, rescheduled, cancelled, reinstated, delivered, or delivery revoked (a correction). It records where the session stood after the step, who asked for it, the reason, who recorded it and when. |
| **Session participant** | One student's place in a session, and that student's attendance. A one-to-one session has exactly one participant; a group session has several. |
| **Charge** | One line in the billing ledger: the amount charged to a participant for a session, with the rate and length used. A correction adds a *reversal* line; nothing is changed. |
| **Progress note** | Free-form text a tutor writes about one student after a session. An amendment is a new note that *supersedes* the old one, which stays readable. |
| **Change record** | One entry in the technical audit trail: which row changed, what it looked like before and after, who changed it and when. |

## 4. Logical ERD

The logical ERD adds attributes, primary keys (PK), foreign keys (FK) and unique keys
(UK). Types are PostgreSQL types; exact sizes are set in the physical schema.

```mermaid
erDiagram
    STAFF_MEMBER {
        bigint staff_id PK
        text full_name
        text role "MANAGER, ADMIN, TUTOR or SYSTEM"
        boolean is_active
    }
    TUTOR {
        bigint tutor_id PK, FK "same value as staff_id"
        text role FK "always TUTOR"
    }
    SUBJECT {
        bigint subject_id PK
        text name UK
    }
    TUTOR_SUBJECT {
        bigint tutor_id PK, FK
        bigint subject_id PK, FK
    }
    GUARDIAN {
        bigint guardian_id PK
        text full_name
        text phone
        text email UK "stored lower-case"
        boolean is_active
    }
    STUDENT {
        bigint student_id PK
        text full_name
        bigint billing_guardian_id FK "must be one of the student's guardians"
        boolean is_active
    }
    STUDENT_GUARDIAN {
        bigint student_id PK, FK
        bigint guardian_id PK, FK
        text relationship "PARENT, GUARDIAN or AUTHORISED_CONTACT"
    }
    STUDENT_RATE {
        bigint rate_id PK
        bigint student_id FK
        numeric hourly_rate_ghs "0 or more"
        date effective_from
        bigint recorded_by FK
        timestamptz recorded_at
        bigint voided_by FK "empty unless voided"
        timestamptz voided_at
        text void_reason
    }
    SESSION {
        bigint session_id PK
        bigint tutor_id FK
        bigint subject_id FK
        text session_format "ONE_TO_ONE or GROUP"
        smallint capacity "1 for one-to-one, 2 or more for group"
        timestamptz starts_at
        timestamptz ends_at "after starts_at"
        text status "SCHEDULED, DELIVERED or CANCELLED"
    }
    SESSION_EVENT {
        bigint event_id PK
        bigint session_id FK
        text event_type "BOOKED, RESCHEDULED, DETAILS_CHANGED, CANCELLED, REINSTATED, DELIVERED, DELIVERY_REVOKED"
        bigint tutor_id FK "session after the event"
        bigint subject_id FK "session after the event"
        text session_format "session after the event"
        smallint capacity "session after the event"
        timestamptz starts_at "session after the event"
        timestamptz ends_at "session after the event"
        text initiated_by "STUDENT, GUARDIAN, TUTOR, CENTRE or empty"
        text reason
        bigint recorded_by FK
        timestamptz recorded_at
    }
    SESSION_PARTICIPANT {
        bigint session_id PK, FK
        bigint student_id PK, FK
        text attendance "empty until recorded; ATTENDED, NO_SHOW or WITHDRAWN"
    }
    CHARGE {
        bigint charge_id PK
        bigint session_id FK
        bigint student_id FK
        bigint rate_id FK "the rate entry applied"
        numeric hourly_rate_ghs "copied from the rate entry"
        integer duration_minutes "copied from the session"
        numeric amount_ghs "rate x minutes / 60; negative for a reversal"
        bigint billed_guardian_id FK "billing contact at billing time"
        timestamptz session_starts_at "session start at billing time"
        bigint subject_id FK "subject at billing time"
        bigint tutor_id FK "tutor at billing time"
        bigint reverses_charge_id FK, UK "empty unless a reversal"
        bigint recorded_by FK
        timestamptz recorded_at
    }
    PROGRESS_NOTE {
        bigint note_id PK
        bigint session_id FK
        bigint student_id FK
        bigint author_id FK "the tutor who wrote it"
        text body
        bigint supersedes_note_id FK, UK "empty unless an amendment"
        bigint recorded_by FK
        timestamptz recorded_at
    }
    AUDIT_LOG {
        bigint audit_id PK
        text table_name
        jsonb row_key
        text action "INSERT, UPDATE or DELETE"
        jsonb old_row
        jsonb new_row
        bigint changed_by FK
        timestamptz changed_at
    }

    STAFF_MEMBER ||--o| TUTOR : "may be a"
    TUTOR ||--o{ TUTOR_SUBJECT : "is listed for"
    SUBJECT ||--o{ TUTOR_SUBJECT : "is offered by"
    STUDENT ||--|{ STUDENT_GUARDIAN : "has"
    GUARDIAN ||--o{ STUDENT_GUARDIAN : "is linked as"
    STUDENT_GUARDIAN ||--o| STUDENT : "is billing contact of"
    STUDENT ||--o{ STUDENT_RATE : "has rate history"
    TUTOR_SUBJECT ||--o{ SESSION : "allows (new bookings)"
    SESSION ||--|{ SESSION_EVENT : "has history"
    SESSION ||--|{ SESSION_PARTICIPANT : "has"
    STUDENT ||--o{ SESSION_PARTICIPANT : "takes part as"
    SESSION_PARTICIPANT ||--o{ CHARGE : "is billed by"
    STUDENT_RATE ||--o{ CHARGE : "is applied in"
    CHARGE |o--o| CHARGE : "reverses"
    SESSION_PARTICIPANT ||--o{ PROGRESS_NOTE : "is described by"
    PROGRESS_NOTE |o--o| PROGRESS_NOTE : "supersedes"
    STAFF_MEMBER ||--o{ AUDIT_LOG : "makes"
```

All primary keys are **surrogate keys** (generated numbers). Names cannot be keys here:
they are not unique, and the data already has a tutor, a guardian and a student who
could all be called "Tetteh". The `recorded_by`, `voided_by`, `author_id` and
`SESSION_EVENT.tutor_id` foreign keys point at `STAFF_MEMBER` or `TUTOR`; those lines are
left out of the diagram to keep it readable.

## 5. Relationships, cardinalities and delete rules

### 5.1 Relationships and cardinalities

| Relationship | Cardinality | Business reason |
|---|---|---|
| Student → Student–guardian ← Guardian | Student 1..*, Guardian 0..* | A student can have several guardians or contacts; a guardian can be linked to siblings. |
| Student → billing contact | Exactly 1 per student | Every bill needs one payer, who must be one of the student's own guardians. |
| Staff member → Tutor | 1 to 0..1 | A tutor's sessions and notes must keep their author. |
| Tutor, Subject → Tutor–subject | Many-to-many | A tutor is listed for several subjects; a subject has several tutors. |
| Tutor–subject → Session | 1 to 0..* | New and changed bookings must use a listed pairing (section 6.6). |
| Session → Session event | 1 to 1..* | Every session starts with a BOOKED event. |
| Session → Participant | 1 to 1..* | A session always has at least one student (section 6.6). |
| Student → Participant | 1 to 0..* | Attendance history is kept. |
| Participant → Charge | 1 to 0..* | A charge and any reversal of it. |
| Rate entry → Charge | 1 to 0..* | Shows exactly which rate entry each charge used. |
| Charge → Charge (reversal) | 0..1 to 0..1 | A charge can be reversed at most once. |
| Student → Rate entry | 1 to 0..* | Rate history explains past bills. |
| Participant → Progress note | 1 to 0..* | Notes belong to one student in one session. |
| Note → Note (amendment) | 0..1 to 0..1 | Each note version is replaced at most once, so a note's versions form one chain. |
| Staff member → everything it recorded | 1 to 0..* | The trail must always name a real person. |

### 5.2 Delete rules, and how PostgreSQL actually applies them

**Policy:** nothing that carries history or money is ever deleted while something depends
on it, and nothing is ever cascade-deleted. Students, guardians and staff are deactivated
(`is_active = false`) instead; sessions are cancelled.

**Rule: every foreign key is `ON DELETE RESTRICT`, with one exception, the billing-contact
key (F6), which is `ON DELETE NO ACTION DEFERRABLE INITIALLY DEFERRED`.**

Why the exception is needed, in PostgreSQL's own terms:

- `RESTRICT` and `NO ACTION` both refuse to delete a row that is still referenced. The
  difference is **when** they check. `RESTRICT` checks immediately and **can never be
  deferred**, even on a key declared `DEFERRABLE`. `NO ACTION` checks at the end of the
  statement, or at `COMMIT` if the key is deferred.
- A key that is `DEFERRABLE INITIALLY DEFERRED` postpones all its checks to `COMMIT`:
  both "does the referenced row exist?" when the child row is inserted or changed, and,
  with `NO ACTION`, "is the parent row still referenced?" when a parent row is deleted.
- The billing contact needs that postponement in two situations:
  1. **Enrolling a student.** `student` points at `student_guardian` (F6), which itself
     points back at `student` (F4), so one of the two keys must wait. The order is: insert
     the student (F6 is not checked yet), then insert the link (F4 is satisfied at once,
     because the student now exists). At `COMMIT`, F6 is checked and passes. F4 stays
     immediate, so the link can never be inserted before the student.
  2. **Changing a student's billing contact and removing the old link** in one
     transaction. With `RESTRICT`, deleting the old link first would fail immediately,
     even though the transaction is about to point the billing contact elsewhere. With
     deferred `NO ACTION`, only the end result is checked.
- If the end result is wrong (a student whose billing contact is not one of their linked
  guardians), the `COMMIT` fails and **the whole transaction rolls back**. The rule is
  just as strict, only checked at the end.
- Every other key is non-deferrable `RESTRICT`. For those keys the two options would
  behave the same in practice; `RESTRICT` is used because it states the intent: "you may
  not delete this".

**On update:** keys are generated numbers that never change, so every key keeps the
default `ON UPDATE NO ACTION`.

### 5.3 Every foreign key

| # | Foreign key (child → parent) | On delete | Deferred? | Note |
|---|---|---|---|---|
| F1 | `tutor(tutor_id, role)` → `staff_member(staff_id, role)` | RESTRICT | No | Subtype key; `tutor.role` is always `TUTOR`, so only TUTOR staff can be tutors, and a tutor's role cannot be changed |
| F2 | `tutor_subject.tutor_id` → `tutor` | RESTRICT | No | |
| F3 | `tutor_subject.subject_id` → `subject` | RESTRICT | No | |
| F4 | `student_guardian.student_id` → `student` | RESTRICT | No | |
| F5 | `student_guardian.guardian_id` → `guardian` | RESTRICT | No | |
| F6 | `student(student_id, billing_guardian_id)` → `student_guardian(student_id, guardian_id)` | **NO ACTION** | **Yes, initially deferred** | The only deferred key (section 5.2) |
| F7 | `student_rate.student_id` → `student` | RESTRICT | No | |
| F8 | `student_rate.recorded_by`, `voided_by` → `staff_member` | RESTRICT | No | |
| F9 | `session.tutor_id` → `tutor` | RESTRICT | No | Fully validated, legacy rows included |
| F10 | `session.subject_id` → `subject` | RESTRICT | No | Fully validated, legacy rows included |
| F11 | `session(tutor_id, subject_id)` → `tutor_subject` | RESTRICT | No | Created **`NOT VALID`** (D2). F9 and F10 still guarantee legacy rows name a real tutor and subject; F11 adds only the pairing rule. |
| F12 | `session_event.session_id` → `session`; `session_event.tutor_id` → `tutor`; `session_event.recorded_by` → `staff_member` | RESTRICT | No | |
| F13 | `session_participant.session_id` → `session`; `session_participant.student_id` → `student` | RESTRICT | No | |
| F14 | `charge(session_id, student_id)` → `session_participant` | RESTRICT | No | |
| F15 | `charge(rate_id, student_id)` → `student_rate(rate_id, student_id)` | RESTRICT | No | Makes sure a charge uses **the same student's** rate (needs a unique key on `student_rate(rate_id, student_id)`; A33) |
| F16 | `charge.reverses_charge_id` → `charge` | RESTRICT | No | Unique, so a charge is reversed at most once |
| F17 | `charge.recorded_by` → `staff_member` | RESTRICT | No | |
| F18 | `progress_note(session_id, student_id)` → `session_participant` | RESTRICT | No | |
| F19 | `progress_note.author_id` → `tutor` | RESTRICT | No | Only a tutor can be a note's author |
| F20 | `progress_note.supersedes_note_id` → `progress_note` | RESTRICT | No | Unique, so a note is superseded at most once |
| F21 | `progress_note.recorded_by` → `staff_member` | RESTRICT | No | |
| F22 | `audit_log.changed_by` → `staff_member` | RESTRICT | No | There is deliberately **no** key from `audit_log` to the audited row: the log must outlive the row, and one log table covers many tables. |
| F23 | `legacy.session_map.session_id` → `session` | RESTRICT | No | Empty for the quarantined row |
| F24 | `charge.billed_guardian_id` → `guardian` | RESTRICT | No | Who the charge was billed to, at billing time |
| F25 | `charge.subject_id` → `subject`; `charge.tutor_id` → `tutor` | RESTRICT | No | The session's subject and tutor at billing time |

Two consequences worth knowing:

- **The `NOT VALID` key (F11) still protects its parent rows.** PostgreSQL skips only
  the one-off check of existing child rows when the key is created. Deleting a
  `tutor_subject` listing that a session uses is still refused. That is why A32 says
  listings in use cannot be removed.
- **Deleting a participant, event, charge, note or rate is also blocked by triggers**
  (append-only and "participants are never deleted"). A session always has at least one
  event and one participant, so the foreign keys alone stop it being deleted. For these
  tables the keys are a second line of defence, not the only one.

## 6. Key rules and how the model enforces them

### 6.1 A tutor is never double-booked

- A tutor's time is held by the **session**, not by each student. A group session books
  the tutor **once** for the slot, with several students. So the rule is read as: *a
  tutor can never be in two overlapping sessions that still hold the slot.*
- **Holding the slot:** sessions that are `SCHEDULED` or `DELIVERED`. A `CANCELLED`
  session frees the slot.
- **Rescheduling** moves the session itself, so its old slot is freed automatically and
  the move is recorded as an event.
- **Time ranges are half-open**: a session from 17:00 to 18:00 does not include 18:00,
  so it does not clash with one starting at 18:00.
- **Enforcement:** a PostgreSQL **exclusion constraint** on `(tutor_id, time range)` for
  sessions that are not cancelled. The database checks it on every insert and update.
  It is also safe when two people book at the same moment, which a check in application
  code is not.

### 6.2 Tutor delivery and student attendance are separate facts

| Where | Values | Meaning |
|---|---|---|
| `session.status` | `SCHEDULED`, `DELIVERED`, `CANCELLED` | The **tutor's** side: was the session delivered? |
| `session_participant.attendance` | *(empty)*, `ATTENDED`, `NO_SHOW`, `WITHDRAWN` | Each **student's** side. Empty means not recorded yet. `WITHDRAWN` means this student's own place was cancelled while the session went ahead. |

- A session is `DELIVERED` when the tutor ran it. That stays true even if every student
  is absent: delivery is recorded, never inferred from attendance.
- `ATTENDED` and `NO_SHOW` can only be recorded on a delivered session.
- Cancelling a whole session changes only the session's status. Participants are left
  as they were, so reinstating the session restores everyone without guessing.
- **If the tutor does not turn up**, the session is not delivered: it is `CANCELLED`
  with `initiated_by = TUTOR`. "Delivered" therefore always means the tutor was there.

**Definitions used everywhere in this project**

| Term | Definition | Stored or worked out |
|---|---|---|
| **Delivered session** | The tutor ran the session (`session.status = DELIVERED`). | Stored, recorded by staff |
| **Completed session** | A delivered session at which **at least one student attended**. | Worked out |
| **Missed session (for a student)** | The student is `NO_SHOW` on a delivered session. | Stored |
| **Cancelled session (for a student)** | The session is `CANCELLED`, or the student is `WITHDRAWN`. | Stored |
| **Rescheduled session** | A session with at least one `RESCHEDULED` event. | Worked out from history |
| **Billable attendance** | A participant `ATTENDED` on a delivered session. Exactly these get a charge. | Stored |

Why "completed" needs an attending student (A29):

1. Question 1's measure is literally "Completed sessions per tutor".
2. The business's own data already separates `COMPLETED` from `NO_SHOW`, so its
   meaning of "completed" excludes sessions where nobody came.
3. Question 2 earns revenue from "completed sessions", and no-shows are not charged.
   "Completed" must therefore mean that someone attended, or questions 1 and 2 would
   disagree about the same word.

A group session where every student is absent is therefore **delivered but not
completed**: it counts towards the tutor's workload and earns no revenue. Question 1
reports completed sessions as its answer, and delivered sessions alongside as context.

### 6.3 Session lifecycle and history

Allowed status changes:

| From | To | Event recorded |
|---|---|---|
| *(new)* | `SCHEDULED` | `BOOKED` |
| `SCHEDULED` | `SCHEDULED` with a new time or tutor | `RESCHEDULED` |
| any | the same status, with only a new subject, format or capacity | `DETAILS_CHANGED` |
| `SCHEDULED` | `CANCELLED` | `CANCELLED` |
| `CANCELLED` | `SCHEDULED` (same or new slot) | `REINSTATED` |
| `SCHEDULED` | `DELIVERED` | `DELIVERED` |
| `DELIVERED` | `SCHEDULED` (same slot) | `DELIVERY_REVOKED`: a manager-only correction with a required reason (section 6.3.1) |
| `DELIVERED` | anything else | **Rejected**: a delivered session cannot be moved or cancelled directly. Its delivery must be revoked first. |

- Every change writes one row to **`session_event`**, *by a database trigger*, so the
  application cannot forget, and nobody can insert events directly. Each event stores the
  session **after** the change (tutor, subject, format, capacity, start, end), who asked for it (`initiated_by`: student, guardian, tutor or centre),
  the reason, the staff member who recorded it and when.
- A session can be rescheduled, cancelled and reinstated any number of times; each step
  is one more event. Its full history is simply its events in order. The slot it moved
  *from* is the previous event's slot.
- Reinstating a session puts it back on the tutor's timetable, so the exclusion
  constraint rejects it if the tutor has been booked in that slot since.

#### 6.3.1 Correcting mistakes without rewriting billing history

Every kind of mistake is fixed with an operation that **adds** history. Nothing that was
recorded is changed or deleted.

| Mistake | How it is corrected | What the history shows | Effect on billing |
|---|---|---|---|
| A student's attendance was recorded wrongly | Change the attendance | Audit log: old and new value, who, when | `ATTENDED` → anything else adds a **reversal**; → `ATTENDED` adds a new charge |
| A session was cancelled by mistake | Reinstate it | `REINSTATED` event | None (cancelled sessions have no charges) |
| **A session was marked delivered by mistake** (it did not happen, or not at that time or with that tutor) | A **manager revokes the delivery**, giving a reason. Then, as needed: cancel it, reschedule it, or deliver it again. | `DELIVERY_REVOKED` event (who, when, why), followed by the normal events | Every charge on the session is **reversed**; charges made by a later delivery are new lines |

How revoking a delivery works:

1. Only a staff member with the `MANAGER` role may do it, and a reason is required.
   The database checks both.
2. The session goes back to `SCHEDULED` in the same slot, and a `DELIVERY_REVOKED`
   event is written.
3. In the same transaction, every participant's attendance is cleared. The existing
   attendance rule (section 6.5) then adds a reversal for each `ATTENDED` participant.
   Reversals are created in **one place only**, whatever caused them.
4. The session is now an ordinary scheduled session. The manager cancels, reschedules
   or delivers it again, and each step is recorded as usual.
5. Progress notes stay attached and readable; a tutor can supersede them if they no
   longer apply.

A worked example: Kojo's session was marked delivered at 70 GHS, but it never happened.

| Step | Ledger lines | Net |
|---|---|---|
| Marked delivered and attended | +70.00 | 70.00 |
| Manager revokes delivery ("session did not take place") | −70.00 (reverses the line above) | 0.00 |
| Manager cancels it (initiated by CENTRE) | none | 0.00 |

Both ledger lines stay forever, with who and when. Revenue is reported by the
**session's date**, so the two lines cancel out within the same month.

`session_event` is the **business history**, used for reports and disputes. `audit_log`
(section 7) is the **technical history** of every row change. They have different jobs:
events are typed and easy to query, while the audit log is complete but generic.

### 6.4 Rates: one valid entry per date, corrections by voiding

- Each student has a **rate history** (`student_rate`). The rate on a date is the
  **valid** (not voided) entry with the latest `effective_from` on or before that date.
- **No two valid entries for the same student and date.** A partial unique index on
  `(student_id, effective_from)` covers only entries that are not voided, so a duplicate
  is rejected outright.
- **Correcting a wrong entry:** void it (recording who, when and why), then add the
  correct entry. Both are kept. Apart from that one-time void stamp, rate entries can
  never be updated or deleted.
- **Changing or correcting a rate never changes a past charge** (section 6.5). The rate
  history says what *should* apply on a date; the charge ledger says what *was* billed.
  If a backdated correction means families should be re-billed, staff do it on purpose
  by reversing the old charges and adding new ones, and both steps are recorded.

### 6.5 Billing: an append-only charge ledger

- When a participant is marked `ATTENDED`, a database trigger adds a **charge** with:
  - the rate entry valid on the session's date (and a copy of its rate);
  - the session's length in minutes;
  - the student's billing contact, and the session's start, subject and tutor, as they
    are at that moment (a reversal copies them from the charge it reverses);
  - the amount: rate × minutes ÷ 60.
- If there is no valid rate for that date, recording attendance fails, so an unpriced
  session can never be delivered unnoticed.
- If attendance is later corrected away from `ATTENDED`, the trigger adds a **reversal**
  line (the same amount, negative) that points at the original charge. Marking the
  student `ATTENDED` again adds a new charge. Nothing is ever edited.
- **Why store the charge instead of working it out each time?** A bill is a financial
  record. It must say exactly what was charged at the time, even after a rate is
  corrected or backdated. Working it out from the rate history each time
  would silently change old bills.
- **Why copy the rate and length into the charge line?** The line is then complete on
  its own, like a line on a printed invoice. A check constraint makes sure the amount
  always equals rate × minutes ÷ 60, so the copies cannot contradict each other. This is
  a deliberate snapshot of a past event, not an accidental duplicate (see section 8).
- No-shows are not charged (A17); question 2 counts completed sessions only.

### 6.6 How the integrity rules are enforced in PostgreSQL

| Rule | Mechanism | When it is checked |
|---|---|---|
| No tutor overlap | Exclusion constraint on `(tutor_id, time range)` for sessions that are not cancelled | Every insert and update |
| Tutor is listed for the subject (new and changed bookings) | Composite foreign key `session(tutor_id, subject_id)` → `tutor_subject`, created as **`NOT VALID`** after the legacy import | See below |
| Format matches capacity | Check: one-to-one has capacity 1; group has 2 or more | Every insert and update |
| No more active participants than capacity | Trigger on `session_participant`. It **locks the session row** first, then counts participants who have not withdrawn. | Every new participant, every participant who rejoins, every capacity change |
| At least one participant | **Deferred constraint trigger** on session insert, checked at `COMMIT`. Participants are never deleted. | End of the booking transaction |
| Attendance only on delivered sessions | Trigger on `session_participant` | Every attendance change |
| Allowed status changes; a delivered session can only be revoked, by a manager, with a reason | Trigger on `session` (it also clears attendance when delivery is revoked) | Every update |
| Billing contact is one of the student's guardians | Composite foreign key F6, `student(student_id, billing_guardian_id)` → `student_guardian`, `ON DELETE NO ACTION DEFERRABLE INITIALLY DEFERRED` (section 5.2) | `COMMIT` |
| A charge uses its own student's rate | Composite foreign key F15 | Every insert |
| Amount = rate × minutes ÷ 60 | Check constraint on `charge` | Every insert |
| A note is written by the session's own tutor, once the session is delivered | Trigger on `progress_note` (it locks the session row while it checks) | Every new note |
| One valid rate per student per date | Partial unique index on non-voided entries | Every insert and void |
| Append-only records | One shared trigger that rejects `UPDATE` and `DELETE` (for rates, only the one-time void stamp is allowed) | Always |
| Events, charges and audit entries come only from the database's own triggers | A trigger that refuses any insert not made by another trigger (`pg_trigger_depth()`) | Every insert |
| A new rate entry starts valid (voiding is a separate, stamped step) | Trigger on `student_rate` | Every insert |
| Only TUTOR staff can be tutors | Composite foreign key F1 | Every insert, and every change of a staff role |
| Unique guardian email, regardless of letter case | Email stored lower-case (checked) plus a unique constraint | Every insert and update |
| Phone format | Check: Ghanaian 10-digit local number | Every insert and update |

**The tutor–subject rule and the 18 legacy exceptions (D2).** A `NOT VALID` foreign key
is a normal foreign key except that PostgreSQL does not check the rows already in the
table when the key is created.

- The import loads all sessions first, then adds the key.
- From then on, PostgreSQL checks it on **every insert**, and on **every update that
  changes `tutor_id` or `subject_id`**. A new booking, or rescheduling a legacy session
  to a different tutor, must use a listed pairing.
- Updating anything else on a legacy session (its status, for instance) does not
  trigger the check, so the 18 exceptions stay exactly as recorded.
- The key is deliberately never validated (`VALIDATE CONSTRAINT` would fail on the 18
  rows). A test will prove that new bad pairings are rejected while the legacy rows
  remain.
- Because the key protects its listings, a tutor–subject listing that sessions rely on
  cannot be deleted.

**Why lock the session row for the capacity check?** Two staff members adding the last
place in a group at the same moment could otherwise both see a free place. Locking the
session row makes the second one wait for the first, then count again.

**Why a deferred trigger for "at least one participant"?** A session and its first
participant are inserted one after the other, so right after the first insert the
session has no participant yet. A *deferred* check waits until the whole booking
transaction commits, and rejects the booking if it still has nobody in it.

### 6.7 Group sessions without a rebuild

A one-to-one session is simply a session with `capacity = 1` and one participant. Group
sessions use exactly the same tables, with `session_format = 'GROUP'` and a larger
capacity. Attendance, charges and notes already work per participant, and delivery is
recorded per session. So adding group sessions means **inserting rows, not changing
tables**.

### 6.8 Progress notes: amend without losing the original

- Notes are stored in PostgreSQL in `progress_note`, one row per note version, attached
  to one **participant** (a session and a student), so in a group each student gets
  their own notes.
- Notes are append-only. To correct or extend a note, a tutor writes a new note that
  **supersedes** the old one. The old text stays readable, and each note can be
  superseded only once, so a note's versions form one chain. The *current* note is the
  one nothing has superseded.
- `author_id` is the tutor who wrote the note, and must be the tutor who taught that
  session; a note can only be written once the session is delivered. `recorded_by` and
  `recorded_at` say who entered it and when. These differ only for imported notes, which "Data migration"
  entered on the tutors' behalf.
- Why PostgreSQL rather than a document store: see A19.

### 6.9 Guardians, contacts and billing

- `student_guardian` links a student to **any number** of guardians or authorised
  contacts, each with a relationship.
- `student.billing_guardian_id` names the **one** billing contact. Because it is a
  required column, "exactly one billing contact" holds by design, with no extra logic.
  Foreign key F6 makes sure that person is also linked to the student. It is checked at
  `COMMIT`, so a student and their first guardian link can be created, or a billing
  contact swapped, in one transaction (section 5.2).
- Siblings can share a guardian row, so a family is billed through one contact.
- The legacy data has one guardian per student, so each is imported as a `PARENT` link
  who is also the billing contact.

## 7. How the database knows who is acting

The audit trail is only as good as its "who". The design:

1. **The actor is declared inside each transaction.** Before any change, the data-access
   code runs `SELECT set_config('app.actor_id', ?, true)` with the staff member's ID as a
   **bound parameter**.
2. **The `true` makes the setting transaction-local.** PostgreSQL discards it
   automatically at `COMMIT` *and* at `ROLLBACK`. So when a pooled connection is handed
   to the next request, no actor is left on it. The next transaction must declare its
   own, or it is rejected.
3. **No actor, no change.** Every trigger that records history (events, audit log,
   charges) and the default for every `recorded_by` column read the actor through one
   shared function. If the setting is missing, the function **raises an error** and the
   whole transaction rolls back. If the ID is not an active staff member, the foreign key
   or the function rejects it.
4. **Rollback is atomic.** History rows are written in the same transaction as the
   change they describe. If the change rolls back, its history rolls back too: there is
   never a change without a record, or a record of a change that did not happen.
5. **Autocommit is not a loophole.** With autocommit on, each statement is its own
   transaction, so a transaction-local actor would disappear before the next statement,
   and that statement would be rejected. The data-access layer therefore runs every write
   in an explicit transaction: declare the actor, make the change, commit.
6. **Reason and initiator** for session events are passed the same way
   (`app.change_reason`, `app.initiated_by`), and are also transaction-local.
7. **Trust boundary.** The actor is asserted by the application, not authenticated by
   the database. The database checks that it names an active staff member, but the
   application uses one shared database account, so a client with that account could
   name another staff member. Tying the actor to a database login would need a login per
   staff member, which changes how the application authenticates people, so it is
   recorded as an assumption (A26) and a known limitation (DESIGN.md section 12).

The **audit log** covers every table whose rows are changed in place: session,
session participant, student, guardian, student–guardian, staff member, tutor,
tutor–subject.
Append-only tables (rates, charges, events, notes) do not need it: their rows are never
changed and already record who and when.

## 8. How the model reaches third normal form (3NF)

- **1NF (one value per field):** `tutors.csv` packs several subjects into one field;
  the model splits them into `tutor_subject` rows.
- **2NF (every non-key fact depends on the whole key):** in the tables with composite
  keys, `tutor_subject` has no other columns. In `session_participant`, attendance
  depends on both the session *and* the student. In `student_guardian`, the
  relationship depends on both the student *and* the guardian.
- **3NF (no fact depends on another non-key fact):** the CSV repeats the guardian's
  name, phone and email on every session row, so they depend on the guardian rather
  than the session. The model stores them once in `guardian`. The rate depends on the
  student and the date, not on the session, so it lives in `student_rate`.
- **Derived values are not stored**, except one: whether a session counts as completed
  is worked out by a query.
- **The deliberate exception: the charge line.** It copies the rate, the length, the
  billing contact and the session's start, subject and tutor, because it is a record of
  what was billed **at a point in time**. Those copies are
  facts about the billing event, not facts that depend on another non-key column and
  are expected to change with it. A check constraint keeps the amount consistent with
  them.
- **Event snapshots** (the slot after each session event) are likewise records of the
  past, not copies of the current session.
- **The audit log** keeps whole-row snapshots as JSON. It is a record of past states,
  not business data that is updated, so normalisation rules about updates do not apply.

## 9. Importing the legacy data

### 9.1 Nothing is lost: the raw files are kept verbatim

The CSV files are loaded **unchanged**, every field as text, into a separate `legacy`
area (a PostgreSQL schema). Repeatable SQL then builds the model above from them. The
raw rows are never edited or deleted, so every source value, including the misleading
rate column, the upper-case email and the quarantined row 40, stays available as
evidence.

| Legacy table | Holds |
|---|---|
| `legacy.session_row` | All 41 rows of `sessions.csv`, exactly as supplied |
| `legacy.rate_change_row` | Both rows of `rate_changes.csv`, exactly as supplied |
| `legacy.tutor_row` | All 4 rows of `tutors.csv`, exactly as supplied |
| `legacy.session_map` | One row per legacy session row: its **disposition** (`IMPORTED`, `MERGED_AS_HISTORY` or `QUARANTINED`) and the new session it became, if any |
| `legacy.import_issue` | One row per data-quality problem: the legacy row, the problem type, details and the decision taken |

The import runs as the **"Data migration"** staff member, except the two logged rate
changes, which are recorded as the **"Centre manager"** (the `changed_by` in the CSV).
Recorded times are the import time, because the real ones are unknown.

### 9.2 What every legacy session row becomes

| Disposition | Legacy rows | Count | Becomes |
|---|---|---|---|
| `IMPORTED` | all except 36, 37, 40 | 38 | One session, one participant, its events, and a charge if attended |
| `MERGED_AS_HISTORY` | 36, 37 | 2 | `BOOKED` and `RESCHEDULED` events of the session made from row 38 (the chain 36 → 37 → 38 is confirmed by `rescheduled_from`) |
| `QUARANTINED` | 40 | 1 | Nothing in the operational tables (D1). Kept in `legacy.session_row` with a `DOUBLE_BOOKING` issue that points at row 39 |
| **Total** | | **41** | |

| Legacy status (on imported rows) | Becomes | Count |
|---|---|---|
| `COMPLETED` | Session `DELIVERED`, participant `ATTENDED`, one charge | 32 |
| `NO_SHOW` | Session `DELIVERED`, participant `NO_SHOW`, no charge (A30) | 4 |
| `CANCELLED` | Session `CANCELLED`; participant attendance empty | 2 |

Each session is built the way the live system would build it, so the same rules and
triggers run: insert as `SCHEDULED` (a `BOOKED` event), apply any reschedules, then
mark `DELIVERED` or `CANCELLED`, then record attendance (which creates the charges).
The import gets no special way round the constraints, with one documented exception:
the tutor–subject foreign key is added **after** the legacy sessions are loaded, which is
what lets the 18 legacy exceptions in (D2).

### 9.3 What every legacy field becomes

| Source field | Becomes | Notes |
|---|---|---|
| `session_id` | `legacy.session_map` | Links every new session back to its source row |
| `student_name` | `student.full_name` | 7 students |
| `guardian_name`, `guardian_phone`, `guardian_email` | `guardian`, linked through `student_guardian` as `PARENT` and billing contact | 41 repeated values become 7 guardians. Emails are stored lower-case; row 41's `TETTEH.G@…` is logged (D4) |
| `tutor` | `staff_member` + `tutor` | 4 tutors, all from `tutors.csv` |
| `subject` | `subject` | 4 subjects |
| `scheduled_for`, `duration_min` | `session.starts_at`, `session.ends_at` | Read as Africa/Accra time |
| `status` | `session.status`, `session_participant.attendance`, events | Mapping above |
| `rescheduled_from` | `RESCHEDULED` events | Rows 37 and 38 |
| `hourly_rate_ghs` | **Not used as a session fact** (D3). Checked against the rebuilt rate history | See check R6 |
| `progress_notes` | `progress_note`, authored by the session's tutor | 20 notes imported; row 40's note stays with the quarantined row |
| `rate_changes.csv` (2 rows) | 4 rate entries: an opening entry from `old_rate_ghs` (from 2025-02-01) and a change entry from `new_rate_ghs` (from `effective_from`) for each student | Change entries are recorded by the Centre manager |
| *(other 5 students)* | 5 opening rate entries from the CSV rate, from 2025-02-01 | **9 rate entries** in total |
| `tutors.csv` (4 rows) | 4 tutors and 8 tutor–subject listings | `"Maths; Science"` is split |

### 9.4 Issues recorded

| Issue type | Legacy rows | Count |
|---|---|---|
| `DOUBLE_BOOKING` | 40 (conflicts with 39) | 1 |
| `SUBJECT_NOT_LISTED` | 2, 4, 5, 8, 12, 13, 14, 15, 16, 17, 19, 22, 23, 25, 26, 28, 29, 32 | 18 |
| `RATE_NOT_HISTORICAL` (CSV rate differs from the rate on that day) | 3, 6, 9, 12, 14, 36, 37 | 7 |
| `NOTE_SUBJECT_MISMATCH` (the note names another subject's topic: fractions or decimals outside Maths; essays or reading aloud in Maths or Science) | 2, 4, 5, 17, 18, 20, 40 | 7 |
| `EMAIL_CASE_VARIANT` | 41 | 1 |
| **Total** | | **34** |

A row can have more than one issue (row 40 has two).

### 9.5 Reconciliation checks

These checks run as SQL after every import, and each one must pass. The expected figures
were computed from the CSV files.

| # | Check | Expected |
|---|---|---|
| R1 | Raw rows equal the CSV data lines | 41 sessions, 2 rate changes, 4 tutors |
| R2 | Every legacy session row has exactly one disposition | 38 + 2 + 1 = 41, no row missing or repeated |
| R3 | Source statuses are all accounted for | 33 `COMPLETED` = 32 attended + 1 quarantined; 4 `NO_SHOW` = 4 no-show participants; 2 `CANCELLED` = 2 cancelled sessions; 2 `RESCHEDULED` = 2 `RESCHEDULED` events |
| R4 | Every imported session matches its source row | Same student, tutor, subject, start, and end (start + duration), for all 38 |
| R5 | People and reference data | 7 students; 7 guardians (8 email spellings, 7 once letter case is ignored); 4 tutors; 4 subjects; 8 listings |
| R6 | The CSV rate column matches each student's **current** rate on every row, which confirms the D3 reading of it | 41 of 41 rows; 9 rate entries |
| R7 | Money reconciles to the naive CSV figure | See the bridge below |
| R8 | Notes | 21 non-empty notes = 20 imported + 1 kept with quarantined row 40 |
| R9 | Events | 78 = 38 `BOOKED` + 2 `RESCHEDULED` + 36 `DELIVERED` + 2 `CANCELLED` |
| R10 | Issues | 34, by type as in section 9.4 |
| R11 | Legacy exceptions stay valid | The 18 `SUBJECT_NOT_LISTED` sessions are present, and a new booking with any of those pairings is rejected |

**Money bridge (R7).** It explains, line by line, why the revenue differs from what the
CSV naively suggests:

| | GHS |
|---|---|
| CSV `COMPLETED` rows × CSV rate column | 2,220.00 |
| − Quarantined row 40 (Kojo Mensah, 70/h × 1h) | −70.00 |
| − Historical rate corrections on 5 charged sessions (rows 3, 6, 9, 12, 14, 10 GHS each) | −50.00 |
| **= Total of the charge ledger (32 charges)** | **2,100.00** |

2,100 GHS is exactly the total of question 2 (English 700 + Science 620 + French 440 +
Maths 340).

## 10. Data-quality findings and their resolution

| # | Finding | Resolution |
|---|---|---|
| D1 | Legacy sessions **39 and 40** double-book Mr Adjei on 2025-02-25 13:00–14:00, and both are marked completed. | Session 39 is imported as the real booking. Session 40 is **not** imported as a booking; it stays in `legacy.session_row` and is recorded in `legacy.import_issue` as a double-booking for the manager to investigate. Lower ID = treated as booked first, a documented convention rather than proof (rows 33–41 were added out of date order). |
| D2 | 18 legacy sessions have a tutor teaching a subject that `tutors.csv` does not list for them. | `tutors.csv` stays the official listing. The rule is enforced for new and changed bookings only (section 6.6); the 18 legacy sessions are kept as recorded and flagged in `legacy.import_issue`. |
| D3 | The CSV rate column shows each student's **current** rate, not the rate at the time. | The rate history is rebuilt from `rate_changes.csv`: Kojo Mensah 60 GHS, then 70 from 2025-02-15; Abena Osei 50 GHS, then 60 from 2025-02-15. The other five students keep their CSV rate for the whole period. Opening rates take effect from 2025-02-01, the earliest evidence. The CSV rate column is not used as a session fact. |
| D4 | Fiifi Tetteh's guardian email appears as both `tetteh.g@example.com` and `TETTEH.G@example.com`. Guardian "Mr Tetteh" shares a name with tutor "Mr Tetteh". | Emails are stored lower-case and must be unique regardless of letter case; the variant is logged. The guardian and the tutor are treated as different people, because nothing shows they are the same. |
| D5 | Progress notes repeat four texts and some contradict the subject ("Fractions now solid" on English sessions). | Imported exactly as written on the session they appear on, and flagged. Never moved or rewritten. Their author is taken to be the session's tutor, because the brief says tutors write the notes. |
| D6 | The question-4 session was first booked for 12 Feb (rate 50) but took place on 19 Feb (rate 60). | The rate on the day the session took place applies: 60 GHS. The original booking date is visible in the session's history for the dispute. |

## 11. Ambiguity log

Statuses: **Approved** means agreed at the modelling review; **Decided** means a minor
technical choice made during design and recorded here.

| # | What the brief left unclear | Options considered | Decision | Why | Status |
|---|---|---|---|---|---|
| A1 | How to treat the double-booked legacy sessions 39 and 40 | Keep 39 and quarantine 40; quarantine both; keep both with a special status | Keep 39, quarantine 40 | Keeps a session that very likely happened while never presenting the conflict as a valid booking. | Approved (D1) |
| A2 | Tutors teaching subjects they are not listed for | Don't enforce; add the observed pairs to the listing; enforce for new bookings only | Enforce for new and changed bookings with a `NOT VALID` foreign key | Keeps the rule true from now on without rewriting history. | Approved (D2) |
| A3 | Rates before the logged changes, and when the opening rates started | Rebuild from the change log; trust the CSV rate column | Rebuild from the change log, opening rates from 2025-02-01 | The CSV column is documented as the current rate. | Approved (D3) |
| A4 | Inconsistent email and a shared surname | Keep as found; normalise; merge people by name | Lower-case emails; never merge people by name | Prevents duplicate guardians without guessing identities. | Approved (D4) |
| A5 | Notes that contradict the session subject | Import as written and flag; reassign; drop | Import as written and flag | Never alter historical records. | Approved (D5) |
| A6 | Which rate applies to a rescheduled session | Rate on the day it took place; rate on the original booking date | Day it took place | Matches question 2's wording. | Approved (D6) |
| A7 | "Never booked for two students in the same slot" vs group sessions, which put several students in one slot | Read literally; read as "never in two overlapping sessions" | A tutor can never be in two overlapping sessions that hold the slot | The literal reading would forbid the group sessions the business is adding. | Approved |
| A8 | Which sessions block a tutor's slot | Every status; only scheduled; scheduled and delivered | `SCHEDULED` and `DELIVERED` block it; `CANCELLED` frees it; times are half-open | A delivered session used the tutor's time even if students were absent; a cancelled one did not. | Approved |
| A9 | How to represent reschedules, cancellations and reinstatements | A new session row per attempt (as the CSV does); one session that moves, with history only in the audit log; one session that moves, with a dedicated event history | One session that moves, plus a trigger-written `session_event` history | One booking, one bill. Typed events make reporting and disputes reliable; any number of reschedules, cancellations and reinstatements is just more events. | Approved |
| A10 | Where outcomes live | One status on the session; session status derived from attendance; tutor delivery and student attendance recorded separately | Separate: `session.status` for the tutor, `attendance` for each student | A group session can be delivered even if every student is absent. | Approved |
| A11 | How to record who changed what, and when | "Last changed by" columns; one generic audit log; typed histories only | Typed histories for business facts (events, rates, charges, notes) plus a generic audit log for rows updated in place | Typed histories answer business questions; the audit log makes sure no in-place change goes unrecorded. "Last changed by" columns lose all but the latest change. | Approved |
| A12 | Who the actor is: `rate_changes.csv` says "Centre manager", a role rather than a person | Free-text actor names; a staff table | A staff table. "Centre manager" becomes a staff row with that name. Tutors are staff. A "Data migration" account performs the import. | Every change points at a real row, so it can be checked and reported on. | Approved |
| A13 | When and by whom the legacy reschedules were made (not recorded) | Invent dates; leave the history empty; replay the changes during the import | Replay them as "Data migration", with a reason naming the legacy rows and `initiated_by` left empty | The history shows the real sequence of slots without inventing who or when; the times recorded are honestly the import time. | Approved |
| A14 | One guardian per student, or several; billing contact vs other contacts | A single guardian column; a link table with a billing flag; a link table plus a required billing column | Link table for all guardians and contacts, plus a required `billing_guardian_id` that must be one of them | "Exactly one billing contact" is guaranteed by a required column rather than extra logic, and families with two parents or other authorised adults are supported. | Approved |
| A15 | Whether rates depend on the subject, tutor or session format | Per student; per student and format | Per student, for every subject, tutor and format | The data shows one rate per student across subjects and tutors. Group pricing is not stated; adding a format to the rate key later is a small change, not a rebuild. | Approved |
| A16 | Store each charge, or work it out from the rate history | Work it out each time; store a snapshot on the participant row; an append-only charge ledger | Append-only charge ledger, created by trigger when attendance is recorded | Past bills never change when rates are corrected. A ledger handles attendance corrections with reversals, where a snapshot column would have to be edited. | Approved |
| A17 | Are no-shows billed? Are invoices needed? | Bill no-shows; don't; model invoices | No-shows are not charged; no invoice table (charges can be grouped per billing contact) | Question 2 counts completed sessions only; the brief asks for answers and history, not invoicing. | Approved |
| A18 | Who asked for a cancellation or reschedule (not in the CSV) | Ignore; record it | Record `initiated_by` (student, guardian, tutor or centre) on each event; empty for legacy rows. Question 3 still counts every cancellation, as it asks. | A centre cancellation shouldn't count against a student, and disputes need to know who asked for a change. | Approved |
| A19 | Where progress notes belong | PostgreSQL; a document store (e.g. MongoDB) | PostgreSQL, as append-only free text on a participant | Notes are small, few and always read alongside a session and student, which needs joins and one consistent transaction. PostgreSQL handles text of any length and can search it. A second database would add running cost, backups and sync for no gain. | Approved |
| A20 | Should the database stop a student being in two sessions at once? | Enforce now; leave it out | Leave it out for now; record it as a known limitation | The brief only demands the tutor rule. Enforcing it for groups needs extra machinery; it is a candidate for the improvement beyond the brief. | Approved |
| A21 | Time zone of the CSV times | Store as local times; store as instants in Africa/Accra | Store as instants (`timestamptz`), read in Africa/Accra (UTC+0, no daylight saving) | Unambiguous, and safe if the centre ever works across time zones. | Decided |
| A22 | Names are only a title and surname ("Mr Adjei") | Split into first and last names; keep as given | Keep as given in one `full_name` | Splitting would mean inventing first names. | Decided |
| A23 | Phone number format | Free text; a fixed format | Ghanaian 10-digit local numbers, checked by a constraint | All supplied numbers follow it. | Decided |
| A24 | Session length | Fixed 60 minutes; any length | Any length, with the end after the start | All legacy sessions are 60 minutes, but nothing says they must be. | Decided |
| A25 | Time of day a rate takes effect | Exact time; whole day | From the start of its `effective_from` date | The change log is dated by day only. | Decided |
| A26 | How the database knows the acting staff member | Pass the actor as a column on every write; a session-level setting; a transaction-local setting | Transaction-local setting, required by every history trigger | Cannot leak between pooled connections, disappears on rollback, and the application cannot forget it (section 7). The actor is asserted by the application and checked against active staff, not authenticated by the database; per-staff database logins would be needed for that. | Approved |
| A27 | Two rate entries with the same effective date; correcting a wrong rate | Latest recorded wins; edit in place; void and re-enter | At most one valid entry per student and date; a wrong entry is voided (who, when, why) and a new one added | Corrections stay visible and duplicates are impossible. Past charges are unaffected (section 6.4). | Approved |
| A28 | Correcting a progress note | Edit in place; edit with an audit copy; append a superseding note | Append a superseding note; the original stays | Notes can be fixed without destroying what was first written. | Approved |
| A29 | What is a "completed" session? Question 1 says both "deliver" and "completed sessions". | (a) Every delivered session; (b) a delivered session with at least one student attended | **(b).** A completed session is a delivered session at which at least one student attended. Question 1's answer counts completed sessions, with delivered sessions shown alongside as context. | Question 1's measure is "completed sessions"; the business's data separates `COMPLETED` from `NO_SHOW`; and question 2 earns revenue from "completed sessions", which only (b) agrees with, since no-shows are not charged. A group with every student absent is delivered but not completed (section 6.2). | Approved |
| A30 | How is tutor absence recorded, and was the tutor present at a legacy no-show? | Assume present at legacy no-shows; assume absent; add a "tutor absent" status | A tutor who does not turn up means the session is `CANCELLED` with `initiated_by = TUTOR`, so "delivered" always means the tutor was there. Legacy no-shows become delivered sessions with a no-show participant. | The source has no "tutor absent" status, and a no-show describes the student. This affects only the delivered column of question 1 (Adjei 14, Bonsu 10), not the completed answer. | Approved |
| A31 | How is a session wrongly marked delivered corrected? | Forbid any change; edit the status and delete its charges; revoke the delivery and reverse its charges | A manager revokes the delivery with a required reason (`DELIVERY_REVOKED` event). Attendance is cleared, which reverses every charge through the normal attendance rule. The session can then be cancelled, rescheduled or delivered again. | Mistakes can be fixed, but nothing billed is ever changed or deleted: the original charges and their reversals both stay in the ledger (section 6.3.1). | Approved |
| A32 | Removing a subject from a tutor's listing | Allow deletion; block while sessions rely on it | Blocked while sessions rely on it | The listing explains past bookings. Retiring a listing (e.g. an "active" flag) is left for a later version. | Decided |
| A33 | Could a charge point at another student's rate entry? | Trust the trigger; add a composite key | Composite key F15 on `(rate_id, student_id)` | It costs one unique key and makes the mistake impossible rather than unlikely. | Decided |
| A34 | Delete rule for the billing-contact key (F6), given that PostgreSQL never defers `RESTRICT` | `RESTRICT` like every other key; deferred `NO ACTION` | `ON DELETE NO ACTION DEFERRABLE INITIALLY DEFERRED` | Lets a student be enrolled, or a billing contact swapped, in one transaction, while still rejecting a bad end result at `COMMIT` (section 5.2). | Decided |

## 12. Can every business question be answered reliably?

Expected results below are worked out from the CSV evidence (session 40 quarantined,
rates rebuilt).

| # | Question | Answered from | Logic | Expected result |
|---|---|---|---|---|
| 1 | Completed sessions per tutor, February, including tutors with none | `tutor` **LEFT JOIN** February `session` rows | **Answer:** count completed sessions (delivered, with at least one `ATTENDED` participant; section 6.2). Delivered sessions are shown alongside as context. | **Completed: Adjei 13, Tetteh 12, Bonsu 7, Owusu 0.** Delivered (context): Adjei 14, Tetteh 12, Bonsu 10, Owusu 0. |
| 2 | Revenue by subject at the rate of the day | `charge` → `session` → `subject` | Sum of charge amounts, reversals included, for February sessions | English 700, Science 620, French 440, Maths 340 GHS (total 2,100) |
| 3 | Students with 2 or more cancelled or no-show sessions in February | `session_participant` → `session` | Count a student's participations where the session is `CANCELLED` or attendance is `NO_SHOW` or `WITHDRAWN`; keep counts of 2 or more | Selorm Agbeko: 4 (2 cancelled, 2 no-shows) |
| 4 | Full history and charged rate of Abena Osei's Science session on 2025-02-19 | `session_event` + `charge` | Events in order, each with the slot it moved from; plus the charge line | Booked 12 Feb 18:00 → rescheduled to 13 Feb 18:00 → rescheduled to 19 Feb 18:00 → delivered. Charged 60.00 GHS (60 GHS/h × 60 min). |
| 5 | A student's rate on a date | `student_rate` | Valid entry with the latest `effective_from` on or before the date | Kojo Mensah on 2025-02-10: 60 GHS |

February is taken as `2025-02-01 00:00` up to, but not including, `2025-03-01 00:00`,
Africa/Accra time.
