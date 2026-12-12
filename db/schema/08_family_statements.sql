-- Monthly billing statements for families: what each billing contact owes for a month and
-- every charge line behind the total, so staff can answer a billing query from one place.
-- Each line shows what was billed as it stood at billing time: the billing contact, and the
-- session's date, subject and tutor are taken from the charge itself, so later changes to
-- the session or to the family's billing contact never rewrite an old statement. Student,
-- guardian and tutor names are shown as currently recorded.

CREATE VIEW family_statement_line AS
SELECT g.guardian_id                                                       AS billing_guardian_id,
       g.full_name                                                         AS billing_guardian,
       g.email                                                             AS billing_email,
       centre_month_start(c.session_starts_at)                             AS statement_month,
       st.student_id,
       st.full_name                                                        AS student,
       c.session_id,
       c.session_starts_at                                                 AS starts_at,
       sub.name                                                            AS subject,
       tutor.full_name                                                     AS tutor,
       c.charge_id,
       CASE WHEN c.reverses_charge_id IS NULL THEN 'CHARGE' ELSE 'CORRECTION' END AS line_type,
       c.duration_minutes,
       c.hourly_rate_ghs,
       c.amount_ghs,
       c.recorded_at
FROM charge c
JOIN subject sub        ON sub.subject_id = c.subject_id
JOIN staff_member tutor ON tutor.staff_id = c.tutor_id
JOIN student st         ON st.student_id = c.student_id
JOIN guardian g         ON g.guardian_id = c.billed_guardian_id;

COMMENT ON VIEW family_statement_line IS
    'Every charge and correction line, as billed: the billing contact, session date, subject and tutor recorded on the charge.';

CREATE VIEW family_monthly_statement AS
WITH billed AS (
    SELECT billing_guardian_id,
           statement_month,
           sum(CASE WHEN line_type = 'CHARGE' THEN 1 ELSE -1 END) AS sessions_billed,
           sum(amount_ghs)                                        AS amount_due_ghs,
           count(*) FILTER (WHERE line_type = 'CORRECTION')       AS corrections
    FROM family_statement_line
    GROUP BY billing_guardian_id, statement_month
),
-- Missed and cancelled sessions are context, not billing, so they use the student's
-- current billing contact and the session as it stands now.
not_attended AS (
    SELECT st.billing_guardian_id,
           centre_month_start(s.starts_at)              AS statement_month,
           count(*) FILTER (WHERE sp.attendance = 'NO_SHOW')                              AS missed_sessions,
           count(*) FILTER (WHERE s.status = 'CANCELLED' OR sp.attendance = 'WITHDRAWN')  AS cancelled_sessions
    FROM session_participant sp
    JOIN session s  ON s.session_id = sp.session_id
    JOIN student st ON st.student_id = sp.student_id
    WHERE sp.attendance IN ('NO_SHOW', 'WITHDRAWN') OR s.status = 'CANCELLED'
    GROUP BY st.billing_guardian_id, statement_month
),
statement_months AS (
    SELECT billing_guardian_id, statement_month FROM billed
    UNION
    SELECT billing_guardian_id, statement_month FROM not_attended
)
SELECT g.guardian_id                          AS billing_guardian_id,
       g.full_name                            AS billing_guardian,
       g.email                                AS billing_email,
       m.statement_month,
       coalesce(b.sessions_billed, 0)         AS sessions_billed,
       coalesce(b.amount_due_ghs, 0.00)       AS amount_due_ghs,
       coalesce(b.corrections, 0)             AS corrections,
       coalesce(n.missed_sessions, 0)         AS missed_sessions,
       coalesce(n.cancelled_sessions, 0)      AS cancelled_sessions
FROM statement_months m
JOIN guardian g          ON g.guardian_id = m.billing_guardian_id
LEFT JOIN billed b       ON b.billing_guardian_id = m.billing_guardian_id AND b.statement_month = m.statement_month
LEFT JOIN not_attended n ON n.billing_guardian_id = m.billing_guardian_id AND n.statement_month = m.statement_month;

COMMENT ON VIEW family_monthly_statement IS
    'One row per billing contact and month: sessions billed, amount due (net of corrections), corrections, and missed or cancelled sessions.';
