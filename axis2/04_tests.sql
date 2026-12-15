-- =====================================================================
-- Axis 2 - Step 4: tests. Run as HOMEWORKU with Run Script (F5).
-- Every test prints OK / EXPECTED ERROR, so the output can go in the report.
-- =====================================================================
SET SERVEROUTPUT ON
SET LINESIZE 200
SET LONG 4000
SET LONGCHUNKSIZE 4000
COLUMN RECORD_ID FORMAT A10
COLUMN TABLE_NAME FORMAT A20

-- ---------------------------------------------------------------------
-- Q1: updating or deleting a transaction must fail.
-- ---------------------------------------------------------------------
BEGIN
  UPDATE BANK_TRANSACTION SET AMOUNT = 1 WHERE TRANSACTION_ID = 1;
  DBMS_OUTPUT.PUT_LINE('Q1 update: NOT BLOCKED (wrong)');
EXCEPTION WHEN OTHERS THEN
  DBMS_OUTPUT.PUT_LINE('Q1 update -> EXPECTED ERROR: ' || SQLERRM);
END;
/
BEGIN
  DELETE FROM BANK_TRANSACTION WHERE TRANSACTION_ID = 1;
  DBMS_OUTPUT.PUT_LINE('Q1 delete: NOT BLOCKED (wrong)');
EXCEPTION WHEN OTHERS THEN
  DBMS_OUTPUT.PUT_LINE('Q1 delete -> EXPECTED ERROR: ' || SQLERRM);
END;
/

-- ---------------------------------------------------------------------
-- Q3: transactions move money and check the balance.
-- ---------------------------------------------------------------------
SELECT ACCOUNT_ID, BALANCE FROM ACCOUNT WHERE ACCOUNT_ID IN (1001, 1002, 1004) ORDER BY ACCOUNT_ID;

BEGIN
  P_MAKE_TRANSACTION('DEPOSIT',    1000, 1001, NULL, 'Test deposit');          -- 1001: 5000 -> 6000
  P_MAKE_TRANSACTION('WITHDRAWAL',  500, 1001, NULL, 'Test withdrawal');       -- 1001: 6000 -> 5500
  P_MAKE_TRANSACTION('TRANSFER',   2000, 1001, 1002, 'Test internal transfer');-- 1001 -> 3500, 1002 -> 2000
  P_MAKE_TRANSACTION('TRANSFER',    300, 1001, NULL, 'Test external transfer', 1); -- 1001 -> 3200
  COMMIT;
  DBMS_OUTPUT.PUT_LINE('Q3 deposit / withdrawal / transfers -> OK');
END;
/
SELECT ACCOUNT_ID, BALANCE FROM ACCOUNT WHERE ACCOUNT_ID IN (1001, 1002, 1004) ORDER BY ACCOUNT_ID;
-- Expected: 1001 = 3200, 1002 = 2000, 1004 = 100

BEGIN
  P_MAKE_TRANSACTION('WITHDRAWAL', 500, 1004, NULL, 'More than the balance');
  DBMS_OUTPUT.PUT_LINE('Q3 overdraft: NOT BLOCKED (wrong)');
EXCEPTION WHEN OTHERS THEN
  DBMS_OUTPUT.PUT_LINE('Q3 overdraft -> EXPECTED ERROR: ' || SQLERRM);
END;
/
BEGIN
  P_MAKE_TRANSACTION('TRANSFER', 50, 1004, 1004, 'Same account');
  DBMS_OUTPUT.PUT_LINE('Q3 self transfer: NOT BLOCKED (wrong)');
EXCEPTION WHEN OTHERS THEN
  DBMS_OUTPUT.PUT_LINE('Q3 self transfer -> EXPECTED ERROR: ' || SQLERRM);
END;
/

-- ---------------------------------------------------------------------
-- Q4: loan payments. Loan 2 = 3000, owned by customer 5 (account 1002).
-- ---------------------------------------------------------------------
BEGIN
  P_PAY_LOAN(2, 1002, 1000);                                 -- remaining 2000, balance 2000 -> 1000
  P_PAY_LOAN(2, 1002, 500, 25, DATE '2026-01-01');           -- late: remaining 1500, balance 1000 -> 475
  COMMIT;
  DBMS_OUTPUT.PUT_LINE('Q4 two payments -> OK');
END;
/
SELECT PAYMENT_ID, LOAN_ID, CUSTOMER_ID, ACCOUNT_ID, PAYMENT_AMOUNT, LATE_FEE,
       REMAINING_BALANCE, PAYMENT_STATUS
FROM LOAN_PAYMENT WHERE LOAN_ID = 2 ORDER BY PAYMENT_ID;
SELECT ACCOUNT_ID, BALANCE FROM ACCOUNT WHERE ACCOUNT_ID = 1002;
-- Expected: remaining 2000 then 1500 (status PAID then LATE); balance 475

BEGIN
  P_PAY_LOAN(2, 1002, 1000);                                 -- only 475 in the account
  DBMS_OUTPUT.PUT_LINE('Q4 payment without money: NOT BLOCKED (wrong)');
EXCEPTION WHEN OTHERS THEN
  DBMS_OUTPUT.PUT_LINE('Q4 payment without money -> EXPECTED ERROR: ' || SQLERRM);
END;
/
BEGIN
  P_PAY_LOAN(2, 1002, 9999);                                 -- more than the remaining 1500
  DBMS_OUTPUT.PUT_LINE('Q4 overpayment: NOT BLOCKED (wrong)');
EXCEPTION WHEN OTHERS THEN
  DBMS_OUTPUT.PUT_LINE('Q4 overpayment -> EXPECTED ERROR: ' || SQLERRM);
END;
/
BEGIN
  P_PAY_LOAN(2, 1001, 100);                                  -- 1001 is not customer 5's account
  DBMS_OUTPUT.PUT_LINE('Q4 foreign account: NOT BLOCKED (wrong)');
EXCEPTION WHEN OTHERS THEN
  DBMS_OUTPUT.PUT_LINE('Q4 foreign account -> EXPECTED ERROR: ' || SQLERRM);
END;
/

-- ---------------------------------------------------------------------
-- Q2: deleting accounts.
-- ---------------------------------------------------------------------
BEGIN
  DELETE FROM ACCOUNT WHERE ACCOUNT_ID = 1001;               -- balance 3200
  DBMS_OUTPUT.PUT_LINE('Q2 positive balance: NOT BLOCKED (wrong)');
EXCEPTION WHEN OTHERS THEN
  DBMS_OUTPUT.PUT_LINE('Q2 positive balance -> EXPECTED ERROR: ' || SQLERRM);
END;
/
BEGIN
  -- Empty account 1002 first, so only the unpaid loan can block it.
  P_MAKE_TRANSACTION('WITHDRAWAL', 475, 1002, NULL, 'Empty the account');
  DELETE FROM ACCOUNT WHERE ACCOUNT_ID = 1002;               -- owner still owes 1500
  DBMS_OUTPUT.PUT_LINE('Q2 unpaid loan: NOT BLOCKED (wrong)');
EXCEPTION WHEN OTHERS THEN
  DBMS_OUTPUT.PUT_LINE('Q2 unpaid loan -> EXPECTED ERROR: ' || SQLERRM);
  ROLLBACK;                                                   -- undo the withdrawal too
END;
/
BEGIN
  -- 1003: zero balance and no loans. The ownership link is removed first,
  -- because CUSTOMER_ACCOUNT has a foreign key to ACCOUNT.
  DELETE FROM CUSTOMER_ACCOUNT WHERE ACCOUNT_ID = 1003;
  DELETE FROM ACCOUNT WHERE ACCOUNT_ID = 1003;
  COMMIT;
  DBMS_OUTPUT.PUT_LINE('Q2 empty account without loans -> OK, deleted');
END;
/

-- ---------------------------------------------------------------------
-- Q5: one manual change on account 1001, then look at the log.
-- ---------------------------------------------------------------------
UPDATE ACCOUNT SET ACCOUNT_TYPE = 'PREMIUM' WHERE ACCOUNT_ID = 1001;
COMMIT;

SELECT TABLE_NAME, OPERATION, COUNT(*) AS CHANGES
FROM AUDIT_LOG
GROUP BY TABLE_NAME, OPERATION
ORDER BY TABLE_NAME, OPERATION;

-- The deleted account 1003 keeps its old values in the log.
SELECT OPERATION, RECORD_ID, OLD_VALUES
FROM AUDIT_LOG
WHERE TABLE_NAME = 'ACCOUNT' AND RECORD_ID = '1003';

-- ---------------------------------------------------------------------
-- Q6: all changes of account 1001, newest first.
-- ---------------------------------------------------------------------
COLUMN CHANGED_AT  FORMAT A23
COLUMN DB_USER     FORMAT A10
COLUMN OLD_BALANCE FORMAT A11
COLUMN NEW_BALANCE FORMAT A11
COLUMN OLD_VALUES  FORMAT A60 WORD_WRAPPED
COLUMN NEW_VALUES  FORMAT A60 WORD_WRAPPED

SELECT AUDIT_ID,
       OPERATION,
       TO_CHAR(CHANGED_AT, 'YYYY-MM-DD HH24:MI:SS.FF3') AS CHANGED_AT,
       DB_USER,
       REGEXP_SUBSTR(OLD_VALUES, '"BALANCE":([^,}]*)', 1, 1, NULL, 1) AS OLD_BALANCE,
       REGEXP_SUBSTR(NEW_VALUES, '"BALANCE":([^,}]*)', 1, 1, NULL, 1) AS NEW_BALANCE,
       OLD_VALUES,
       NEW_VALUES
FROM AUDIT_LOG
WHERE TABLE_NAME = 'ACCOUNT'
  AND RECORD_ID = '1001'
ORDER BY CHANGED_AT DESC, AUDIT_ID DESC;
