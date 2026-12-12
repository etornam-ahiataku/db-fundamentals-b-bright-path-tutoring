-- Q1. Completed sessions per tutor in February 2025 (delivered with at least one student attending), listing every tutor, including those with none; delivered sessions are shown for context.
WITH february AS (
    SELECT TIMESTAMP '2025-02-01 00:00' AT TIME ZONE 'Africa/Accra' AS period_start,
           TIMESTAMP '2025-03-01 00:00' AT TIME ZONE 'Africa/Accra' AS period_end
),
delivered AS (
    SELECT s.session_id,
           s.tutor_id,
           EXISTS (SELECT 1
                   FROM session_participant sp
                   WHERE sp.session_id = s.session_id
                     AND sp.attendance = 'ATTENDED') AS completed
    FROM session s
    CROSS JOIN february f
    WHERE s.status = 'DELIVERED'
      AND s.starts_at >= f.period_start
      AND s.starts_at <  f.period_end
)
SELECT sm.full_name                                    AS tutor,
       count(d.session_id) FILTER (WHERE d.completed) AS completed_sessions,
       count(d.session_id)                             AS delivered_sessions
FROM tutor t
JOIN staff_member sm  ON sm.staff_id = t.tutor_id
LEFT JOIN delivered d ON d.tutor_id = t.tutor_id
GROUP BY sm.full_name
ORDER BY completed_sessions DESC, tutor;
