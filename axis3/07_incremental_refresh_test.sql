-- =====================================================================
-- Axis 3 - step 7: proof that the materialized view is refreshed fast and
-- automatically. Run as HOMEWORKU (F5) after 05_materialized_view.sql.
-- A new OLTP transaction is made, the ETL loads only that one event, and the
-- COMMIT inside RUN_ALL refreshes the MV: no manual refresh call is made.
-- =====================================================================
SET SERVEROUTPUT ON
DECLARE
  c_account CONSTANT NUMBER := 2001;      -- an account created by 03_sample_data.sql
  v_year    NUMBER := EXTRACT(YEAR FROM SYSDATE);
  v_quarter NUMBER := TO_NUMBER(TO_CHAR(SYSDATE, 'Q'));
  v_region  DIM_BRANCH.REGION%TYPE;
  v_city    DIM_BRANCH.CITY%TYPE;
  v_before  NUMBER;
  v_after   NUMBER;
  v_fact    NUMBER;
  FUNCTION mv_total RETURN NUMBER IS
    v NUMBER;
  BEGIN
    SELECT NVL(SUM(TOTAL_TRANSACTION_AMOUNT), 0) INTO v FROM MV_ACTIVITY_YQ_REGION
    WHERE YEAR_NUM = v_year AND QUARTER_NUM = v_quarter AND REGION = v_region AND CITY = v_city;
    RETURN v;
  END;
BEGIN
  SELECT b.REGION, b.CITY INTO v_region, v_city
  FROM ACCOUNT a JOIN DIM_BRANCH b ON b.BRANCH_ID = a.BRANCH_ID WHERE a.ACCOUNT_ID = c_account;

  v_before := mv_total;
  P_MAKE_TRANSACTION('DEPOSIT', 1234, c_account, NULL, 'Incremental refresh test');   -- OLTP change (axis 2 rules apply)
  PKG_DW_ETL.RUN_ALL;                                                                  -- loads 1 new fact row, COMMITs
  v_after := mv_total;

  SELECT COUNT(*) INTO v_fact FROM FACT_BANK_ACTIVITY WHERE EVENT_TYPE = 'DEPOSIT' AND TRANSACTION_AMOUNT = 1234
         AND EVENT_DATE = TRUNC(SYSDATE);
  DBMS_OUTPUT.PUT_LINE('MV total for ' || v_region || '/' || v_city || ' ' || v_year || '-Q' || v_quarter ||
                       ': before = ' || v_before || ', after = ' || v_after || ', difference = ' || (v_after - v_before));
  DBMS_OUTPUT.PUT_LINE(CASE WHEN v_after - v_before = 1234 THEN 'OK: MV refreshed incrementally on commit'
                            ELSE 'CHECK: difference is not 1234' END);
END;
/

-- Re-running the ETL adds nothing (idempotent):
EXEC PKG_DW_ETL.RUN_ALL;
SELECT COUNT(*) AS FACT_ROWS,
       (SELECT COUNT(*) FROM BANK_TRANSACTION) + (SELECT COUNT(*) FROM LOAN_PAYMENT) AS OLTP_EVENTS
FROM FACT_BANK_ACTIVITY;

-- Space used by the warehouse (the account has a 100 MB quota on HOMEWORKTS):
SELECT ROUND(SUM(BYTES) / 1024 / 1024, 2) AS TOTAL_MB_USED_BY_HOMEWORKU FROM USER_SEGMENTS;

-- Partitions (Enterprise only; returns no rows on XE where the fact table is not partitioned):
SELECT PARTITION_NAME, HIGH_VALUE_LENGTH, SUBPARTITION_COUNT, NUM_ROWS
FROM USER_TAB_PARTITIONS WHERE TABLE_NAME = 'FACT_BANK_ACTIVITY' ORDER BY PARTITION_POSITION;

-- Partition pruning (Enterprise): the plan should list only the Q1 2026 partition in Pstart/Pstop.
EXPLAIN PLAN FOR
SELECT SUM(TRANSACTION_AMOUNT) FROM FACT_BANK_ACTIVITY
WHERE EVENT_DATE >= DATE '2026-01-01' AND EVENT_DATE < DATE '2026-04-01';
SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +PARTITION'));
