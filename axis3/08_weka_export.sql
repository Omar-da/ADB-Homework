-- =====================================================================
-- Axis 3 - step 8 (Q8): ARFF export for Weka. Run as HOMEWORKU in SQL*Plus, SQLcl
-- or SQL Developer (F5). The file loan_default.arff is written to the client's
-- current directory.
-- One row per customer that has loan payments. Predictors come from the warehouse:
--   AGE_GROUP, ACCOUNT_TYPE (account used for the first payment), HAS_CREDIT_CARD, INCOME_LEVEL
-- Target DEFAULT_LOAN = Yes if the customer made at least one late payment, else No.
-- =====================================================================
CREATE OR REPLACE VIEW V_WEKA_LOAN_DEFAULT AS
SELECT c.AGE_GROUP,
       a.ACCOUNT_TYPE,
       CASE c.HAS_CREDIT_CARD WHEN 'Y' THEN 'Yes' ELSE 'No' END AS HAS_CREDIT_CARD,
       c.INCOME_LEVEL,
       CASE WHEN x.LATE_PAYMENTS > 0 THEN 'Yes' ELSE 'No' END   AS DEFAULT_LOAN
FROM  (SELECT f.CUSTOMER_KEY,
              SUM(f.LATE_PAYMENT_COUNT) AS LATE_PAYMENTS,
              MAX(f.ACCOUNT_KEY) KEEP (DENSE_RANK FIRST ORDER BY f.EVENT_DATE, f.SOURCE_ID) AS ACCOUNT_KEY
       FROM   FACT_BANK_ACTIVITY f
       WHERE  f.EVENT_TYPE = 'LOAN_PAYMENT'
       GROUP BY f.CUSTOMER_KEY) x
JOIN   DIM_CUSTOMER c ON c.CUSTOMER_KEY = x.CUSTOMER_KEY
JOIN   DIM_ACCOUNT  a ON a.ACCOUNT_KEY  = x.ACCOUNT_KEY
WHERE  c.AGE_GROUP <> 'UNKNOWN' AND c.INCOME_LEVEL <> 'UNKNOWN';

-- Class balance (report it: a heavily skewed class changes how accuracy must be read)
SELECT DEFAULT_LOAN, COUNT(*) AS CUSTOMERS FROM V_WEKA_LOAN_DEFAULT GROUP BY DEFAULT_LOAN ORDER BY 1;

SET ECHO OFF
SET FEEDBACK OFF
SET HEADING OFF
SET PAGESIZE 0
SET LINESIZE 1000
SET TRIMSPOOL ON
SET VERIFY OFF
SET TERMOUT OFF
SPOOL loan_default.arff
PROMPT % Bank customers and loans: will the customer be late repaying a loan?
PROMPT % Source: warehouse star schema (DIM_CUSTOMER, DIM_ACCOUNT, FACT_BANK_ACTIVITY). Synthetic data.
PROMPT @RELATION loan_default
PROMPT
-- Nominal value lists are generated from the data, so the header always matches the rows.
SELECT '@ATTRIBUTE AGE_GROUP {' || LISTAGG('''' || V || '''', ',') WITHIN GROUP (ORDER BY V) || '}'
FROM (SELECT DISTINCT AGE_GROUP AS V FROM V_WEKA_LOAN_DEFAULT);
SELECT '@ATTRIBUTE ACCOUNT_TYPE {' || LISTAGG('''' || V || '''', ',') WITHIN GROUP (ORDER BY V) || '}'
FROM (SELECT DISTINCT ACCOUNT_TYPE AS V FROM V_WEKA_LOAN_DEFAULT);
PROMPT @ATTRIBUTE HAS_CREDIT_CARD {'Yes','No'}
SELECT '@ATTRIBUTE INCOME_LEVEL {' || LISTAGG('''' || V || '''', ',') WITHIN GROUP (ORDER BY V) || '}'
FROM (SELECT DISTINCT INCOME_LEVEL AS V FROM V_WEKA_LOAN_DEFAULT);
PROMPT @ATTRIBUTE DEFAULT_LOAN {'Yes','No'}
PROMPT
PROMPT @DATA
SELECT '''' || AGE_GROUP || ''',''' || ACCOUNT_TYPE || ''',''' || HAS_CREDIT_CARD || ''',''' ||
       INCOME_LEVEL || ''',''' || DEFAULT_LOAN || ''''
FROM V_WEKA_LOAN_DEFAULT
ORDER BY AGE_GROUP, ACCOUNT_TYPE, INCOME_LEVEL, DEFAULT_LOAN;
SPOOL OFF
SET TERMOUT ON
SET FEEDBACK ON
SET HEADING ON
PROMPT loan_default.arff written.
