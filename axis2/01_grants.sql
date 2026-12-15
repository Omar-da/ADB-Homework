-- Axis 2 - step 1: run once as SYSTEM.
-- HOMEWORKU needs these privileges to create triggers, procedures,
-- functions, packages and sequences. They are granted directly (not via a
-- role) because PL/SQL and dynamic DDL ignore privileges that come from roles.
GRANT CREATE TRIGGER, CREATE PROCEDURE, CREATE SEQUENCE TO HOMEWORKU;
