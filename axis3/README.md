# Axis 3: multidimensional databases (data warehouse)

## Run order (HOMEWORKU unless stated)

| # | File | Account | Covers |
|---|------|---------|--------|
| 1 | `01_grants.sql` | SYSTEM | CREATE VIEW, CREATE MATERIALIZED VIEW, QUERY REWRITE |
| 2 | `02_dw_schema.sql` | HOMEWORKU | Q1, Q2, Q4: dimensions, partitioned fact table, indexes |
| 3 | `03_sample_data.sql` | HOMEWORKU | realistic OLTP data (needs axis 2 triggers) |
| 4 | `04_etl.sql` | HOMEWORKU | `PKG_DW_ETL`, initial load, reconciliation |
| 5 | `05_materialized_view.sql` | HOMEWORKU | Q5 |
| 6 | `06_queries.sql` | HOMEWORKU | Q6, Q7 |
| 7 | `07_incremental_refresh_test.sql` | HOMEWORKU | proof of fast refresh, space, partitions |
| 8 | `08_weka_export.sql` | HOMEWORKU | Q8 (`loan_default.arff`) |

`00_drop_axis3.sql` removes only axis 3 objects for a clean re-run. `star_schema.svg/png` is the Q2 diagram.
Take the `expdp` backup (axis 1, item 8) after this axis so it includes the warehouse objects.

## Q1. Chosen model: star schema

One fact table, four denormalized dimensions. Reasons:

- Every requested analysis (Q1 of the assignment, Q5, Q6, Q7) slices the same two kinds of numbers, transaction volume and late fees, by time, branch region, customer age group and account type. All of them are one join deep from the fact table.
- A snowflake would normalize REGION > CITY > BRANCH and AGE_GROUP into separate tables. That adds joins to every query and saves almost no space, since dimensions are tiny compared with the fact table.
- A fact constellation (two fact tables, one for transactions and one for loan payments) is cleaner in theory but forces the Q5 materialized view to combine two fact tables of different grain. Instead there is one fact table at the grain "one posted financial event", with an `EVENT_TYPE` degenerate dimension. Measures that do not apply to an event are `0`, never `NULL`, so every `SUM` is correct and every count can be summed. A constraint (`CK_FACT_KIND`) enforces that each row is exactly one transaction or one payment.

## Q2. Schema (see `star_schema.svg`)

Fact `FACT_BANK_ACTIVITY` (grain: one transaction or one loan payment):

- Dimension keys: `EVENT_DATE`, `BRANCH_KEY`, `ACCOUNT_KEY`, `CUSTOMER_KEY`
- Degenerate: `EVENT_TYPE` (DEPOSIT, WITHDRAWAL, TRANSFER, LOAN_PAYMENT), `SOURCE_ID` (the OLTP id)
- Measures: `TRANSACTION_AMOUNT`, `PAYMENT_AMOUNT`, `LATE_FEE_AMOUNT`, `LATE_PAYMENT_AMOUNT` (installments paid late), `TXN_COUNT`, `PAYMENT_COUNT`, `LATE_PAYMENT_COUNT`

| Dimension | Hierarchies |
|-----------|-------------|
| `DIM_TIME` | Year > Quarter > Month > Day; Year > Week > Day |
| `DIM_BRANCH` | Region > City > Branch |
| `DIM_ACCOUNT` | Account type > Account |
| `DIM_CUSTOMER` | Age group > Customer; Income level > Customer |

Attribution rules: the account of an event is the **sender account** (for a DEPOSIT it is the credited account, as defined in axis 2); its branch is the account's branch; the customer is the account's **primary holder** (largest `OWNERSHIP_SHARE`, then lowest id) for transactions, and the loan owner for loan payments. Joint accounts therefore count once, for the main holder. The alternative (a bridge table weighted by `OWNERSHIP_SHARE`) is more exact but makes every query and the materialized view heavier.

## Q3. Why surrogate keys, and why some OLTP tables are merged

**Surrogate keys** (`BRANCH_KEY`, `ACCOUNT_KEY`, `CUSTOMER_KEY`, sequence-generated integers):

- They isolate the warehouse from OLTP key changes, reuse or merges of source systems.
- They are small (`NUMBER(10)`), so the fact table and its indexes stay narrow and joins are fast.
- They allow history (slowly changing dimension type 2: a new row per change) without touching the fact table. This project uses type 1 (overwrite) to stay simple.
- The business key is kept (`BRANCH_ID`, ...) with a unique constraint and is what the ETL matches on.
- `DIM_TIME` is the one exception: the date itself is the key because it never changes and it is also the partition key of the fact table.

**Merging (denormalizing) OLTP tables:**

- `BRANCH` + `REF_BRANCH_GEO` become `DIM_BRANCH` (city, region in the same row).
- `CUSTOMER` + `CARD` + income data become `DIM_CUSTOMER` (age group, income level, credit-card flag computed once by the ETL instead of at query time).
- `ACCOUNT` + `CUSTOMER_ACCOUNT` become `DIM_ACCOUNT` (type, joint flag). The many-to-many link disappears from the fact table.
- `BANK_TRANSACTION` and `LOAN_PAYMENT` are merged into one fact table.

Result: analytic queries are star joins with no OLTP-style many-to-many paths, and nothing is computed over the live OLTP tables.

## Q4. DDL and partitioning

The DDL is in `02_dw_schema.sql` (`DIM_TIME`, `DIM_ACCOUNT`, and also `DIM_BRANCH`, `DIM_CUSTOMER` and the fact table, which the later questions need).

**Partitioning of the fact table:** composite **INTERVAL-HASH**.

- Level 1: `RANGE (EVENT_DATE) INTERVAL (NUMTOYMINTERVAL(3,'MONTH'))`, one partition per calendar quarter, created automatically by the first row of a new quarter, no maintenance job. Almost every query filters by year or quarter, so the optimizer reads only the needed partitions (partition pruning), and old quarters can be dropped or archived as a unit.
- Level 2: `HASH (BRANCH_KEY)` with 4 subpartitions: even spread inside a quarter, parallel scans, and partition-wise joins on the branch.
- Indexes: the primary key and bitmap indexes on the foreign keys are all `LOCAL`, so they are partitioned the same way and maintenance of one partition does not invalidate the rest.

**Can the partitioning be composite?** Yes. Oracle supports range-hash, range-list, interval-hash and others; the table above is a working example. A local unique index must contain all partitioning columns, which is why the primary key is `(EVENT_DATE, BRANCH_KEY, EVENT_TYPE, SOURCE_ID)`.

**Edition note:** Partitioning and bitmap indexes are Enterprise Edition features. The repo targets Oracle XE 11g, where they raise `ORA-00439`. The script detects that and creates the same table without partitions (primary key `(EVENT_TYPE, SOURCE_ID)`) and ordinary B-tree indexes, so every later script and result is identical. For the report, show the partitioned DDL and state that the XE run used the fallback.

## Q5. Materialized view

`MV_ACTIVITY_YQ_REGION` joins the fact table with `DIM_TIME` and `DIM_BRANCH` and keeps totals of transactions and late fees per year, quarter, region (and city). `REFRESH FAST ON COMMIT` needs materialized view logs on all three tables (`WITH ROWID, SEQUENCE ... INCLUDING NEW VALUES`) and `COUNT(*)` plus `COUNT(col)` next to each `SUM`. After the ETL commits, only the changed rows are applied; `07_incremental_refresh_test.sql` proves it with before/after totals and no manual refresh. City is included so the same MV serves Q6; summing over city gives the exact Q5 grain.

## Q6 and Q7

`06_queries.sql`.

- Q6 uses `GROUP BY ROLLUP (region, city, quarter)`; `GROUPING()` labels each row (DETAIL, CITY SUBTOTAL, REGION SUBTOTAL, GRAND TOTAL). A second query computes the same from the base tables to show the MV agrees.
- Q7 uses `RANK() OVER (PARTITION BY region, quarter ORDER BY total DESC)` for the rank inside the region, `SUM() OVER (PARTITION BY branch, year ORDER BY quarter)` for the running total since 1 January, and `LAG()` for the previous quarter (Q1 is compared with Q4 of 2025). A branch x quarter spine makes quarters without activity appear with total 0, so rank, running total and growth never skip a quarter. Growth percent is `NULL` when the previous quarter is 0.

## Q8. Weka

1. Run `08_weka_export.sql`; open `loan_default.arff` in Weka Explorer (Preprocess > Open file).
2. Class = `DEFAULT_LOAN` (last attribute). Predictors: `AGE_GROUP`, `ACCOUNT_TYPE`, `HAS_CREDIT_CARD`, `INCOME_LEVEL`.
3. Classify tab: `trees > J48` and `bayes > NaiveBayes`, test option "Cross-validation, 10 folds". Report accuracy, the confusion matrix and the J48 tree (which attributes it splits on first). Check the class balance printed by the script and compare accuracy with the majority-class baseline (`rules > ZeroR`).
4. Optional: Select attributes > InfoGainAttributeEval to rank the predictors.

## Assumptions to state in the report

- The OLTP schema has no region/city per branch and no income per customer. `REF_BRANCH_GEO` and `REF_CUSTOMER_INCOME` supply them; both hold **synthetic** values, as does all sample data. The late-payment probability in the generator depends on income, age and credit card on purpose, so Weka has a pattern to find.
- A payment is "late" when `PAYMENT_DATE > ACCOUNT_CUT_OFF_DATE` or its status is `LATE`. Axis 2 stores a late final payment as `CLOSED`, so the status alone would miss it.
- `AGE_GROUP` is computed at load time (type 1). A historical age group per event would need a type 2 customer dimension.
- A transfer counts once in `TRANSACTION_AMOUNT` (sender side).
- The 100 MB quota of HOMEWORKU covers OLTP, audit log, warehouse, indexes and MV logs; `07_incremental_refresh_test.sql` prints the space used.
