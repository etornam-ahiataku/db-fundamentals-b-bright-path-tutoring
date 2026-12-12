# Bright Path Tutoring Centre: Business Questions

Your database is built to answer these questions. Treat **today as 2025-02-28**;
"last month" means February 2025.

## The rule your database must enforce

**A tutor can never be booked for two students in the same slot.** The database itself must
refuse the second booking; this cannot be left to the application to remember. The data you
were given already contains a tutor who is double-booked. Part of your job is to find it and
make it impossible.

## Questions your SQL must answer

1. **How many sessions did each tutor deliver last month?** Completed sessions per tutor in
   February. Include tutors who delivered none.
2. **Which subjects bring in the most revenue?** Revenue by subject for completed sessions in
   February, charged at the rate that applied on the day of each session.
3. **Which students are slipping on attendance?** Students with two or more sessions in
   February that were cancelled or missed (no-show).
4. **A session's full history, for a disputed bill.** For Abena Osei's Science session that
   finally took place on 2025-02-19, every time it was rescheduled, and the rate she was
   charged.
5. **What was a student's rate on a given date?** For example, Kojo Mensah on 2025-02-10.

## Files

- `data/sessions.csv`: the sessions export. Each row repeats the student and guardian details.
  The rate column always shows the student's current rate, not the rate at the time.
- `data/rate_changes.csv`: the manager's log of rate changes.
- `data/tutors.csv`: the tutors and the subjects they teach.
