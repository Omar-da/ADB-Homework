-- =====================================================================
-- Axis 3 - step 5 (Q5): fast-refreshable materialized view. Run as HOMEWORKU (F5)
-- after 04_etl.sql.
-- Totals of financial transactions and late fees per year / quarter / region
-- (CITY is kept as a finer level so the same MV also answers Q6; rolling up
-- to year / quarter / region is a plain SUM, see 06_queries.sql).
--
-- Rules Oracle requires for FAST REFRESH of an aggregate MV over a join:
--   * a materialized view log on EVERY table of the join, WITH ROWID and
--     SEQUENCE, INCLUDING NEW VALUES, listing every column the MV uses
--   * COUNT(*), and COUNT(col) next to every SUM(col)
--   * only inner equi-joins, plain GROUP BY columns
-- ON COMMIT means every commit that changes the fact or the dimensions updates
-- the MV incrementally (it applies only the log rows, never rescans the fact).
-- =====================================================================
SET SERVEROUTPUT ON

CREATE MATERIALIZED VIEW LOG ON FACT_BANK_ACTIVITY
  WITH ROWID, SEQUENCE (EVENT_DATE, BRANCH_KEY, TRANSACTION_AMOUNT, LATE_FEE_AMOUNT,
                        TXN_COUNT, PAYMENT_COUNT, LATE_PAYMENT_COUNT, LATE_PAYMENT_AMOUNT)
  INCLUDING NEW VALUES;

CREATE MATERIALIZED VIEW LOG ON DIM_TIME
  WITH ROWID, SEQUENCE (DATE_VALUE, YEAR_NUM, QUARTER_NUM)
  INCLUDING NEW VALUES;

CREATE MATERIALIZED VIEW LOG ON DIM_BRANCH
  WITH ROWID, SEQUENCE (BRANCH_KEY, REGION, CITY)
  INCLUDING NEW VALUES;

CREATE MATERIALIZED VIEW MV_ACTIVITY_YQ_REGION
  BUILD IMMEDIATE
  REFRESH FAST ON COMMIT
AS
SELECT t.YEAR_NUM,
       t.QUARTER_NUM,
       b.REGION,
       b.CITY,
       SUM(f.TRANSACTION_AMOUNT)  AS TOTAL_TRANSACTION_AMOUNT,
       COUNT(f.TRANSACTION_AMOUNT) AS CNT_TRANSACTION_AMOUNT,
       SUM(f.LATE_FEE_AMOUNT)     AS TOTAL_LATE_FEES,
       COUNT(f.LATE_FEE_AMOUNT)   AS CNT_LATE_FEE_AMOUNT,
       SUM(f.LATE_PAYMENT_AMOUNT) AS TOTAL_LATE_PAYMENT_AMOUNT,
       COUNT(f.LATE_PAYMENT_AMOUNT) AS CNT_LATE_PAYMENT_AMOUNT,
       SUM(f.TXN_COUNT)           AS TXN_COUNT,
       COUNT(f.TXN_COUNT)         AS CNT_TXN_COUNT,
       SUM(f.LATE_PAYMENT_COUNT)  AS LATE_PAYMENT_COUNT,
       COUNT(f.LATE_PAYMENT_COUNT) AS CNT_LATE_PAYMENT_COUNT,
       COUNT(*)                   AS CNT_ALL
FROM   FACT_BANK_ACTIVITY f, DIM_TIME t, DIM_BRANCH b
WHERE  f.EVENT_DATE = t.DATE_VALUE
  AND  f.BRANCH_KEY = b.BRANCH_KEY
GROUP BY t.YEAR_NUM, t.QUARTER_NUM, b.REGION, b.CITY;

-- Query rewrite (the optimizer silently answers matching queries from the MV) exists only on
-- Enterprise Edition; on XE this statement fails and is ignored.
BEGIN
  EXECUTE IMMEDIATE 'ALTER MATERIALIZED VIEW MV_ACTIVITY_YQ_REGION ENABLE QUERY REWRITE';
  DBMS_OUTPUT.PUT_LINE('Query rewrite enabled.');
EXCEPTION WHEN OTHERS THEN
  DBMS_OUTPUT.PUT_LINE('Query rewrite not available in this edition (' || SQLCODE || '); MV is queried directly.');
END;
/

-- The view is registered, fast / on commit:
COLUMN MVIEW_NAME FORMAT A24
SELECT MVIEW_NAME, REFRESH_MODE, REFRESH_METHOD, BUILD_MODE, LAST_REFRESH_TYPE, STALENESS
FROM USER_MVIEWS;

-- The MV logs exist (they are empty until the next change):
SELECT LOG_TABLE, ROWIDS, SEQUENCE, INCLUDE_NEW_VALUES FROM USER_MVIEW_LOGS ORDER BY LOG_TABLE;

-- Correctness check: the MV must equal the aggregation of the base tables (both queries return 0 rows).
(SELECT YEAR_NUM, QUARTER_NUM, REGION, CITY, TOTAL_TRANSACTION_AMOUNT, TOTAL_LATE_FEES FROM MV_ACTIVITY_YQ_REGION
 MINUS
 SELECT t.YEAR_NUM, t.QUARTER_NUM, b.REGION, b.CITY, SUM(f.TRANSACTION_AMOUNT), SUM(f.LATE_FEE_AMOUNT)
 FROM FACT_BANK_ACTIVITY f JOIN DIM_TIME t ON t.DATE_VALUE = f.EVENT_DATE JOIN DIM_BRANCH b ON b.BRANCH_KEY = f.BRANCH_KEY
 GROUP BY t.YEAR_NUM, t.QUARTER_NUM, b.REGION, b.CITY)
UNION ALL
(SELECT t.YEAR_NUM, t.QUARTER_NUM, b.REGION, b.CITY, SUM(f.TRANSACTION_AMOUNT), SUM(f.LATE_FEE_AMOUNT)
 FROM FACT_BANK_ACTIVITY f JOIN DIM_TIME t ON t.DATE_VALUE = f.EVENT_DATE JOIN DIM_BRANCH b ON b.BRANCH_KEY = f.BRANCH_KEY
 GROUP BY t.YEAR_NUM, t.QUARTER_NUM, b.REGION, b.CITY
 MINUS
 SELECT YEAR_NUM, QUARTER_NUM, REGION, CITY, TOTAL_TRANSACTION_AMOUNT, TOTAL_LATE_FEES FROM MV_ACTIVITY_YQ_REGION);
