-- =====================================================================
-- Axis 3 - step 3: realistic synthetic OLTP data. Run as HOMEWORKU (F5) AFTER
-- axis 2 (03_plsql.sql) and 02_dw_schema.sql. All values are fictional.
-- Everything goes through the axis 2 triggers, so balances, remaining loan
-- balances, payment status and the audit log are produced by the real rules.
-- Volume: 10 new branches, 400 customers/accounts, ~240 loans, ~4,000
-- transactions, ~1,300 loan payments (dates 2025-01 .. 2026-12-15).
-- Deterministic: DBMS_RANDOM is seeded, so reruns on an empty schema give the same data.
-- =====================================================================
SET SERVEROUTPUT ON
SET TIMING ON

-- Geography (REF_BRANCH_GEO): the OLTP BRANCH table has no city/region.
INSERT INTO BRANCH VALUES (3,  'BR-003', 'Demo street 3',  '000-1003');
INSERT INTO BRANCH VALUES (4,  'BR-004', 'Demo street 4',  '000-1004');
INSERT INTO BRANCH VALUES (5,  'BR-005', 'Demo street 5',  '000-1005');
INSERT INTO BRANCH VALUES (6,  'BR-006', 'Demo street 6',  '000-1006');
INSERT INTO BRANCH VALUES (7,  'BR-007', 'Demo street 7',  '000-1007');
INSERT INTO BRANCH VALUES (8,  'BR-008', 'Demo street 8',  '000-1008');
INSERT INTO BRANCH VALUES (9,  'BR-009', 'Demo street 9',  '000-1009');
INSERT INTO BRANCH VALUES (10, 'BR-010', 'Demo street 10', '000-1010');
INSERT INTO BRANCH VALUES (11, 'BR-011', 'Demo street 11', '000-1011');
INSERT INTO BRANCH VALUES (12, 'BR-012', 'Demo street 12', '000-1012');

INSERT INTO REF_BRANCH_GEO VALUES (1,  'Damascus',  'Southern');
INSERT INTO REF_BRANCH_GEO VALUES (2,  'Aleppo',    'Northern');
INSERT INTO REF_BRANCH_GEO VALUES (3,  'Damascus',  'Southern');
INSERT INTO REF_BRANCH_GEO VALUES (4,  'Daraa',     'Southern');
INSERT INTO REF_BRANCH_GEO VALUES (5,  'Aleppo',    'Northern');
INSERT INTO REF_BRANCH_GEO VALUES (6,  'Idlib',     'Northern');
INSERT INTO REF_BRANCH_GEO VALUES (7,  'Homs',      'Central');
INSERT INTO REF_BRANCH_GEO VALUES (8,  'Hama',      'Central');
INSERT INTO REF_BRANCH_GEO VALUES (9,  'Latakia',   'Coastal');
INSERT INTO REF_BRANCH_GEO VALUES (10, 'Tartus',    'Coastal');
INSERT INTO REF_BRANCH_GEO VALUES (11, 'Raqqa',     'Eastern');
INSERT INTO REF_BRANCH_GEO VALUES (12, 'Hasakah',   'Eastern');
COMMIT;

DECLARE
  TYPE t_str IS VARRAY(12) OF VARCHAR2(30);
  v_first t_str := t_str('Ahmad','Lina','Omar','Maya','Khaled','Rima','Yazan','Dana','Tarek','Salma','Bilal','Hana');
  v_last  t_str := t_str('Haddad','Nasser','Saleh','Khoury','Mansour','Darwish','Karam','Issa','Farah','Yousef','Aziz','Barakat');

  c_first_cust CONSTANT NUMBER := 101;
  c_last_cust  CONSTANT NUMBER := 500;
  c_acc_base   CONSTANT NUMBER := 2000;      -- account id = 2000 + customer index
  c_end_date   CONSTANT DATE   := DATE '2026-12-15';

  v_exists   NUMBER;
  v_acc      NUMBER;
  v_cust     NUMBER;
  v_branch   NUMBER;
  v_dob      DATE;
  v_age_g    VARCHAR2(10);
  v_income   VARCHAR2(10);
  v_type     VARCHAR2(30);
  v_credit   BOOLEAN;
  v_open     DATE;
  v_p_late   NUMBER;
  v_risky    BOOLEAN;
  v_loan_id  NUMBER := 1000;
  v_loans    NUMBER := 0;
  v_age      NUMBER;
  v_cc       NUMBER;
  v_roll1    NUMBER;
  v_roll2    NUMBER;
  v_total    NUMBER;
  v_txns     NUMBER := 0;
  v_card_id  NUMBER := 1000;

  FUNCTION rnd (p_lo IN NUMBER, p_hi IN NUMBER) RETURN NUMBER IS
  BEGIN
    RETURN TRUNC(DBMS_RANDOM.VALUE(p_lo, p_hi + 1));
  END;

  FUNCTION pick (p_t IN t_str) RETURN VARCHAR2 IS
  BEGIN
    RETURN p_t(rnd(1, p_t.COUNT));
  END;

  FUNCTION balance_of (p_acc IN NUMBER) RETURN NUMBER IS
    v NUMBER;
  BEGIN
    SELECT BALANCE INTO v FROM ACCOUNT WHERE ACCOUNT_ID = p_acc;
    RETURN v;
  END;

  PROCEDURE add_tx (p_type IN VARCHAR2, p_amount IN NUMBER, p_sender IN NUMBER,
                    p_receiver IN NUMBER, p_ecust IN NUMBER, p_date IN DATE, p_desc IN VARCHAR2) IS
  BEGIN
    INSERT INTO BANK_TRANSACTION (TRANSACTION_ID, TRANSACTION_DATE, TRANSACTION_TYPE, AMOUNT, DESCRIPTION,
                                  SENDER_ACCOUNT_ID, RECEIVER_ACCOUNT_ID, ECUSTOMER_ID, CARD_ID, EMPLOYEE_ID)
    VALUES (SEQ_TRANSACTION.NEXTVAL, p_date, p_type, p_amount, p_desc,
            p_sender, p_receiver, p_ecust, NULL, NULL);
    v_txns := v_txns + 1;
  END;
BEGIN
  SELECT COUNT(*) INTO v_exists FROM CUSTOMER WHERE CUSTOMER_ID BETWEEN c_first_cust AND c_last_cust;
  IF v_exists > 0 THEN
    RAISE_APPLICATION_ERROR(-20100, 'Sample data already loaded (customers 101..500 exist).');
  END IF;

  DBMS_RANDOM.SEED(2026);

  -- ---- customers, accounts, ownership, cards, income ---------------------------------
  FOR i IN c_first_cust .. c_last_cust LOOP
    v_cust   := i;
    v_acc    := c_acc_base + (i - c_first_cust + 1);
    v_dob    := DATE '1955-01-01' + rnd(0, 18000);                        -- ages ~ 20 .. 71
    v_branch := rnd(1, 12);
    v_open   := DATE '2024-06-01' + rnd(0, 270);                          -- all before 2025-03-01
    v_credit := DBMS_RANDOM.VALUE < 0.40;
    v_roll1  := DBMS_RANDOM.VALUE;
    v_roll2  := DBMS_RANDOM.VALUE;
    v_income := CASE WHEN v_roll1 < 0.35 THEN 'LOW' WHEN v_roll1 < 0.80 THEN 'MEDIUM' ELSE 'HIGH' END;      -- 35/45/20 %
    v_type   := CASE WHEN v_roll2 < 0.50 THEN 'CHECKING' WHEN v_roll2 < 0.85 THEN 'SAVINGS' ELSE 'PREMIUM' END; -- 50/35/15 %

    DECLARE
      v_fn VARCHAR2(30) := pick(v_first);
      v_ln VARCHAR2(30) := pick(v_last);
    BEGIN
      INSERT INTO CUSTOMER VALUES (v_cust, v_fn, v_ln, v_dob,
                                   'Demo address ' || v_cust, '000-' || (3000 + v_cust),
                                   'cust' || v_cust || '@example.invalid');
    END;
    INSERT INTO ACCOUNT VALUES (v_acc, 'DEMO-ACC-' || v_acc, v_type,
                                ROUND(DBMS_RANDOM.VALUE(1000, 15000), 2), v_open, v_branch);
    INSERT INTO CUSTOMER_ACCOUNT VALUES (v_cust, v_acc, 100);
    INSERT INTO REF_CUSTOMER_INCOME VALUES (v_cust, v_income);

    IF v_credit THEN
      v_card_id := v_card_id + 1;
      INSERT INTO CARD VALUES (v_card_id, '5000' || LPAD(v_card_id, 12, '0'), 'CREDIT',
                               DATE '2029-12-31', NULL, v_open, 'ACTIVE', v_acc, v_cust);
    ELSIF DBMS_RANDOM.VALUE < 0.5 THEN
      v_card_id := v_card_id + 1;
      INSERT INTO CARD VALUES (v_card_id, '5000' || LPAD(v_card_id, 12, '0'), 'DEBIT',
                               DATE '2029-12-31', NULL, v_open, 'ACTIVE', v_acc, v_cust);
    END IF;

    -- every 20th customer also co-owns the previous customer's account (40 % / 60 %)
    IF MOD(i - c_first_cust + 1, 20) = 0 THEN
      UPDATE CUSTOMER_ACCOUNT SET OWNERSHIP_SHARE = 60 WHERE ACCOUNT_ID = v_acc - 1;
      INSERT INTO CUSTOMER_ACCOUNT VALUES (v_cust, v_acc - 1, 40);
    END IF;
  END LOOP;
  COMMIT;

  -- ---- ordinary transactions (about 10 per account) -----------------------------------
  FOR a IN 1 .. (c_last_cust - c_first_cust + 1) LOOP
    v_acc := c_acc_base + a;
    FOR k IN 1 .. 10 LOOP
      DECLARE
        v_roll NUMBER := DBMS_RANDOM.VALUE;
        v_date DATE   := DATE '2025-03-01' + rnd(0, TRUNC(c_end_date - DATE '2025-03-01'));
        v_bal  NUMBER := balance_of(v_acc);
        v_amt  NUMBER;
        v_rcv  NUMBER;
      BEGIN
        IF v_roll < 0.40 OR v_bal < 100 THEN
          add_tx('DEPOSIT', ROUND(DBMS_RANDOM.VALUE(100, 3000), 2), v_acc, NULL, NULL, v_date, 'Cash deposit');
        ELSIF v_roll < 0.75 THEN
          v_amt := ROUND(v_bal * DBMS_RANDOM.VALUE(0.02, 0.25), 2);
          add_tx('WITHDRAWAL', v_amt, v_acc, NULL, NULL, v_date, 'Cash withdrawal');
        ELSIF v_roll < 0.95 THEN
          v_amt := ROUND(v_bal * DBMS_RANDOM.VALUE(0.02, 0.20), 2);
          v_rcv := c_acc_base + rnd(1, c_last_cust - c_first_cust + 1);
          IF v_rcv = v_acc THEN v_rcv := v_acc + 1; END IF;
          IF v_rcv > c_acc_base + (c_last_cust - c_first_cust + 1) THEN v_rcv := c_acc_base + 1; END IF;
          add_tx('TRANSFER', v_amt, v_acc, v_rcv, NULL, v_date, 'Internal transfer');
        ELSE
          v_amt := ROUND(v_bal * DBMS_RANDOM.VALUE(0.02, 0.15), 2);
          add_tx('TRANSFER', v_amt, v_acc, NULL, 1, v_date, 'External transfer');
        END IF;
      END;
    END LOOP;
  END LOOP;
  COMMIT;

  -- ---- loans and monthly payments -------------------------------------------------------
  -- Late-payment propensity depends on income, age and credit card (the pattern Weka should find).
  FOR i IN c_first_cust .. c_last_cust LOOP
    IF DBMS_RANDOM.VALUE < 0.60 THEN
      v_cust := i;
      v_acc  := c_acc_base + (i - c_first_cust + 1);
      SELECT FLOOR(MONTHS_BETWEEN(DATE '2026-06-01', DATE_OF_BIRTH) / 12) INTO v_age
      FROM CUSTOMER WHERE CUSTOMER_ID = v_cust;
      SELECT INCOME_LEVEL INTO v_income FROM REF_CUSTOMER_INCOME WHERE CUSTOMER_ID = v_cust;
      SELECT COUNT(*) INTO v_cc FROM CARD WHERE CUSTOMER_ID = v_cust AND CARD_TYPE = 'CREDIT';
      v_p_late := CASE v_income WHEN 'LOW' THEN 0.45 WHEN 'MEDIUM' THEN 0.20 ELSE 0.07 END
                  + CASE WHEN v_age <= 25 THEN 0.15 ELSE 0 END
                  + CASE WHEN v_cc = 0 THEN 0.08 ELSE 0 END;
      v_risky := DBMS_RANDOM.VALUE < v_p_late;

      v_loan_id := v_loan_id + 1;
      v_loans   := v_loans + 1;
      DECLARE
        v_amount NUMBER := rnd(20, 200) * 100;                                -- 2,000 .. 20,000
        v_app    DATE   := DATE '2025-03-01' + rnd(0, 425);                   -- up to 2026-04-30
        v_status VARCHAR2(20) := CASE WHEN DBMS_RANDOM.VALUE < 0.10 THEN 'REJECTED' ELSE 'APPROVED' END;
        v_inst   NUMBER := ROUND(v_amount / 6, 2);
        v_first_due DATE;
        v_cut    DATE;
        v_paid   DATE;
        v_pay    NUMBER;
        v_fee    NUMBER;
        v_late   BOOLEAN;
        v_need   NUMBER;
      BEGIN
        INSERT INTO LOAN VALUES (v_loan_id, v_amount, ROUND(DBMS_RANDOM.VALUE(3, 9), 3), 6, v_app, v_status, v_cust);
        IF v_status = 'APPROVED' THEN
          v_first_due := ADD_MONTHS(TRUNC(v_app, 'MM'), 1) + 4;               -- the 5th of the next month
          FOR n IN 1 .. 6 LOOP
            v_cut  := ADD_MONTHS(v_first_due, n - 1);
            v_late := DBMS_RANDOM.VALUE < CASE WHEN v_risky THEN 0.60 ELSE 0.03 END;
            v_paid := CASE WHEN v_late THEN v_cut + rnd(2, 20) ELSE v_cut - rnd(0, 4) END;
            v_pay  := CASE WHEN n < 6 THEN v_inst ELSE v_amount - 5 * v_inst END;
            v_fee  := CASE WHEN v_late THEN ROUND(v_pay * 0.02, 2) ELSE NULL END;
            -- customer tops the account up if the balance cannot cover installment + fee
            v_need := v_pay + NVL(v_fee, 0);
            IF balance_of(v_acc) < v_need THEN
              add_tx('DEPOSIT', CEIL(v_need - balance_of(v_acc)) + rnd(50, 300), v_acc, NULL, NULL,
                     v_paid - 1, 'Top-up before loan payment');
            END IF;
            INSERT INTO LOAN_PAYMENT (PAYMENT_ID, LOAN_ID, CUSTOMER_ID, ACCOUNT_ID, PAYMENT_DATE,
                                      PAYMENT_AMOUNT, REMAINING_BALANCE, PAYMENT_STATUS,
                                      LATE_FEE, ACCOUNT_CUT_OFF_DATE)
            VALUES (SEQ_LOAN_PAYMENT.NEXTVAL, v_loan_id, v_cust, v_acc, v_paid,
                    v_pay, 0, 'PENDING', v_fee, v_cut);
          END LOOP;
        END IF;
      END;
    END IF;
  END LOOP;
  COMMIT;

  SELECT COUNT(*) INTO v_total FROM LOAN_PAYMENT;
  DBMS_OUTPUT.PUT_LINE('Loans created: ' || v_loans || ', loan payments in table: ' || v_total ||
                       ', transactions inserted by this script: ' || v_txns);
END;
/

SELECT 'BRANCH' AS T, COUNT(*) AS N FROM BRANCH UNION ALL
SELECT 'CUSTOMER', COUNT(*) FROM CUSTOMER UNION ALL
SELECT 'ACCOUNT', COUNT(*) FROM ACCOUNT UNION ALL
SELECT 'LOAN', COUNT(*) FROM LOAN UNION ALL
SELECT 'LOAN_PAYMENT', COUNT(*) FROM LOAN_PAYMENT UNION ALL
SELECT 'BANK_TRANSACTION', COUNT(*) FROM BANK_TRANSACTION UNION ALL
SELECT 'AUDIT_LOG', COUNT(*) FROM AUDIT_LOG;
