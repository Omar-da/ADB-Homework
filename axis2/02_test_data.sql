-- Axis 2 - step 2: run as HOMEWORKU, BEFORE 03_plsql.sql.
-- Extra synthetic rows used by the axis 2 tests (all values are fictional).
-- They are inserted before the triggers exist, so balances are taken as given.

-- Customers 4..6
INSERT INTO CUSTOMER VALUES (4, 'Hadi',  'Fares',  DATE '1990-06-01', 'Demo address 4', '000-2004', 'hadi.demo@example.invalid');
INSERT INTO CUSTOMER VALUES (5, 'Nour',  'Karim',  DATE '1985-11-15', 'Demo address 5', '000-2005', 'nour.demo@example.invalid');
INSERT INTO CUSTOMER VALUES (6, 'Yara',  'Mansour',DATE '1999-03-22', 'Demo address 6', '000-2006', 'yara.demo@example.invalid');

-- 1001: the account required by question 6 (customer 4, no loans)
-- 1002: zero balance, but its owner (customer 5) has an unpaid loan
-- 1003: zero balance and its owner (customer 6) has no loans -> may be deleted
-- 1004: small balance, used to show "insufficient balance"
INSERT INTO ACCOUNT VALUES (1001, 'DEMO-ACC-1001', 'CHECKING', 5000, DATE '2026-01-20', 1);
INSERT INTO ACCOUNT VALUES (1002, 'DEMO-ACC-1002', 'SAVINGS',     0, DATE '2026-02-01', 2);
INSERT INTO ACCOUNT VALUES (1003, 'DEMO-ACC-1003', 'CHECKING',    0, DATE '2026-03-05', 2);
INSERT INTO ACCOUNT VALUES (1004, 'DEMO-ACC-1004', 'CHECKING',   100, DATE '2026-03-10', 1);

INSERT INTO CUSTOMER_ACCOUNT VALUES (4, 1001, 100);
INSERT INTO CUSTOMER_ACCOUNT VALUES (5, 1002, 100);
INSERT INTO CUSTOMER_ACCOUNT VALUES (6, 1003, 100);
INSERT INTO CUSTOMER_ACCOUNT VALUES (4, 1004, 100);

-- Loan 2: approved, 3000, nothing paid yet (customer 5)
INSERT INTO LOAN VALUES (2, 3000, 5.000, 12, DATE '2026-02-10', 'APPROVED', 5);
COMMIT;
