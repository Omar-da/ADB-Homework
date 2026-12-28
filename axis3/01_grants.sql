-- Axis 3 - step 1: run once as SYSTEM.
-- Direct grants (roles are ignored inside PL/SQL and dynamic DDL).
-- CREATE TABLE / SEQUENCE / PROCEDURE / TRIGGER were granted earlier.
GRANT CREATE VIEW, CREATE MATERIALIZED VIEW TO HOMEWORKU;
-- Needed only on editions that support query rewrite (Enterprise); harmless elsewhere.
GRANT QUERY REWRITE TO HOMEWORKU;
