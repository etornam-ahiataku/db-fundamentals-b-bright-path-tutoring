-- Family statements for February 2025: what each billing contact owes, with missed and cancelled sessions for context.
SELECT billing_guardian, billing_email, sessions_billed, amount_due_ghs, corrections, missed_sessions, cancelled_sessions
FROM family_monthly_statement
WHERE statement_month = DATE '2025-02-01'
ORDER BY billing_guardian;

-- The lines behind one family's February 2025 statement (the Osei family): each session, rate and amount.
SELECT student, starts_at, subject, tutor, line_type, duration_minutes, hourly_rate_ghs, amount_ghs
FROM family_statement_line
WHERE statement_month = DATE '2025-02-01'
  AND billing_email = 'osei.g@example.com'
ORDER BY starts_at, charge_id;
