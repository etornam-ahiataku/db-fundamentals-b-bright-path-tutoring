-- Loads the three CSV exports unchanged, every field as text. Empty fields become NULL.
-- \copy reads the files from the machine running psql, relative to its working directory
-- (the repository root).
\copy legacy.session_row     FROM 'data/sessions.csv'     WITH (FORMAT csv, HEADER true)
\copy legacy.rate_change_row FROM 'data/rate_changes.csv' WITH (FORMAT csv, HEADER true)
\copy legacy.tutor_row       FROM 'data/tutors.csv'       WITH (FORMAT csv, HEADER true)
