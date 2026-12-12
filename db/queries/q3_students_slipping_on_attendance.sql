-- Q3. Students with two or more February 2025 sessions that were cancelled or missed (no-show), with the breakdown.
SELECT st.full_name                                                                 AS student,
       count(*) FILTER (WHERE s.status = 'CANCELLED' OR sp.attendance = 'WITHDRAWN') AS cancelled,
       count(*) FILTER (WHERE sp.attendance = 'NO_SHOW')                            AS missed,
       count(*)                                                                     AS cancelled_or_missed
FROM session_participant sp
JOIN session s  ON s.session_id = sp.session_id
JOIN student st ON st.student_id = sp.student_id
WHERE s.starts_at >= centre_instant(TIMESTAMP '2025-02-01')
  AND s.starts_at <  centre_instant(TIMESTAMP '2025-03-01')
  AND (s.status = 'CANCELLED' OR sp.attendance IN ('NO_SHOW', 'WITHDRAWN'))
GROUP BY st.student_id, st.full_name
HAVING count(*) >= 2
ORDER BY cancelled_or_missed DESC, student;
