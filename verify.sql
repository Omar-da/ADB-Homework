-- Run while connected as SYSTEM, with Run Script (F5).
-- Take a screenshot of each result for the report.
SET LINESIZE 200
SET PAGESIZE 100
COLUMN TABLESPACE_NAME FORMAT A15
COLUMN FILE_NAME       FORMAT A50
COLUMN MEMBER          FORMAT A50
COLUMN PROFILE         FORMAT A12
COLUMN RESOURCE_NAME   FORMAT A26
COLUMN LIMIT           FORMAT A12
COLUMN GRANTEE         FORMAT A14
COLUMN PRIVILEGE       FORMAT A20

-- ---------------------------------------------------------------------
-- Q3) Every tablespace (permanent and temporary): its total size and the
--     physical path of each of its files on disk.
-- ---------------------------------------------------------------------
SELECT F.TABLESPACE_NAME,
       T.CONTENTS,
       ROUND(SUM(F.BYTES) OVER (PARTITION BY F.TABLESPACE_NAME) / 1024 / 1024) AS TOTAL_SIZE_MB,
       F.FILE_NAME,
       ROUND(F.BYTES / 1024 / 1024) AS FILE_SIZE_MB
FROM (SELECT TABLESPACE_NAME, FILE_NAME, BYTES FROM DBA_DATA_FILES
      UNION ALL
      SELECT TABLESPACE_NAME, FILE_NAME, BYTES FROM DBA_TEMP_FILES) F
JOIN DBA_TABLESPACES T ON T.TABLESPACE_NAME = F.TABLESPACE_NAME
ORDER BY F.TABLESPACE_NAME, F.FILE_NAME;

-- Q1) Check of HOMEWORKTS: current size, autoextend step and maximum per file.
SELECT TABLESPACE_NAME, FILE_NAME,
       ROUND(BYTES/1024/1024, 2) AS CURRENT_MB,
       AUTOEXTENSIBLE,
       ROUND(INCREMENT_BY * (SELECT VALUE FROM V$PARAMETER WHERE NAME='db_block_size')/1024/1024, 2) AS NEXT_INCREMENT_MB,
       ROUND(MAXBYTES/1024/1024, 2) AS FILE_MAX_MB
FROM DBA_DATA_FILES
WHERE TABLESPACE_NAME = 'HOMEWORKTS'
ORDER BY FILE_ID;

SELECT TABLESPACE_NAME,
       ROUND(SUM(BYTES)/1024/1024, 2) AS ALLOCATED_TOTAL_MB,
       ROUND(SUM(CASE WHEN AUTOEXTENSIBLE='YES' THEN MAXBYTES ELSE BYTES END)/1024/1024, 2) AS MAX_TOTAL_MB
FROM DBA_DATA_FILES
WHERE TABLESPACE_NAME = 'HOMEWORKTS'
GROUP BY TABLESPACE_NAME;

-- ---------------------------------------------------------------------
-- Q4) Profile limits and the RESOURCE_LIMIT parameter.
-- ---------------------------------------------------------------------
SELECT PROFILE, RESOURCE_NAME, LIMIT
FROM DBA_PROFILES
WHERE PROFILE = 'HOMEWORKPF'
  AND RESOURCE_NAME IN ('PASSWORD_LIFE_TIME', 'PASSWORD_GRACE_TIME', 'FAILED_LOGIN_ATTEMPTS',
                        'PASSWORD_LOCK_TIME', 'IDLE_TIME', 'SESSIONS_PER_USER')
ORDER BY RESOURCE_NAME;

SELECT NAME, VALUE FROM V$PARAMETER WHERE NAME = 'resource_limit';

-- ---------------------------------------------------------------------
-- Q5) The user: default tablespace, quota, profile, privileges.
-- ---------------------------------------------------------------------
SELECT USERNAME, DEFAULT_TABLESPACE, PROFILE, ACCOUNT_STATUS
FROM DBA_USERS
WHERE USERNAME IN ('HOMEWORKU', 'HW_OWNER');

SELECT USERNAME, TABLESPACE_NAME, MAX_BYTES/1024/1024 AS QUOTA_MB
FROM DBA_TS_QUOTAS
WHERE USERNAME = 'HOMEWORKU';

-- ---------------------------------------------------------------------
-- Q5 + Q6) System privileges, role assignment and table privileges.
-- ---------------------------------------------------------------------
SELECT GRANTEE, PRIVILEGE
FROM DBA_SYS_PRIVS
WHERE GRANTEE IN ('HOMEWORKU', 'HOMEWORK_ROLE')
ORDER BY GRANTEE, PRIVILEGE;

SELECT GRANTEE, GRANTED_ROLE, DEFAULT_ROLE
FROM DBA_ROLE_PRIVS
WHERE GRANTEE = 'HOMEWORKU';

SELECT OWNER, TABLE_NAME, PRIVILEGE, GRANTEE
FROM DBA_TAB_PRIVS
WHERE GRANTEE = 'HOMEWORK_ROLE'
ORDER BY OWNER, TABLE_NAME, PRIVILEGE;

-- ---------------------------------------------------------------------
-- Q7) Redo log files: status BEFORE the switch, the switch, status AFTER.
--     After the switch, the group that was CURRENT becomes ACTIVE and the
--     next group becomes CURRENT with a higher SEQUENCE#.
-- ---------------------------------------------------------------------
PROMPT ===== Redo logs BEFORE the switch =====
SELECT L.GROUP#, L.SEQUENCE#, L.STATUS, L.ARCHIVED, ROUND(L.BYTES/1024/1024) AS SIZE_MB, F.MEMBER
FROM V$LOG L JOIN V$LOGFILE F ON L.GROUP# = F.GROUP#
ORDER BY L.GROUP#, F.MEMBER;

ALTER SYSTEM SWITCH LOGFILE;

PROMPT ===== Redo logs AFTER the switch =====
SELECT L.GROUP#, L.SEQUENCE#, L.STATUS, L.ARCHIVED, ROUND(L.BYTES/1024/1024) AS SIZE_MB, F.MEMBER
FROM V$LOG L JOIN V$LOGFILE F ON L.GROUP# = F.GROUP#
ORDER BY L.GROUP#, F.MEMBER;
