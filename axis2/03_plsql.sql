-- =====================================================================
-- Axis 2 - Active databases and PL/SQL
-- Step 3: run as HOMEWORKU with Run Script (F5), after 02_test_data.sql.
-- Written for Oracle 11g (tested on 11.2.0.4 EE): 11g has no JSON functions, so the audit JSON
-- is built by hand (AUDIT_PKG.JV).
-- =====================================================================

-- Sequences for new rows created through the procedures below.
CREATE SEQUENCE SEQ_TRANSACTION  START WITH 100;
CREATE SEQUENCE SEQ_LOAN_PAYMENT START WITH 100;
CREATE SEQUENCE SEQ_AUDIT_LOG    START WITH 1;

-- Helper: how much of a loan is still unpaid (loan amount - all payments).
CREATE OR REPLACE FUNCTION F_LOAN_REMAINING (p_loan_id IN NUMBER)
RETURN NUMBER
IS
  v_amount LOAN.LOAN_AMOUNT%TYPE;
  v_paid   NUMBER;
BEGIN
  SELECT LOAN_AMOUNT INTO v_amount FROM LOAN WHERE LOAN_ID = p_loan_id;

  SELECT NVL(SUM(PAYMENT_AMOUNT), 0) INTO v_paid
  FROM LOAN_PAYMENT
  WHERE LOAN_ID = p_loan_id;

  RETURN v_amount - v_paid;
END;
/

-- =====================================================================
-- Q1. A financial transaction can never be updated or deleted.
-- =====================================================================
CREATE OR REPLACE TRIGGER TRG_TX_NO_CHANGE
BEFORE UPDATE OR DELETE ON BANK_TRANSACTION
FOR EACH ROW
BEGIN
  RAISE_APPLICATION_ERROR(-20001,
    'Transaction ' || :OLD.TRANSACTION_ID ||
    ' cannot be changed or deleted (accounting integrity). ' ||
    'Record a new reversing transaction instead.');
END;
/

-- =====================================================================
-- Q2. An account cannot be deleted while it still has a positive balance
--     or while any of its owners still has an unpaid approved loan.
-- =====================================================================
CREATE OR REPLACE TRIGGER TRG_ACCOUNT_NO_DELETE
BEFORE DELETE ON ACCOUNT
FOR EACH ROW
DECLARE
  v_unpaid_loans NUMBER;
BEGIN
  IF :OLD.BALANCE > 0 THEN
    RAISE_APPLICATION_ERROR(-20002,
      'Account ' || :OLD.ACCOUNT_ID || ' cannot be deleted: its balance is still ' ||
      :OLD.BALANCE || '.');
  END IF;

  SELECT COUNT(*) INTO v_unpaid_loans
  FROM LOAN L
  WHERE L.APPROVAL_STATUS = 'APPROVED'
    AND L.CUSTOMER_ID IN (SELECT CA.CUSTOMER_ID
                          FROM CUSTOMER_ACCOUNT CA
                          WHERE CA.ACCOUNT_ID = :OLD.ACCOUNT_ID)
    AND F_LOAN_REMAINING(L.LOAN_ID) > 0;

  IF v_unpaid_loans > 0 THEN
    RAISE_APPLICATION_ERROR(-20003,
      'Account ' || :OLD.ACCOUNT_ID || ' cannot be deleted: its owner still has ' ||
      v_unpaid_loans || ' unpaid loan(s).');
  END IF;
END;
/

-- =====================================================================
-- Q3. Every new transaction checks the balance and moves the money.
--   DEPOSIT    : SENDER_ACCOUNT_ID is the account that receives the cash.
--   WITHDRAWAL : SENDER_ACCOUNT_ID loses AMOUNT (balance must be enough).
--   TRANSFER   : SENDER loses AMOUNT; RECEIVER_ACCOUNT_ID gains it
--                (internal). With no receiver but an ECUSTOMER_ID it is an
--                external transfer: only the sender is debited.
-- =====================================================================
CREATE OR REPLACE TRIGGER TRG_TX_APPLY
BEFORE INSERT ON BANK_TRANSACTION
FOR EACH ROW
DECLARE
  v_sender_balance ACCOUNT.BALANCE%TYPE;
  v_dummy          ACCOUNT.BALANCE%TYPE;
BEGIN
  -- Lock the sender row so two transactions cannot spend the same money.
  BEGIN
    SELECT BALANCE INTO v_sender_balance
    FROM ACCOUNT
    WHERE ACCOUNT_ID = :NEW.SENDER_ACCOUNT_ID
    FOR UPDATE;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      RAISE_APPLICATION_ERROR(-20010, 'Account ' || :NEW.SENDER_ACCOUNT_ID || ' does not exist.');
  END;

  IF :NEW.TRANSACTION_TYPE = 'DEPOSIT' THEN
    IF :NEW.RECEIVER_ACCOUNT_ID IS NOT NULL THEN
      RAISE_APPLICATION_ERROR(-20011, 'A deposit uses SENDER_ACCOUNT_ID only; leave RECEIVER_ACCOUNT_ID empty.');
    END IF;
    UPDATE ACCOUNT SET BALANCE = BALANCE + :NEW.AMOUNT
    WHERE ACCOUNT_ID = :NEW.SENDER_ACCOUNT_ID;

  ELSE  -- WITHDRAWAL or TRANSFER: money leaves the sender
    IF v_sender_balance < :NEW.AMOUNT THEN
      RAISE_APPLICATION_ERROR(-20012,
        'Insufficient balance in account ' || :NEW.SENDER_ACCOUNT_ID ||
        ': balance ' || v_sender_balance || ', requested ' || :NEW.AMOUNT || '.');
    END IF;

    IF :NEW.TRANSACTION_TYPE = 'WITHDRAWAL' AND :NEW.RECEIVER_ACCOUNT_ID IS NOT NULL THEN
      RAISE_APPLICATION_ERROR(-20013, 'A withdrawal has no receiver account.');
    END IF;

    IF :NEW.TRANSACTION_TYPE = 'TRANSFER' THEN
      IF :NEW.RECEIVER_ACCOUNT_ID IS NULL AND :NEW.ECUSTOMER_ID IS NULL THEN
        RAISE_APPLICATION_ERROR(-20014, 'A transfer needs a receiver account or an external customer.');
      END IF;
      IF :NEW.RECEIVER_ACCOUNT_ID = :NEW.SENDER_ACCOUNT_ID THEN
        RAISE_APPLICATION_ERROR(-20015, 'Sender and receiver must be different accounts.');
      END IF;

      IF :NEW.RECEIVER_ACCOUNT_ID IS NOT NULL THEN   -- internal transfer
        BEGIN
          SELECT BALANCE INTO v_dummy FROM ACCOUNT
          WHERE ACCOUNT_ID = :NEW.RECEIVER_ACCOUNT_ID FOR UPDATE;
        EXCEPTION
          WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20010, 'Account ' || :NEW.RECEIVER_ACCOUNT_ID || ' does not exist.');
        END;
        UPDATE ACCOUNT SET BALANCE = BALANCE + :NEW.AMOUNT
        WHERE ACCOUNT_ID = :NEW.RECEIVER_ACCOUNT_ID;
      END IF;
    END IF;

    UPDATE ACCOUNT SET BALANCE = BALANCE - :NEW.AMOUNT
    WHERE ACCOUNT_ID = :NEW.SENDER_ACCOUNT_ID;
  END IF;
END;
/

-- Convenience procedure: performs a transaction in one call.
-- The trigger above does the checking, so this only inserts the row.
CREATE OR REPLACE PROCEDURE P_MAKE_TRANSACTION (
  p_type        IN VARCHAR2,
  p_amount      IN NUMBER,
  p_sender      IN NUMBER,
  p_receiver    IN NUMBER   DEFAULT NULL,
  p_description IN VARCHAR2 DEFAULT NULL,
  p_ecustomer   IN NUMBER   DEFAULT NULL,
  p_card        IN NUMBER   DEFAULT NULL,
  p_employee    IN NUMBER   DEFAULT NULL
) IS
BEGIN
  INSERT INTO BANK_TRANSACTION (TRANSACTION_ID, TRANSACTION_DATE, TRANSACTION_TYPE, AMOUNT,
                                DESCRIPTION, SENDER_ACCOUNT_ID, RECEIVER_ACCOUNT_ID,
                                ECUSTOMER_ID, CARD_ID, EMPLOYEE_ID)
  VALUES (SEQ_TRANSACTION.NEXTVAL, SYSDATE, UPPER(p_type), p_amount,
          p_description, p_sender, p_receiver, p_ecustomer, p_card, p_employee);
END;
/

-- =====================================================================
-- Q4. A new loan payment computes the remaining balance automatically and
--     takes the installment (plus any late fee) from the customer's account.
-- Note: this row trigger reads LOAN_PAYMENT (through F_LOAN_REMAINING).
-- Oracle allows that for a single-row INSERT ... VALUES, which is how
-- payments are recorded (P_PAY_LOAN). A multi-row INSERT ... SELECT into
-- LOAN_PAYMENT would raise ORA-04091 (mutating table).
-- =====================================================================
CREATE OR REPLACE TRIGGER TRG_LOAN_PAYMENT_APPLY
BEFORE INSERT ON LOAN_PAYMENT
FOR EACH ROW
DECLARE
  v_loan      LOAN%ROWTYPE;
  v_remaining NUMBER;
  v_owner     NUMBER;
  v_balance   ACCOUNT.BALANCE%TYPE;
  v_total     NUMBER;
BEGIN
  BEGIN
    SELECT * INTO v_loan FROM LOAN WHERE LOAN_ID = :NEW.LOAN_ID;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      RAISE_APPLICATION_ERROR(-20020, 'Loan ' || :NEW.LOAN_ID || ' does not exist.');
  END;

  IF v_loan.APPROVAL_STATUS <> 'APPROVED' THEN
    RAISE_APPLICATION_ERROR(-20021, 'Loan ' || :NEW.LOAN_ID || ' is not approved.');
  END IF;

  -- The payment belongs to the loan's customer.
  IF :NEW.CUSTOMER_ID IS NULL THEN
    :NEW.CUSTOMER_ID := v_loan.CUSTOMER_ID;
  ELSIF :NEW.CUSTOMER_ID <> v_loan.CUSTOMER_ID THEN
    RAISE_APPLICATION_ERROR(-20022, 'Customer ' || :NEW.CUSTOMER_ID || ' is not the owner of loan ' || :NEW.LOAN_ID || '.');
  END IF;

  -- The money must come from an account the customer owns.
  SELECT COUNT(*) INTO v_owner
  FROM CUSTOMER_ACCOUNT
  WHERE CUSTOMER_ID = :NEW.CUSTOMER_ID AND ACCOUNT_ID = :NEW.ACCOUNT_ID;
  IF v_owner = 0 THEN
    RAISE_APPLICATION_ERROR(-20023, 'Account ' || :NEW.ACCOUNT_ID || ' does not belong to customer ' || :NEW.CUSTOMER_ID || '.');
  END IF;

  -- Remaining balance is computed here; any value the caller sent is ignored.
  v_remaining := F_LOAN_REMAINING(:NEW.LOAN_ID);
  IF v_remaining <= 0 THEN
    RAISE_APPLICATION_ERROR(-20024, 'Loan ' || :NEW.LOAN_ID || ' is already fully paid.');
  END IF;
  IF :NEW.PAYMENT_AMOUNT > v_remaining THEN
    RAISE_APPLICATION_ERROR(-20025, 'Payment ' || :NEW.PAYMENT_AMOUNT ||
      ' is larger than the remaining balance ' || v_remaining || '.');
  END IF;
  :NEW.REMAINING_BALANCE := v_remaining - :NEW.PAYMENT_AMOUNT;

  -- Deduct installment + late fee from the account.
  v_total := :NEW.PAYMENT_AMOUNT + NVL(:NEW.LATE_FEE, 0);
  SELECT BALANCE INTO v_balance FROM ACCOUNT
  WHERE ACCOUNT_ID = :NEW.ACCOUNT_ID FOR UPDATE;
  IF v_balance < v_total THEN
    RAISE_APPLICATION_ERROR(-20026, 'Insufficient balance in account ' || :NEW.ACCOUNT_ID ||
      ': balance ' || v_balance || ', installment + late fee ' || v_total || '.');
  END IF;
  UPDATE ACCOUNT SET BALANCE = BALANCE - v_total WHERE ACCOUNT_ID = :NEW.ACCOUNT_ID;

  :NEW.PAYMENT_DATE := NVL(:NEW.PAYMENT_DATE, SYSDATE);
  :NEW.PAYMENT_STATUS :=
    CASE
      WHEN :NEW.REMAINING_BALANCE = 0 THEN 'CLOSED'
      WHEN :NEW.ACCOUNT_CUT_OFF_DATE IS NOT NULL
           AND :NEW.PAYMENT_DATE > :NEW.ACCOUNT_CUT_OFF_DATE THEN 'LATE'
      ELSE 'PAID'
    END;
END;
/

-- Convenience procedure: records one loan payment.
CREATE OR REPLACE PROCEDURE P_PAY_LOAN (
  p_loan_id     IN NUMBER,
  p_account_id  IN NUMBER,
  p_amount      IN NUMBER,
  p_late_fee    IN NUMBER DEFAULT NULL,
  p_cut_off     IN DATE   DEFAULT NULL
) IS
BEGIN
  INSERT INTO LOAN_PAYMENT (PAYMENT_ID, LOAN_ID, CUSTOMER_ID, ACCOUNT_ID, PAYMENT_DATE,
                            PAYMENT_AMOUNT, REMAINING_BALANCE, PAYMENT_STATUS,
                            LATE_FEE, ACCOUNT_CUT_OFF_DATE)
  VALUES (SEQ_LOAN_PAYMENT.NEXTVAL, p_loan_id, NULL, p_account_id, SYSDATE,
          p_amount, 0, 'PENDING', p_late_fee, p_cut_off);
  -- CUSTOMER_ID, REMAINING_BALANCE and PAYMENT_STATUS are filled by the trigger.
END;
/

-- =====================================================================
-- Q5. Audit log for all tables and all operations.
-- OLD_VALUES / NEW_VALUES hold the row as a JSON object.
-- DB_USER / OS_USER / CLIENT_HOST identify who executed the change.
-- =====================================================================
CREATE TABLE AUDIT_LOG (
  AUDIT_ID     NUMBER        CONSTRAINT PK_AUDIT_LOG PRIMARY KEY,
  TABLE_NAME   VARCHAR2(30)  NOT NULL,
  OPERATION    VARCHAR2(6)   NOT NULL
               CONSTRAINT CK_AUDIT_OPERATION CHECK (OPERATION IN ('INSERT','UPDATE','DELETE')),
  RECORD_ID    VARCHAR2(100) NOT NULL,   -- primary key of the changed row
  OLD_VALUES   CLOB,                     -- JSON, NULL for INSERT
  NEW_VALUES   CLOB,                     -- JSON, NULL for DELETE
  CHANGED_AT   TIMESTAMP     DEFAULT SYSTIMESTAMP NOT NULL,
  DB_USER      VARCHAR2(30)  NOT NULL,
  OS_USER      VARCHAR2(100),
  CLIENT_HOST  VARCHAR2(100)
);
CREATE INDEX IX_AUDIT_TABLE_RECORD ON AUDIT_LOG (TABLE_NAME, RECORD_ID, CHANGED_AT);

CREATE OR REPLACE PACKAGE AUDIT_PKG IS
  -- JV = "JSON value": turns one column value into JSON text.
  FUNCTION JV (p_value IN VARCHAR2) RETURN VARCHAR2;
  FUNCTION JV (p_value IN NUMBER)   RETURN VARCHAR2;
  FUNCTION JV (p_value IN DATE)     RETURN VARCHAR2;

  PROCEDURE LOG_CHANGE (p_table     IN VARCHAR2,
                        p_operation IN VARCHAR2,
                        p_record_id IN VARCHAR2,
                        p_old       IN CLOB,
                        p_new       IN CLOB);

  -- Writes and compiles an audit trigger (TRG_AUD_<table>) for any table.
  PROCEDURE CREATE_AUDIT_TRIGGER (p_table IN VARCHAR2);
END AUDIT_PKG;
/

CREATE OR REPLACE PACKAGE BODY AUDIT_PKG IS

  FUNCTION JV (p_value IN VARCHAR2) RETURN VARCHAR2 IS
  BEGIN
    IF p_value IS NULL THEN
      RETURN 'null';
    END IF;
    RETURN '"' ||
      REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(p_value,
        '\', '\\'), '"', '\"'), CHR(10), '\n'), CHR(13), '\r'), CHR(9), '\t')
      || '"';
  END;

  FUNCTION JV (p_value IN NUMBER) RETURN VARCHAR2 IS
    v_text VARCHAR2(60);
  BEGIN
    IF p_value IS NULL THEN
      RETURN 'null';
    END IF;
    v_text := TO_CHAR(p_value, 'TM9', 'NLS_NUMERIC_CHARACTERS=''.,''');
    -- Oracle prints 0.5 as ".5", which is not valid JSON.
    IF SUBSTR(v_text, 1, 1) = '.' THEN
      v_text := '0' || v_text;
    ELSIF SUBSTR(v_text, 1, 2) = '-.' THEN
      v_text := '-0' || SUBSTR(v_text, 2);
    END IF;
    RETURN v_text;
  END;

  FUNCTION JV (p_value IN DATE) RETURN VARCHAR2 IS
  BEGIN
    IF p_value IS NULL THEN
      RETURN 'null';
    END IF;
    RETURN '"' || TO_CHAR(p_value, 'YYYY-MM-DD"T"HH24:MI:SS') || '"';
  END;

  PROCEDURE LOG_CHANGE (p_table     IN VARCHAR2,
                        p_operation IN VARCHAR2,
                        p_record_id IN VARCHAR2,
                        p_old       IN CLOB,
                        p_new       IN CLOB) IS
  BEGIN
    -- Not an autonomous transaction on purpose: if the change is rolled
    -- back, its audit row is rolled back with it.
    INSERT INTO AUDIT_LOG (AUDIT_ID, TABLE_NAME, OPERATION, RECORD_ID,
                           OLD_VALUES, NEW_VALUES, CHANGED_AT,
                           DB_USER, OS_USER, CLIENT_HOST)
    VALUES (SEQ_AUDIT_LOG.NEXTVAL, p_table, p_operation, p_record_id,
            p_old, p_new, SYSTIMESTAMP,
            USER, SYS_CONTEXT('USERENV', 'OS_USER'), SYS_CONTEXT('USERENV', 'HOST'));
  END;

  PROCEDURE CREATE_AUDIT_TRIGGER (p_table IN VARCHAR2) IS
    v_table  VARCHAR2(30) := UPPER(p_table);
    v_old    VARCHAR2(32767);
    v_new    VARCHAR2(32767);
    v_pk_old VARCHAR2(4000);
    v_pk_new VARCHAR2(4000);
    v_sql    VARCHAR2(32767);
    v_value  VARCHAR2(200);
  BEGIN
    -- JSON text for every column, e.g. '"BALANCE":' || AUDIT_PKG.JV(:OLD.BALANCE)
    FOR c IN (SELECT COLUMN_NAME, DATA_TYPE
              FROM USER_TAB_COLUMNS
              WHERE TABLE_NAME = v_table
              ORDER BY COLUMN_ID) LOOP
      IF c.DATA_TYPE IN ('NUMBER', 'FLOAT', 'DATE', 'VARCHAR2', 'CHAR') THEN
        v_value := 'AUDIT_PKG.JV(:X.' || c.COLUMN_NAME || ')';
      ELSE
        v_value := 'AUDIT_PKG.JV(TO_CHAR(:X.' || c.COLUMN_NAME || '))';
      END IF;
      IF v_old IS NOT NULL THEN
        v_old := v_old || ' || '','' || ';
      END IF;
      v_old := v_old || '''"' || c.COLUMN_NAME || '":'' || ' || v_value;
    END LOOP;

    IF v_old IS NULL THEN
      RAISE_APPLICATION_ERROR(-20030, 'Table ' || v_table || ' not found.');
    END IF;
    v_new := REPLACE(v_old, ':X.', ':NEW.');
    v_old := REPLACE(v_old, ':X.', ':OLD.');

    -- Primary key value(s); a composite key becomes "1,1001".
    FOR k IN (SELECT CC.COLUMN_NAME
              FROM USER_CONSTRAINTS C
              JOIN USER_CONS_COLUMNS CC ON CC.CONSTRAINT_NAME = C.CONSTRAINT_NAME
              WHERE C.TABLE_NAME = v_table AND C.CONSTRAINT_TYPE = 'P'
              ORDER BY CC.POSITION) LOOP
      IF v_pk_old IS NOT NULL THEN
        v_pk_old := v_pk_old || ' || '','' || ';
        v_pk_new := v_pk_new || ' || '','' || ';
      END IF;
      v_pk_old := v_pk_old || 'TO_CHAR(:OLD.' || k.COLUMN_NAME || ')';
      v_pk_new := v_pk_new || 'TO_CHAR(:NEW.' || k.COLUMN_NAME || ')';
    END LOOP;
    IF v_pk_old IS NULL THEN
      v_pk_old := '''?''';
      v_pk_new := '''?''';
    END IF;

    v_sql :=
      'CREATE OR REPLACE TRIGGER TRG_AUD_' || v_table || CHR(10) ||
      'AFTER INSERT OR UPDATE OR DELETE ON ' || v_table || CHR(10) ||
      'FOR EACH ROW' || CHR(10) ||
      'BEGIN' || CHR(10) ||
      '  IF INSERTING THEN' || CHR(10) ||
      '    AUDIT_PKG.LOG_CHANGE(''' || v_table || ''', ''INSERT'', ' || v_pk_new ||
             ', NULL, ''{'' || ' || v_new || ' || ''}'');' || CHR(10) ||
      '  ELSIF UPDATING THEN' || CHR(10) ||
      '    AUDIT_PKG.LOG_CHANGE(''' || v_table || ''', ''UPDATE'', ' || v_pk_new ||
             ', ''{'' || ' || v_old || ' || ''}'', ''{'' || ' || v_new || ' || ''}'');' || CHR(10) ||
      '  ELSE' || CHR(10) ||
      '    AUDIT_PKG.LOG_CHANGE(''' || v_table || ''', ''DELETE'', ' || v_pk_old ||
             ', ''{'' || ' || v_old || ' || ''}'', NULL);' || CHR(10) ||
      '  END IF;' || CHR(10) ||
      'END;';
    EXECUTE IMMEDIATE v_sql;
  END;

END AUDIT_PKG;
/

-- Hand-written audit trigger for ACCOUNT: the worked example the
-- assignment asks for. CREATE_AUDIT_TRIGGER builds the same kind of trigger.
CREATE OR REPLACE TRIGGER TRG_AUD_ACCOUNT
AFTER INSERT OR UPDATE OR DELETE ON ACCOUNT
FOR EACH ROW
DECLARE
  v_old CLOB;
  v_new CLOB;
BEGIN
  IF NOT INSERTING THEN      -- UPDATE or DELETE: keep the old values
    v_old := '{'
      || '"ACCOUNT_ID":'     || AUDIT_PKG.JV(:OLD.ACCOUNT_ID)     || ','
      || '"ACCOUNT_NUMBER":' || AUDIT_PKG.JV(:OLD.ACCOUNT_NUMBER) || ','
      || '"ACCOUNT_TYPE":'   || AUDIT_PKG.JV(:OLD.ACCOUNT_TYPE)   || ','
      || '"BALANCE":'        || AUDIT_PKG.JV(:OLD.BALANCE)        || ','
      || '"OPENING_DATE":'   || AUDIT_PKG.JV(:OLD.OPENING_DATE)   || ','
      || '"BRANCH_ID":'      || AUDIT_PKG.JV(:OLD.BRANCH_ID)
      || '}';
  END IF;

  IF NOT DELETING THEN       -- INSERT or UPDATE: keep the new values
    v_new := '{'
      || '"ACCOUNT_ID":'     || AUDIT_PKG.JV(:NEW.ACCOUNT_ID)     || ','
      || '"ACCOUNT_NUMBER":' || AUDIT_PKG.JV(:NEW.ACCOUNT_NUMBER) || ','
      || '"ACCOUNT_TYPE":'   || AUDIT_PKG.JV(:NEW.ACCOUNT_TYPE)   || ','
      || '"BALANCE":'        || AUDIT_PKG.JV(:NEW.BALANCE)        || ','
      || '"OPENING_DATE":'   || AUDIT_PKG.JV(:NEW.OPENING_DATE)   || ','
      || '"BRANCH_ID":'      || AUDIT_PKG.JV(:NEW.BRANCH_ID)
      || '}';
  END IF;

  AUDIT_PKG.LOG_CHANGE(
    'ACCOUNT',
    CASE WHEN INSERTING THEN 'INSERT' WHEN UPDATING THEN 'UPDATE' ELSE 'DELETE' END,
    TO_CHAR(NVL(:NEW.ACCOUNT_ID, :OLD.ACCOUNT_ID)),
    v_old,
    v_new);
END;
/

-- Same audit trigger for every other table of the schema.
BEGIN
  FOR t IN (SELECT TABLE_NAME FROM USER_TABLES
            WHERE TABLE_NAME NOT IN ('AUDIT_LOG', 'ACCOUNT')
            ORDER BY TABLE_NAME) LOOP
    AUDIT_PKG.CREATE_AUDIT_TRIGGER(t.TABLE_NAME);
  END LOOP;
END;
/

-- Everything should be VALID; any row with INVALID points to a problem.
COLUMN OBJECT_NAME FORMAT A30
SELECT OBJECT_TYPE, OBJECT_NAME, STATUS
FROM USER_OBJECTS
WHERE OBJECT_TYPE IN ('TRIGGER', 'PROCEDURE', 'FUNCTION', 'PACKAGE', 'PACKAGE BODY', 'SEQUENCE')
ORDER BY OBJECT_TYPE, OBJECT_NAME;
