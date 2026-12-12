-- Q4. Timeline of Abena Osei's Science session that took place on 2025-02-19: every booking, reschedule and status change (with the slot it moved from), then each charge line with the hourly rate she was charged.
WITH disputed AS (
    SELECT s.session_id, sp.student_id
    FROM session s
    JOIN session_participant sp ON sp.session_id = s.session_id
    JOIN student st             ON st.student_id = sp.student_id
    JOIN subject sub            ON sub.subject_id = s.subject_id
    WHERE st.full_name = 'Abena Osei'
      AND sub.name = 'Science'
      AND s.status = 'DELIVERED'
      AND centre_date(s.starts_at) = DATE '2025-02-19'
),
history AS (
    SELECT e.recorded_at,
           1                AS kind,
           e.event_id       AS id,
           e.event_type     AS entry,
           CASE WHEN e.event_type IN ('RESCHEDULED', 'REINSTATED')
                THEN lag(e.starts_at) OVER (PARTITION BY e.session_id ORDER BY e.event_id) END AS moved_from,
           e.starts_at      AS slot_start,
           e.tutor_id,
           NULL::numeric    AS hourly_rate_ghs,
           NULL::numeric    AS amount_ghs,
           NULL::date       AS rate_effective_from,
           e.initiated_by,
           e.reason,
           e.recorded_by
    FROM disputed d
    JOIN session_event e ON e.session_id = d.session_id
),
charges AS (
    SELECT c.recorded_at,
           2                AS kind,
           c.charge_id      AS id,
           CASE WHEN c.reverses_charge_id IS NULL THEN 'CHARGE' ELSE 'REVERSAL' END AS entry,
           NULL::timestamptz AS moved_from,
           NULL::timestamptz AS slot_start,
           NULL::bigint     AS tutor_id,
           c.hourly_rate_ghs,
           c.amount_ghs,
           r.effective_from AS rate_effective_from,
           NULL::text       AS initiated_by,
           NULL::text       AS reason,
           c.recorded_by
    FROM disputed d
    JOIN charge c       ON c.session_id = d.session_id AND c.student_id = d.student_id
    JOIN student_rate r ON r.rate_id = c.rate_id
)
SELECT row_number() OVER (ORDER BY t.recorded_at, t.kind, t.id) AS step,
       t.entry,
       t.moved_from,
       t.slot_start,
       tutor.full_name    AS tutor,
       t.hourly_rate_ghs,
       t.amount_ghs,
       t.rate_effective_from,
       t.initiated_by,
       t.reason,
       recorder.full_name AS recorded_by,
       t.recorded_at
FROM (SELECT * FROM history UNION ALL SELECT * FROM charges) t
LEFT JOIN staff_member tutor ON tutor.staff_id = t.tutor_id
JOIN staff_member recorder   ON recorder.staff_id = t.recorded_by
ORDER BY step;
