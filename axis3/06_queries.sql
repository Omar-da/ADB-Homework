-- =====================================================================
-- Axis 3 - step 6 (Q6, Q7): analytic queries. Run as HOMEWORKU (F5).
-- =====================================================================
SET LINESIZE 220
SET PAGESIZE 200
COLUMN REGION_LABEL  FORMAT A28
COLUMN CITY_LABEL    FORMAT A22
COLUMN QUARTER_LABEL FORMAT A10
COLUMN ROW_LEVEL     FORMAT A16

-- ---------------------------------------------------------------------
-- Q6. 2026 totals by region > city > quarter, with city subtotals, region
--     subtotals and the grand total in ONE query (GROUP BY ROLLUP).
--     Read from the materialized view: it is already aggregated per
--     year/quarter/region/city, so this scans a few dozen rows, not the fact table.
--     GROUPING() tells a real NULL from a subtotal row (0 = real value, 1 = rolled up).
-- ---------------------------------------------------------------------
SELECT CASE WHEN GROUPING(REGION) = 1 THEN '** ALL REGIONS **' ELSE REGION END           AS REGION_LABEL,
       CASE WHEN GROUPING(REGION) = 1 THEN NULL
            WHEN GROUPING(CITY)   = 1 THEN '(all cities)' ELSE CITY END                  AS CITY_LABEL,
       CASE WHEN GROUPING(CITY) = 1 THEN NULL
            WHEN GROUPING(QUARTER_NUM) = 1 THEN '(all)' ELSE 'Q' || QUARTER_NUM END      AS QUARTER_LABEL,
       CASE GROUPING(REGION) * 4 + GROUPING(CITY) * 2 + GROUPING(QUARTER_NUM)
            WHEN 0 THEN 'DETAIL' WHEN 1 THEN 'CITY SUBTOTAL'
            WHEN 3 THEN 'REGION SUBTOTAL' ELSE 'GRAND TOTAL' END                         AS ROW_LEVEL,
       SUM(TOTAL_TRANSACTION_AMOUNT) AS TOTAL_TRANSACTIONS,
       SUM(TOTAL_LATE_FEES)          AS TOTAL_LATE_FEES
FROM   MV_ACTIVITY_YQ_REGION
WHERE  YEAR_NUM = 2026
GROUP BY ROLLUP (REGION, CITY, QUARTER_NUM)
ORDER BY GROUPING(REGION), REGION, GROUPING(CITY), CITY, GROUPING(QUARTER_NUM), QUARTER_NUM;

-- Same result computed from the base tables (proof that the MV and the fact agree;
-- the EVENT_DATE range gives partition pruning on Enterprise Edition).
SELECT CASE WHEN GROUPING(b.REGION) = 1 THEN '** ALL REGIONS **' ELSE b.REGION END       AS REGION_LABEL,
       CASE WHEN GROUPING(b.REGION) = 1 THEN NULL
            WHEN GROUPING(b.CITY)   = 1 THEN '(all cities)' ELSE b.CITY END               AS CITY_LABEL,
       CASE WHEN GROUPING(b.CITY) = 1 THEN NULL
            WHEN GROUPING(t.QUARTER_NUM) = 1 THEN '(all)' ELSE 'Q' || t.QUARTER_NUM END   AS QUARTER_LABEL,
       SUM(f.TRANSACTION_AMOUNT) AS TOTAL_TRANSACTIONS,
       SUM(f.LATE_FEE_AMOUNT)    AS TOTAL_LATE_FEES
FROM   FACT_BANK_ACTIVITY f
JOIN   DIM_TIME   t ON t.DATE_VALUE = f.EVENT_DATE
JOIN   DIM_BRANCH b ON b.BRANCH_KEY = f.BRANCH_KEY
WHERE  f.EVENT_DATE >= DATE '2026-01-01' AND f.EVENT_DATE < DATE '2027-01-01'
GROUP BY ROLLUP (b.REGION, b.CITY, t.QUARTER_NUM)
ORDER BY GROUPING(b.REGION), b.REGION, GROUPING(b.CITY), b.CITY, GROUPING(t.QUARTER_NUM), t.QUARTER_NUM;

-- ---------------------------------------------------------------------
-- Q7. Branch performance in 2026, per region and quarter:
--     * QTR_TOTAL      total transactions of the branch in the quarter
--     * RANK_IN_REGION rank among the branches of the same region in the same quarter
--                      (1 = highest total; ties share the rank)
--     * YTD_TOTAL      running total since 1 January up to the end of the quarter
--     * GROWTH_AMOUNT / GROWTH_PCT change against the previous quarter
--                      (Q1 is compared with Q4 of 2025, hence the query reads from 2025-10-01)
--     The branch x quarter "spine" guarantees a row (total 0) for quarters in which a branch
--     had no activity, so ranks, running totals and LAG never skip a quarter.
-- ---------------------------------------------------------------------
WITH quarters AS (
  SELECT DISTINCT YEAR_NUM, QUARTER_NUM
  FROM   DIM_TIME
  WHERE  DATE_VALUE >= DATE '2025-10-01' AND DATE_VALUE < DATE '2027-01-01'
),
branch_qtr AS (
  SELECT f.BRANCH_KEY, t.YEAR_NUM, t.QUARTER_NUM, SUM(f.TRANSACTION_AMOUNT) AS QTR_TOTAL
  FROM   FACT_BANK_ACTIVITY f
  JOIN   DIM_TIME t ON t.DATE_VALUE = f.EVENT_DATE
  WHERE  f.EVENT_DATE >= DATE '2025-10-01' AND f.EVENT_DATE < DATE '2027-01-01'
  GROUP BY f.BRANCH_KEY, t.YEAR_NUM, t.QUARTER_NUM
),
spine AS (
  SELECT b.REGION, b.CITY, b.BRANCH_KEY, b.BRANCH_CODE, q.YEAR_NUM, q.QUARTER_NUM,
         COALESCE(bq.QTR_TOTAL, 0) AS QTR_TOTAL
  FROM   DIM_BRANCH b
  CROSS JOIN quarters q
  LEFT JOIN branch_qtr bq
         ON bq.BRANCH_KEY = b.BRANCH_KEY AND bq.YEAR_NUM = q.YEAR_NUM AND bq.QUARTER_NUM = q.QUARTER_NUM
),
analytics AS (
  SELECT s.REGION, s.CITY, s.BRANCH_CODE, s.YEAR_NUM, s.QUARTER_NUM, s.QTR_TOTAL,
         RANK() OVER (PARTITION BY s.REGION, s.YEAR_NUM, s.QUARTER_NUM
                      ORDER BY s.QTR_TOTAL DESC)                                    AS RANK_IN_REGION,
         SUM(s.QTR_TOTAL) OVER (PARTITION BY s.BRANCH_KEY, s.YEAR_NUM
                                ORDER BY s.QUARTER_NUM
                                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)   AS YTD_TOTAL,
         LAG(s.QTR_TOTAL) OVER (PARTITION BY s.BRANCH_KEY
                                ORDER BY s.YEAR_NUM, s.QUARTER_NUM)                 AS PREV_QTR_TOTAL
  FROM   spine s
)
SELECT REGION, CITY, BRANCH_CODE, 'Q' || QUARTER_NUM AS QUARTER_LABEL,
       QTR_TOTAL, RANK_IN_REGION, YTD_TOTAL, PREV_QTR_TOTAL,
       QTR_TOTAL - PREV_QTR_TOTAL AS GROWTH_AMOUNT,
       CASE WHEN PREV_QTR_TOTAL IS NULL OR PREV_QTR_TOTAL = 0 THEN NULL
            ELSE ROUND((QTR_TOTAL - PREV_QTR_TOTAL) / PREV_QTR_TOTAL * 100, 2) END  AS GROWTH_PCT
FROM   analytics
WHERE  YEAR_NUM = 2026
ORDER BY REGION, QUARTER_NUM, RANK_IN_REGION, BRANCH_CODE;
