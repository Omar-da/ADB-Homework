-- ADB Oracle assignment: clean setup from an empty exercise schema.
-- Run once in SQL Developer as SYSTEM with Run Script (F5).
-- Replace both password placeholders with private temporary passwords first.

-- 1) HOMEWORKTS starts at 1,000 MB total across three datafiles.
-- Per-file maxima add up to 2,000 MB total; each grows in 10 MB steps.
CREATE TABLESPACE HOMEWORKTS
  DATAFILE '/u01/app/oracle/oradata/XE/homework01.dbf' SIZE 400M AUTOEXTEND ON NEXT 10M MAXSIZE 800M,
           '/u01/app/oracle/oradata/XE/homework02.dbf' SIZE 300M AUTOEXTEND ON NEXT 10M MAXSIZE 600M,
           '/u01/app/oracle/oradata/XE/homework03.dbf' SIZE 300M AUTOEXTEND ON NEXT 10M MAXSIZE 600M
  EXTENT MANAGEMENT LOCAL
  SEGMENT SPACE MANAGEMENT AUTO;

-- 4) Resource limits are enforced only when RESOURCE_LIMIT is TRUE.
ALTER SYSTEM SET RESOURCE_LIMIT = TRUE;
CREATE PROFILE HOMEWORKPF LIMIT
  PASSWORD_LIFE_TIME 30
  PASSWORD_GRACE_TIME 1
  FAILED_LOGIN_ATTEMPTS 3
  PASSWORD_LOCK_TIME 1
  IDLE_TIME 15
  SESSIONS_PER_USER 2;

-- 5) Use temporary passwords different from the SYSTEM password.
CREATE USER HOMEWORKU IDENTIFIED BY "Replace_Homework_Password_1!"
  DEFAULT TABLESPACE HOMEWORKTS
  TEMPORARY TABLESPACE TEMP
  QUOTA 100M ON HOMEWORKTS
  PROFILE HOMEWORKPF;
GRANT CREATE SESSION, CREATE TABLE TO HOMEWORKU;

-- 6) Separate owner schema for the object-level DML privilege test.
CREATE USER HW_OWNER IDENTIFIED BY "Replace_Owner_Password_1!"
  DEFAULT TABLESPACE USERS
  TEMPORARY TABLESPACE TEMP
  QUOTA 10M ON USERS;
GRANT CREATE SESSION, CREATE TABLE TO HW_OWNER;
CREATE ROLE HOMEWORK_ROLE;
GRANT CREATE SESSION TO HOMEWORK_ROLE;
GRANT HOMEWORK_ROLE TO HOMEWORKU;

-- 7) Force a redo log switch and inspect V$LOG/V$LOGFILE with verify.sql.
ALTER SYSTEM SWITCH LOGFILE;

-- After completing the schema and tests, expire the temporary HOMEWORKU
-- password and lock HW_OWNER if this is a dedicated exercise database:
-- ALTER USER HOMEWORKU PASSWORD EXPIRE;
-- ALTER USER HW_OWNER ACCOUNT LOCK;

