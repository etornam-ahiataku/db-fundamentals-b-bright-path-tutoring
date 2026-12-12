# Bright Path Tutoring Centre: Database

A PostgreSQL database and a Java (JDBC) data-access layer for a tutoring centre that
arranges one-to-one and group sessions. The database answers the centre's business
questions, makes a double-booked tutor impossible, keeps the full history of every session
and rate change with who made each change, and produces monthly billing statements for
families.

| Document | What it covers |
|---|---|
| [MODEL.md](MODEL.md) | Conceptual and logical ERDs, entities, every foreign key, the legacy import and the ambiguity log |
| [DESIGN.md](DESIGN.md) | Design rationale: modelling and 3NF decisions, rules, history, group sessions, progress notes, JDBC design, the improvement |
| [TEST_REPORT.md](TEST_REPORT.md) | What was tested, results, and what was not tested |
| [BUSINESS_QUESTIONS.md](BUSINESS_QUESTIONS.md) | The questions and the rule the database must enforce |

## Repository layout

```
.github/workflows/    CI: builds the database and runs every test on each push
data/                 legacy CSV exports (the source records, unchanged)
db/
  build.sql           builds the database from scratch: schema, legacy import, reconciliation
  schema/             tables, keys, constraints, triggers and views
  seed/               loads the CSVs into the legacy schema, imports and reconciles them
  queries/            one file per business question, run_all.sql, family statement examples
  tests/              database tests (plain SQL), run_tests.sql runs them all
java/
  pom.xml             Maven build
  src/main/java/...   data-access layer (config, db, model, dao) and the demo
  src/test/java/...   integration tests against the database
```

## Prerequisites

- **Docker**, to run PostgreSQL 17 (the commands below run `psql` inside the container,
  so no local PostgreSQL install is needed).
- **Java 21 or later** and **Maven 3.9 or later**, for the data-access layer.
- **An internet connection the first time**: Docker downloads the `postgres:17` image
  (about 150 MB) and Maven downloads the PostgreSQL JDBC driver and JUnit. Later runs use
  the local copies.

All commands are run from the repository root unless stated otherwise.

## 1. Start PostgreSQL

Start the `postgres:17` container with this repository mounted read-only at `/workspace`,
so `psql` inside it can read the scripts and CSV files. The password `lab` is a local
development default.

PowerShell:

```powershell
docker run --name labdb -e POSTGRES_PASSWORD=lab -p 5432:5432 -v "${PWD}:/workspace:ro" -d postgres:17
```

bash, zsh (Git Bash on Windows: prefix the command with `MSYS_NO_PATHCONV=1`):

```bash
docker run --name labdb -e POSTGRES_PASSWORD=lab -p 5432:5432 -v "$PWD:/workspace:ro" -d postgres:17
```

If a `labdb` container already exists without the mount, remove it first with
`docker rm -f labdb`.

## 2. Build the database and import the data

```
docker exec -w /workspace labdb psql -U postgres -d postgres -f db/build.sql
```

This drops and recreates the `bright_path` database, creates the schema, loads the three
CSV files unchanged into the `legacy` schema, imports them through the same rules as live
use, and prints 27 reconciliation checks. The build fails if any check fails. Run it again
at any time for a clean database.

How problem records are handled (full detail in MODEL.md sections 9 and 10):

- **Double-booking**: legacy row 40 overlaps row 39 for Mr Adjei, so the database refuses
  it; it is quarantined, not imported, and recorded in `legacy.import_issue`.
- **Rescheduled rows** 36 and 37 become the history of the session from row 38.
- **Rates**: the CSV's rate column shows today's rate, so the rate history is rebuilt
  from `rate_changes.csv`.
- **Other problems** (subjects a tutor is not listed for, notes that do not match the
  subject, an upper-case email) are kept as recorded and listed in `legacy.import_issue`.

## 3. Run the business-question queries

```
docker exec -w /workspace labdb psql -U postgres -d bright_path -f db/queries/run_all.sql
```

Each question has its own file in `db/queries/` with a one-line note at the top, so the
files can also be opened and run in any SQL client connected to `bright_path`. The
improvement, monthly family statements, has example queries in
`db/queries/family_statement.sql`.

## 4. Run the database tests

```
docker exec -w /workspace labdb psql -U postgres -d bright_path -f db/tests/run_tests.sql
```

The tests roll back everything they do, and stop at the first failure with a message
starting `FAIL`. The business-question tests read the query files with `cat`, so run them
from the container as shown (or any Unix shell with `psql`).

## 5. Java data-access layer

The database connection comes from three environment variables; there are no credentials
in the code.

PowerShell:

```powershell
$env:BP_DB_URL = "jdbc:postgresql://localhost:5432/bright_path"; $env:BP_DB_USER = "postgres"; $env:BP_DB_PASSWORD = "lab"
```

bash, zsh:

```bash
export BP_DB_URL=jdbc:postgresql://localhost:5432/bright_path BP_DB_USER=postgres BP_DB_PASSWORD=lab
```

Then, from the `java` folder, run the demo, which creates, reads, updates and deletes
students and sessions, including bookings the database refuses:

```
mvn compile exec:java
```

A successful run ends without errors and prints four sections like this (IDs and dates
will differ):

```
== Students: create, read, update
Created:                               Student[id=11, fullName=Kwame Osei, billingGuardianId=5, active=true]
Renamed:                               Student[id=11, fullName=Kwame A. Osei, billingGuardianId=5, active=true]

== Sessions: create, read, update, delete (cancel)
Booked:                                session 63, SCHEDULED, Sun 13 Dec 2026 16:00 to 17:00, tutor 6, students [11]
Refused, overlapping booking:          The tutor is already booked for an overlapping session (session_no_tutor_overlap)
Refused, two students in a one-to-one: Session 65 is full (capacity 1)
Rescheduled:                           session 63, SCHEDULED, Sun 13 Dec 2026 17:00 to 18:00, tutor 6, students [11]
Cancelled:                             session 63, CANCELLED, Sun 13 Dec 2026 17:00 to 18:00, tutor 6, students [11]

== Students: delete (deactivate)
Deactivated:                           Student[id=11, fullName=Kwame A. Osei, billingGuardianId=5, active=false]
```

The two "Refused" lines are expected: they show the database enforcing its rules.

And run the tests (the integration tests need the built database):

```
mvn test
```

The demo and the Java tests add students and sessions in future dates. Rebuild the
database (step 2) whenever you want the original data back.

## Continuous integration

`.github/workflows/ci.yml` runs the same steps on every push and pull request: it starts
PostgreSQL 17, builds the database (which fails if any reconciliation check fails), runs
the queries and the database tests, then the Java tests and the demo.

## Data supplied

`data/sessions.csv`, `data/rate_changes.csv` and `data/tutors.csv` are exports of how the
centre kept its records before this database. They are kept unchanged as evidence; the
`legacy` schema holds an exact copy, and every import decision is traceable to a row.
