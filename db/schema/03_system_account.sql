-- Every change needs an acting staff member, so the first one must exist before the
-- audit triggers are created. This is the only row that has no audit entry.
INSERT INTO staff_member (full_name, role) VALUES ('Data migration', 'SYSTEM');
