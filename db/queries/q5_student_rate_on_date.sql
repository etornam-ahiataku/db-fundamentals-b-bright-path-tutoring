-- Q5. A student's hourly rate on a given date (here Kojo Mensah on 2025-02-10): the latest rate entry, not voided, that took effect on or before that date.
WITH params AS (
    SELECT 'Kojo Mensah'::text AS student_name,
           DATE '2025-02-10'   AS on_date
)
SELECT st.full_name        AS student,
       p.on_date,
       r.hourly_rate_ghs,
       r.effective_from,
       recorder.full_name  AS recorded_by
FROM params p
JOIN student st ON st.full_name = p.student_name
JOIN LATERAL (
    SELECT sr.hourly_rate_ghs, sr.effective_from, sr.recorded_by
    FROM student_rate sr
    WHERE sr.student_id = st.student_id
      AND sr.voided_at IS NULL
      AND sr.effective_from <= p.on_date
    ORDER BY sr.effective_from DESC
    LIMIT 1
) r ON true
JOIN staff_member recorder ON recorder.staff_id = r.recorded_by;
