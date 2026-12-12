-- Q2. Revenue by subject from February 2025 sessions, at the rate charged on the day of each session (the charge ledger, net of any reversals).
WITH february AS (
    SELECT TIMESTAMP '2025-02-01 00:00' AT TIME ZONE 'Africa/Accra' AS period_start,
           TIMESTAMP '2025-03-01 00:00' AT TIME ZONE 'Africa/Accra' AS period_end
),
february_charges AS (
    SELECT s.subject_id, c.amount_ghs
    FROM charge c
    JOIN session s ON s.session_id = c.session_id
    CROSS JOIN february f
    WHERE s.starts_at >= f.period_start
      AND s.starts_at <  f.period_end
)
SELECT sub.name                           AS subject,
       coalesce(sum(fc.amount_ghs), 0.00) AS revenue_ghs
FROM subject sub
LEFT JOIN february_charges fc ON fc.subject_id = sub.subject_id
GROUP BY sub.name
ORDER BY revenue_ghs DESC, subject;
