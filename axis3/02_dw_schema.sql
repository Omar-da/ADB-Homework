-- =====================================================================
-- Axis 3 - step 2: data warehouse schema. Run as HOMEWORKU (Run Script, F5).
-- Star schema, one fact table:
--   FACT_BANK_ACTIVITY  grain = one posted financial event
--                       (a BANK_TRANSACTION row or a LOAN_PAYMENT row)
--   dimensions          DIM_TIME, DIM_BRANCH, DIM_ACCOUNT, DIM_CUSTOMER
-- Partitioning and bitmap indexes need Oracle Enterprise Edition. Oracle XE 11g
-- raises ORA-00439 for both, so every such statement has a fallback and the
-- script runs unchanged on XE and on Enterprise.
-- =====================================================================
SET SERVEROUTPUT ON

-- Surrogate-key sequences (DIM_TIME uses the date itself as key).
CREATE SEQUENCE SEQ_DIM_BRANCH   START WITH 1;
CREATE SEQUENCE SEQ_DIM_ACCOUNT  START WITH 1;
CREATE SEQUENCE SEQ_DIM_CUSTOMER START WITH 1;

-- ---------------------------------------------------------------------
-- Q4a. Time dimension. Hierarchy: Year > Quarter > Month > Day
--      (week is a side branch: Year > Week > Day).
-- ---------------------------------------------------------------------
CREATE TABLE DIM_TIME (
  DATE_VALUE    DATE         CONSTRAINT PK_DIM_TIME PRIMARY KEY,
  DATE_KEY      NUMBER(8)    NOT NULL CONSTRAINT UQ_DIM_TIME_KEY UNIQUE,   -- YYYYMMDD
  DAY_OF_MONTH  NUMBER(2)    NOT NULL,
  DAY_OF_WEEK   NUMBER(1)    NOT NULL,                                     -- ISO: 1 = Monday
  DAY_NAME      VARCHAR2(10) NOT NULL,
  WEEK_OF_YEAR  NUMBER(2)    NOT NULL,                                     -- ISO week
  MONTH_NUM     NUMBER(2)    NOT NULL,
  MONTH_NAME    VARCHAR2(10) NOT NULL,
  QUARTER_NUM   NUMBER(1)    NOT NULL CONSTRAINT CK_TIME_QUARTER CHECK (QUARTER_NUM BETWEEN 1 AND 4),
  YEAR_NUM      NUMBER(4)    NOT NULL,
  YEAR_QUARTER  VARCHAR2(7)  NOT NULL,                                     -- e.g. 2026-Q3
  IS_WEEKEND    CHAR(1)      NOT NULL CONSTRAINT CK_TIME_WEEKEND CHECK (IS_WEEKEND IN ('Y','N'))  -- Friday/Saturday
);

-- ---------------------------------------------------------------------
-- Branch dimension. Hierarchy: Region > City > Branch.
-- REGION and CITY are not in the OLTP BRANCH table; they come from REF_BRANCH_GEO.
-- ---------------------------------------------------------------------
CREATE TABLE DIM_BRANCH (
  BRANCH_KEY   NUMBER(10)   CONSTRAINT PK_DIM_BRANCH PRIMARY KEY,         -- surrogate
  BRANCH_ID    NUMBER       NOT NULL CONSTRAINT UQ_DIM_BRANCH_ID UNIQUE,  -- business key
  BRANCH_CODE  VARCHAR2(20) NOT NULL,
  ADDRESS      VARCHAR2(200),
  PHONE        VARCHAR2(30),
  CITY         VARCHAR2(50) NOT NULL,
  REGION       VARCHAR2(50) NOT NULL
);

-- ---------------------------------------------------------------------
-- Q4b. Account dimension. Hierarchy: Account type > Account.
-- ---------------------------------------------------------------------
CREATE TABLE DIM_ACCOUNT (
  ACCOUNT_KEY    NUMBER(10)   CONSTRAINT PK_DIM_ACCOUNT PRIMARY KEY,
  ACCOUNT_ID     NUMBER       NOT NULL CONSTRAINT UQ_DIM_ACCOUNT_ID UNIQUE,
  ACCOUNT_NUMBER VARCHAR2(30) NOT NULL,
  ACCOUNT_TYPE   VARCHAR2(30) NOT NULL,
  OPENING_DATE   DATE,
  OPENING_YEAR   NUMBER(4),
  IS_JOINT       CHAR(1)      NOT NULL CONSTRAINT CK_DIM_ACCOUNT_JOINT CHECK (IS_JOINT IN ('Y','N'))
);

-- ---------------------------------------------------------------------
-- Customer dimension. Hierarchy: Age group > Customer; Income level > Customer.
-- ---------------------------------------------------------------------
CREATE TABLE DIM_CUSTOMER (
  CUSTOMER_KEY    NUMBER(10)   CONSTRAINT PK_DIM_CUSTOMER PRIMARY KEY,
  CUSTOMER_ID     NUMBER       NOT NULL CONSTRAINT UQ_DIM_CUSTOMER_ID UNIQUE,
  FULL_NAME       VARCHAR2(130) NOT NULL,
  DATE_OF_BIRTH   DATE,
  AGE_GROUP       VARCHAR2(10) NOT NULL
                  CONSTRAINT CK_DIM_CUST_AGE CHECK (AGE_GROUP IN ('UNDER_18','18-25','26-35','36-45','46-60','OVER_60','UNKNOWN')),
  INCOME_LEVEL    VARCHAR2(10) NOT NULL
                  CONSTRAINT CK_DIM_CUST_INCOME CHECK (INCOME_LEVEL IN ('LOW','MEDIUM','HIGH','UNKNOWN')),
  HAS_CREDIT_CARD CHAR(1)      NOT NULL CONSTRAINT CK_DIM_CUST_CARD CHECK (HAS_CREDIT_CARD IN ('Y','N'))
);

-- ---------------------------------------------------------------------
-- Reference data that the OLTP schema does not contain (see README, "Assumptions").
-- ---------------------------------------------------------------------
CREATE TABLE REF_BRANCH_GEO (
  BRANCH_ID NUMBER       CONSTRAINT PK_REF_BRANCH_GEO PRIMARY KEY,
  CITY      VARCHAR2(50) NOT NULL,
  REGION    VARCHAR2(50) NOT NULL
);
CREATE TABLE REF_CUSTOMER_INCOME (
  CUSTOMER_ID  NUMBER       CONSTRAINT PK_REF_CUSTOMER_INCOME PRIMARY KEY,
  INCOME_LEVEL VARCHAR2(10) NOT NULL CONSTRAINT CK_REF_INCOME CHECK (INCOME_LEVEL IN ('LOW','MEDIUM','HIGH'))
);

-- ---------------------------------------------------------------------
-- Q4c. Fact table + partitioning.
--   Enterprise: composite INTERVAL-HASH partitioning
--       level 1  RANGE-INTERVAL on EVENT_DATE, one partition per calendar quarter,
--                created automatically when the first row of a new quarter arrives
--       level 2  HASH on BRANCH_KEY, 4 subpartitions (even spread, partition-wise joins)
--   XE / no Partitioning option: ORA-00439 -> same table without partitioning.
-- Measures are additive and are 0 (never NULL) when not applicable to the event kind,
-- so SUM() is always correct and COUNT columns can be summed.
-- ---------------------------------------------------------------------
DECLARE
  v_cols     VARCHAR2(4000);
  v_part     BOOLEAN := TRUE;
  v_is_part  NUMBER;

  PROCEDURE run_ddl (p_main IN VARCHAR2, p_fallback IN VARCHAR2) IS
  BEGIN
    EXECUTE IMMEDIATE p_main;
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLCODE = -439 THEN   -- feature not enabled in this edition
        DBMS_OUTPUT.PUT_LINE('ORA-00439: using the non-enterprise fallback for: ' || SUBSTR(p_main, 1, 60));
        EXECUTE IMMEDIATE p_fallback;
      ELSE
        RAISE;
      END IF;
  END;
BEGIN
  v_cols := q'[
    EVENT_DATE          DATE          NOT NULL,
    BRANCH_KEY          NUMBER(10)    NOT NULL,
    ACCOUNT_KEY         NUMBER(10)    NOT NULL,
    CUSTOMER_KEY        NUMBER(10)    NOT NULL,
    EVENT_TYPE          VARCHAR2(15)  NOT NULL,
    SOURCE_ID           NUMBER        NOT NULL,
    TRANSACTION_AMOUNT  NUMBER(15,2)  DEFAULT 0 NOT NULL,
    PAYMENT_AMOUNT      NUMBER(15,2)  DEFAULT 0 NOT NULL,
    LATE_FEE_AMOUNT     NUMBER(10,2)  DEFAULT 0 NOT NULL,
    LATE_PAYMENT_AMOUNT NUMBER(15,2)  DEFAULT 0 NOT NULL,
    TXN_COUNT           NUMBER(1)     DEFAULT 0 NOT NULL,
    PAYMENT_COUNT       NUMBER(1)     DEFAULT 0 NOT NULL,
    LATE_PAYMENT_COUNT  NUMBER(1)     DEFAULT 0 NOT NULL,
    CONSTRAINT CK_FACT_EVENT_TYPE CHECK (EVENT_TYPE IN ('DEPOSIT','WITHDRAWAL','TRANSFER','LOAN_PAYMENT')),
    CONSTRAINT CK_FACT_KIND CHECK (
         (EVENT_TYPE = 'LOAN_PAYMENT' AND PAYMENT_COUNT = 1 AND TXN_COUNT = 0)
      OR (EVENT_TYPE <> 'LOAN_PAYMENT' AND TXN_COUNT = 1 AND PAYMENT_COUNT = 0)),
    CONSTRAINT CK_FACT_LATE CHECK (LATE_PAYMENT_COUNT IN (0, 1)),
    CONSTRAINT FK_FACT_TIME     FOREIGN KEY (EVENT_DATE)   REFERENCES DIM_TIME(DATE_VALUE),
    CONSTRAINT FK_FACT_BRANCH   FOREIGN KEY (BRANCH_KEY)   REFERENCES DIM_BRANCH(BRANCH_KEY),
    CONSTRAINT FK_FACT_ACCOUNT  FOREIGN KEY (ACCOUNT_KEY)  REFERENCES DIM_ACCOUNT(ACCOUNT_KEY),
    CONSTRAINT FK_FACT_CUSTOMER FOREIGN KEY (CUSTOMER_KEY) REFERENCES DIM_CUSTOMER(CUSTOMER_KEY)]';

  run_ddl(
    'CREATE TABLE FACT_BANK_ACTIVITY (' || v_cols ||
    ', CONSTRAINT PK_FACT_BANK_ACTIVITY PRIMARY KEY (EVENT_DATE, BRANCH_KEY, EVENT_TYPE, SOURCE_ID) USING INDEX LOCAL) ' ||
    q'[PARTITION BY RANGE (EVENT_DATE) INTERVAL (NUMTOYMINTERVAL(3, 'MONTH'))
       SUBPARTITION BY HASH (BRANCH_KEY) SUBPARTITIONS 4
       (PARTITION P_BEFORE_2025 VALUES LESS THAN (DATE '2025-01-01'))]',
    'CREATE TABLE FACT_BANK_ACTIVITY (' || v_cols ||
    ', CONSTRAINT PK_FACT_BANK_ACTIVITY PRIMARY KEY (EVENT_TYPE, SOURCE_ID))');

  SELECT COUNT(*) INTO v_is_part FROM USER_TABLES
  WHERE TABLE_NAME = 'FACT_BANK_ACTIVITY' AND PARTITIONED = 'YES';
  v_part := (v_is_part = 1);
  DBMS_OUTPUT.PUT_LINE('FACT_BANK_ACTIVITY partitioned: ' || CASE WHEN v_part THEN 'YES' ELSE 'NO (edition fallback)' END);

  -- Indexes on the foreign keys: bitmap (enables star transformation) where the edition allows it.
  FOR i IN (SELECT 'ACCOUNT'  AS n, 'ACCOUNT_KEY'  AS c FROM DUAL UNION ALL
            SELECT 'CUSTOMER', 'CUSTOMER_KEY' FROM DUAL UNION ALL
            SELECT 'BRANCH',   'BRANCH_KEY'   FROM DUAL) LOOP
    run_ddl('CREATE BITMAP INDEX BIX_FACT_' || i.n || ' ON FACT_BANK_ACTIVITY (' || i.c || ')' ||
              CASE WHEN v_part THEN ' LOCAL' ELSE '' END,
            'CREATE INDEX IX_FACT_' || i.n || ' ON FACT_BANK_ACTIVITY (' || i.c || ')');
  END LOOP;
  -- The date FK is the partition key on Enterprise; without partitions it needs its own index.
  IF NOT v_part THEN
    EXECUTE IMMEDIATE 'CREATE INDEX IX_FACT_EVENT_DATE ON FACT_BANK_ACTIVITY (EVENT_DATE)';
  END IF;
END;
/

COMMENT ON TABLE  FACT_BANK_ACTIVITY IS 'Grain: one transaction or one loan payment. Account = sender account; customer = primary holder (transactions) or loan owner (payments).';
COMMENT ON COLUMN FACT_BANK_ACTIVITY.SOURCE_ID IS 'Degenerate dimension: TRANSACTION_ID or PAYMENT_ID in the OLTP schema';
COMMENT ON COLUMN FACT_BANK_ACTIVITY.LATE_PAYMENT_AMOUNT IS 'Installment amount of payments made after the cut-off date';

SELECT TABLE_NAME, PARTITIONED FROM USER_TABLES
WHERE TABLE_NAME LIKE 'DIM\_%' ESCAPE '\' OR TABLE_NAME LIKE 'FACT\_%' ESCAPE '\' OR TABLE_NAME LIKE 'REF\_%' ESCAPE '\'
ORDER BY TABLE_NAME;
