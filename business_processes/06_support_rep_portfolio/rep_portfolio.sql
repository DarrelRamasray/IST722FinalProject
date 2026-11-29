-- =====================================================================
-- rep_portfolio.sql · Business process: SUPPORT REP PORTFOLIO
-- IST 722 Data Warehouse, Fall 2026 · Team DIM Data · Owner: Melanie Thomas
-- Built 2026-11-25 (Milestone 3, final presentation).
--
-- Depends on: music_sales.sql STEP 2-4 (RAW.CHINOOK.CUSTOMER, EMPLOYEE,
--   INVOICE), the shared dbt models dim_customer, dim_employee and
--   dim_date, and dim_invoice from 01_music_sales. This process adds NO
--   new source files, so STEPS 1-5 are inherited rather than repeated.
-- Simulated data: none. Every row comes from the Chinook extract.
-- Star: fact_rep_portfolio (one row per support rep per month, 3 reps
--   across 60 months of invoice history) with dim_employee and dim_date
--   (both conformed and shared: Music Sales and Track Catalog reuse
--   them).
-- Verified: RAW inherited 52/52 PASS · dbt 1 model + 9 tests
--   · star 16/16 PASS · Total Revenue $2,328.60, which is the same
--   figure as FACT_SALE in music_sales.sql. The two fact tables are
--   built from different grains and never joined, so that agreement is
--   evidence the conformed dimensions resolve the same way in both.
--
-- How to read this file: run each STEP in the tool named in its header.
-- SQL blocks are plain code; CLI, YAML, DAX and Python go inside /* */.
-- It is a record of the build, not one script to run top to bottom.
-- =====================================================================


-- =====================================================================
-- STEP 1 · Extract <tables> to CSV
-- Run in: nothing. No extraction for this process.
--
-- Support Rep Portfolio is an aggregation of invoice history that is
-- already in the warehouse. The three source tables it needs (CUSTOMER,
-- EMPLOYEE, INVOICE) were extracted in music_sales.sql STEP 1.
-- Re-extracting them here would create a second copy of the same data
-- and break the single-version rule.
-- =====================================================================


-- =====================================================================
-- STEP 2 · Create the RAW tables
-- Run in: nothing. No new RAW tables for this process.
--
-- RAW.CHINOOK.CUSTOMER, EMPLOYEE and INVOICE were created in
-- music_sales.sql STEP 2 and are reused unchanged.
-- =====================================================================


-- =====================================================================
-- STEP 3 · Upload the CSV files to the stage
-- Run in: nothing. Inherited from music_sales.sql STEP 3.
-- =====================================================================


-- =====================================================================
-- STEP 4 · Load the staged files (COPY INTO)
-- Run in: nothing. Inherited from music_sales.sql STEP 4.
-- =====================================================================


-- =====================================================================
-- STEP 5 · Verify the RAW tables (inherited, 52 checks)
-- Run in: Snowsight (role SYSADMIN) · music_sales.sql STEP 5
--
-- The 52 RAW checks in music_sales.sql cover every table this process
-- reads. The ones that matter most here are check 6 (INVOICE row count
-- = 412), check 20 (sum of INVOICE.TOTAL = $2,328.60), check 38
-- (every INVOICE.CUSTOMERID resolves to a customer) and check 39 (every
-- CUSTOMER.SUPPORTREPID resolves to an employee). The last two are what
-- guarantee no invoice is dropped by the inner joins in STEP 6B, which
-- is why this fact table's revenue total equals the source total
-- exactly. No additional RAW checks are needed.
-- =====================================================================


-- =====================================================================
-- STEP 6 · dbt models and tests
-- Run in: dbt platform Studio IDE (project chinook_dw,
--   repo DarrelRamasray/IST722FinalProject, branch melanie720-patch)
-- Development credentials: role ACCOUNTADMIN, warehouse TRANSFORMING,
--   database ANALYTICS, schema dbt_mthomas. +schema: chinook puts every
--   table in ANALYTICS.DBT_MTHOMAS_CHINOOK.
-- Models added by this process: 1 (fact_rep_portfolio).
-- Models reused: dim_customer, dim_employee, dim_date (shared),
--   dim_invoice (01_music_sales).
-- Run: dbt build --select fact_rep_portfolio
-- =====================================================================

-- ---- 6A · Check the dimensions this model reads (Snowsight) ---
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE TRANSFORMING;
USE SCHEMA ANALYTICS.DBT_MTHOMAS_CHINOOK;

SELECT COUNT(*) AS dim_customer_rows FROM DIM_CUSTOMER;  -- expect 59
SELECT COUNT(*) AS dim_employee_rows FROM DIM_EMPLOYEE;  -- expect 8
SELECT COUNT(*) AS dim_invoice_rows  FROM DIM_INVOICE;   -- expect 412

-- Three of the eight employees are support reps. Every customer is
-- assigned to one of them, which is why no invoice is lost below.
SELECT COUNT(DISTINCT SUPPORTREPID) AS support_reps,
       COUNT(*) - COUNT(SUPPORTREPID) AS customers_with_no_rep
  FROM DIM_CUSTOMER;                                     -- expect 3, 0

-- ---- 6B · models/chinook/06_rep_portfolio/fact_rep_portfolio.sql ---
-- One row per support rep per month.
--
-- Materialization: incremental merge, same reasoning as Track Catalog.
-- The grain keys are the merge keys, so a rerun for a month already
-- loaded overwrites it rather than inserting a duplicate set.
--
-- This model differs from fact_track_catalog in two ways, both of them
-- deliberate:
--
--   1. full_refresh is NOT disabled. Track Catalog captures state the
--      source overwrites, so a full rebuild would destroy history that
--      cannot be regenerated. This table is derived from invoice
--      transactions that persist, so a rebuild reproduces it exactly
--      and the flag is left available. It was needed once already:
--      an early version emitted monthdatekey as a DATE, and converting
--      the column to NUMBER required dropping the table, because a
--      merge can insert and update rows but cannot change the type of
--      a column that already exists.
--
--   2. The incremental filter reprocesses a two-month window rather
--      than only new months. Invoices keep arriving in the current
--      month and the prior month may not be final, so freezing a month
--      the first time it is seen would lock in an incomplete figure.
--      The merge overwrites those two months and leaves older closed
--      months untouched.

{{ config(
    materialized = 'incremental',
    unique_key = ['monthdatekey', 'employeeid'],
    incremental_strategy = 'merge'
) }}

select
    c.supportrepid  as employeeid,
    e.employeekey   as employeekey,
    to_number(to_char(date_trunc('month', i.invoicedate), 'YYYYMMDD'))
                    as monthdatekey,

    -- Semi-additive. Adds across reps within one month, never across
    -- months: a rep with 15 active customers in each of 12 months has
    -- 15 customers, not 180. The BI layer handles this; see STEP 8.
    count(distinct c.customerid) as activecustomercount,

    count(i.invoiceid)           as invoicecount,
    sum(i.total)                 as revenue

from {{ ref('dim_customer') }} as c

-- Inner joins lose no rows: every customer has a support rep and every
-- invoice has a customer, both verified in music_sales.sql STEP 5
-- (checks 38 and 39). This is what makes the revenue total tie exactly
-- to the source.
inner join {{ ref('dim_employee') }} as e
    on c.supportrepid = e.employeeid

inner join {{ ref('dim_invoice') }} as i
    on i.customerid = c.customerid

{% if is_incremental() %}
-- Two-month lookback, measured from the newest month already loaded.
where i.invoicedate >= dateadd(
        month,
        -2,
        (select to_date(to_char(max(monthdatekey)), 'YYYYMMDD') from {{ this }})
    )
{% endif %}

group by
    c.supportrepid,
    e.employeekey,
    to_number(to_char(date_trunc('month', i.invoicedate), 'YYYYMMDD'))

-- ---- 6C · models/chinook/06_rep_portfolio/_rep_portfolio__models.yml ---
-- 9 tests. Also committed as its own file in the repo.
/* _rep_portfolio__models.yml

version: 2

models:
  - name: fact_rep_portfolio
    description: "Periodic snapshot; one row per support rep per month. Each row is unique by employeeid and monthdatekey."
    columns:
      - name: employeeid
        description: "Primary key of the source system table; used for drill-through"
        data_tests:
          - not_null
      - name: employeekey
        description: "Dimension FK for dim_employee"
        data_tests:
          - not_null
          - relationships:
              arguments:
                to: ref('dim_employee')
                field: employeekey
      - name: monthdatekey
        description: "Dimension FK for dim_date; first day of the month"
        data_tests:
          - not_null
          - relationships:
              arguments:
                to: ref('dim_date')
                field: datekey
      - name: activecustomercount
        description: "Count of rep's customers who made a purchase that month; Semi-additive: can be added across reps in one month, but not across months."
        data_tests:
          - not_null
      - name: invoicecount
        description: "Count of rep's invoices for the month; Additive"
        data_tests:
          - not_null
      - name: revenue
        description: "Total revenue rep generated for the month; Additive"
        data_tests:
          - not_null
    data_tests:
      - unique:
          description: monthdatekey and employeeid must be a unique combination
          column_name: "(monthdatekey || '-' || employeeid)"
*/


-- =====================================================================
-- STEP 7 · Verify the star schema (16 checks)
-- Run in: Snowsight (role ACCOUNTADMIN, warehouse TRANSFORMING)
-- Row counts, grain, totals, orphan keys, semi-additivity and types.
-- Checks 1, 2 and 13 tie this table back to the source totals verified
-- in music_sales.sql STEP 5. Result: 16/16 PASS.
-- =====================================================================
USE ROLE ACCOUNTADMIN;
SHOW TABLES LIKE 'FACT_REP_PORTFOLIO' IN ACCOUNT;  -- expect ANALYTICS.DBT_MTHOMAS_CHINOOK
USE WAREHOUSE TRANSFORMING;
USE SCHEMA ANALYTICS.DBT_MTHOMAS_CHINOOK;

WITH checks AS (
    -- The headline tie-out. This table aggregates the same invoices
    -- that FACT_SALE holds at line grain, by a completely different
    -- path, and arrives at the same total.
    SELECT 1 AS n, 'SUM(REVENUE) matches the source invoice total' AS check_name,
           2328.60 AS expected,
           (SELECT SUM(REVENUE)
              FROM FACT_REP_PORTFOLIO) AS actual

    UNION ALL SELECT 2, 'SUM(INVOICECOUNT) equals the invoice count', 412,
           (SELECT SUM(INVOICECOUNT)
              FROM FACT_REP_PORTFOLIO)

    UNION ALL SELECT 3, 'Distinct support reps', 3,
           (SELECT COUNT(DISTINCT EMPLOYEEID)
              FROM FACT_REP_PORTFOLIO)

    -- Grain: one row per rep per month.
    UNION ALL SELECT 4, 'Duplicate (MONTHDATEKEY, EMPLOYEEID) pairs', 0,
           (SELECT COUNT(*) - COUNT(DISTINCT MONTHDATEKEY || '-' || EMPLOYEEID)
              FROM FACT_REP_PORTFOLIO)

    -- Every key must be the FIRST of its month. A key landing mid-month
    -- means date_trunc was bypassed somewhere and the grain is broken.
    UNION ALL SELECT 5, 'MONTHDATEKEY values not on the first of a month', 0,
           (SELECT COUNT(*)
              FROM FACT_REP_PORTFOLIO
             WHERE MOD(MONTHDATEKEY, 100) <> 1)

    UNION ALL SELECT 6, 'Distinct months present (2009-01 .. 2013-12)', 60,
           (SELECT COUNT(DISTINCT MONTHDATEKEY)
              FROM FACT_REP_PORTFOLIO)

    -- Sparse by design: a rep with no invoiced activity in a month
    -- produces no row. Rows are therefore at most 3 x months, and in
    -- practice fewer. See the limitation note in STEP 8.
    UNION ALL SELECT 7, 'Row count does not exceed 3 reps x months', 1,
           (SELECT IFF(COUNT(*) <= 3 * COUNT(DISTINCT MONTHDATEKEY), 1, 0)
              FROM FACT_REP_PORTFOLIO)

    UNION ALL SELECT 8, 'FACT_REP_PORTFOLIO.EMPLOYEEKEY values missing from DIM_EMPLOYEE', 0,
           (SELECT COUNT(*)
              FROM FACT_REP_PORTFOLIO f
             WHERE f.EMPLOYEEKEY NOT IN (SELECT EMPLOYEEKEY FROM DIM_EMPLOYEE))

    UNION ALL SELECT 9, 'FACT_REP_PORTFOLIO.MONTHDATEKEY values missing from DIM_DATE', 0,
           (SELECT COUNT(*)
              FROM FACT_REP_PORTFOLIO f
             WHERE f.MONTHDATEKEY NOT IN (SELECT DATEKEY FROM DIM_DATE))

    UNION ALL SELECT 10, 'Rows with a NULL key or fact', 0,
           (SELECT COUNT(*)
              FROM FACT_REP_PORTFOLIO
             WHERE EMPLOYEEID IS NULL
                OR EMPLOYEEKEY IS NULL
                OR MONTHDATEKEY IS NULL
                OR ACTIVECUSTOMERCOUNT IS NULL
                OR INVOICECOUNT IS NULL
                OR REVENUE IS NULL)

    -- Semi-additivity, checked from both directions.
    -- Within one month the counts are real customers, so the total
    -- across reps can never exceed the 59 customers on the books.
    UNION ALL SELECT 11, 'Highest single-month customer total stays within 59', 1,
           (SELECT IFF(MAX(m) <= 59, 1, 0)
              FROM (SELECT SUM(ACTIVECUSTOMERCOUNT) AS m
                      FROM FACT_REP_PORTFOLIO
                     GROUP BY MONTHDATEKEY))

    -- Across months the same customers are counted again every month,
    -- so the grand total runs far past 59. This check does not fail if
    -- the data is wrong; it documents in the verification itself why
    -- SUM is the wrong aggregation for this column over time.
    UNION ALL SELECT 12, 'Grand total of ACTIVECUSTOMERCOUNT exceeds 59 (do not SUM across months)', 1,
           (SELECT IFF(SUM(ACTIVECUSTOMERCOUNT) > 59, 1, 0)
              FROM FACT_REP_PORTFOLIO)

    UNION ALL SELECT 13, 'REVENUE total matches DIM_INVOICE total', 1,
           (SELECT IFF(
                    (SELECT SUM(REVENUE) FROM FACT_REP_PORTFOLIO)
                  = (SELECT SUM(TOTAL)   FROM DIM_INVOICE), 1, 0))

    UNION ALL SELECT 14, 'Negative or zero INVOICECOUNT rows', 0,
           (SELECT COUNT(*)
              FROM FACT_REP_PORTFOLIO
             WHERE INVOICECOUNT <= 0)

    -- The type mismatch that broke the first build of this model: the
    -- date key was a DATE in the fact table and a NUMBER in dim_date,
    -- so the merge could not run. Both sides must agree.
    UNION ALL SELECT 15, 'FACT_REP_PORTFOLIO.MONTHDATEKEY type matches DIM_DATE.DATEKEY', 1,
           (SELECT IFF(
                    (SELECT DATA_TYPE FROM INFORMATION_SCHEMA.COLUMNS
                      WHERE TABLE_SCHEMA = CURRENT_SCHEMA()
                        AND TABLE_NAME = 'FACT_REP_PORTFOLIO'
                        AND COLUMN_NAME = 'MONTHDATEKEY')
                  = (SELECT DATA_TYPE FROM INFORMATION_SCHEMA.COLUMNS
                      WHERE TABLE_SCHEMA = CURRENT_SCHEMA()
                        AND TABLE_NAME = 'DIM_DATE'
                        AND COLUMN_NAME = 'DATEKEY'), 1, 0))

    UNION ALL SELECT 16, 'FACT_REP_PORTFOLIO.REVENUE is a numeric type', 1,
           (SELECT IFF(DATA_TYPE = 'NUMBER', 1, 0)
              FROM INFORMATION_SCHEMA.COLUMNS
             WHERE TABLE_SCHEMA = CURRENT_SCHEMA()
               AND TABLE_NAME = 'FACT_REP_PORTFOLIO'
               AND COLUMN_NAME = 'REVENUE')
)
SELECT n, check_name, expected, actual,
       IFF(actual = expected, 'PASS', 'FAIL') AS result
FROM checks
ORDER BY n;


-- =====================================================================
-- STEP 8 · Power BI: model, measures and dashboard page
-- Run in: Power BI Desktop (powerbi/business_processes(5-6).pbix)
-- =====================================================================
/* Power BI build notes

Connect: Get data > Snowflake; Server <account>.snowflakecomputing.com,
  Warehouse TRANSFORMING; Advanced: Role ACCOUNTADMIN, Database
  ANALYTICS; Import mode.
Tables: FACT_REP_PORTFOLIO, DIM_EMPLOYEE, DIM_DATE
  from ANALYTICS.DBT_MTHOMAS_CHINOOK.
Relationships (one-to-many, single direction, active):
  DIM_EMPLOYEE[EMPLOYEEKEY] -> FACT_REP_PORTFOLIO[EMPLOYEEKEY]
  DIM_DATE[DATEKEY]         -> FACT_REP_PORTFOLIO[MONTHDATEKEY]

Delete any relationship Power BI auto-creates on EMPLOYEEID. Both
  tables have that column, so auto-detect matches on it, but EMPLOYEEID
  in the fact table is a degenerate dimension kept for drill-through to
  the source. Joining on it creates a second path between the same two
  tables and makes the filter direction ambiguous. Relate on
  EMPLOYEEKEY only.
Hidden in report view: EMPLOYEEKEY, MONTHDATEKEY, EMPLOYEEID.

Calculated columns:
  DIM_EMPLOYEE[Rep Name]  = DIM_EMPLOYEE[FIRSTNAME] & " " & DIM_EMPLOYEE[LASTNAME]
  DIM_DATE[Month Year]    = FORMAT( DIM_DATE[FULL_DATE], "MMM yyyy" )
  DIM_DATE[Month Sort]    = YEAR( DIM_DATE[FULL_DATE] ) * 100 + MONTH( DIM_DATE[FULL_DATE] )
  Month Year is set to Sort by column = Month Sort. Without that it
  sorts alphabetically and April leads every axis.

Date grain: fact rows carry month-start keys only, so within DIM_DATE
  just the first of each month has rows behind it. Every axis and
  slicer on this page is at month grain. A day-level axis would show
  values on the 1st and nothing on the 2nd through 31st, which reads as
  missing data rather than as the grain working correctly.

Dashboard page "Support Rep Portfolios"
(theme powerbi/IST722_DIM_Data_Theme.json):
  - Month Year slicer (DIM_DATE[Month Year], Dropdown, multi-select ON;
    comparing a range of months is the point here, unlike the Track
    Catalog page where a single snapshot must be selected).
    Visual-level filter: Total Revenue > 0, which hides the months in
    DIM_DATE that have no invoice activity behind them.
  - Rep Name slicer (DIM_EMPLOYEE[Rep Name], List)
  - KPI cards: Invoices | Revenue per Customer | Total Revenue |
    Active Customers
  - Scatter: X = Active Customers, Y = Total Revenue, Values =
    Rep Name, Size = Total Invoices. The primary visual. Ranking reps
    by revenue alone is close to meaningless here, since the three are
    within $7 of each other; the scatter separates them on revenue per
    customer, which differs several-fold.
  - Line: X = Month Year, Y = Total Revenue, Legend = Rep Name,
    markers on
  - Matrix: Rows = Rep Name, Columns = Month Year, Values =
    Total Revenue, with Cell elements > Data bars on
With all slicers cleared: $2,328.60 revenue across 412 invoices, the
  same totals as FACT_SALE on the Music Sales page.

KNOWN LIMITATION, sparsity. A rep with no invoiced activity in a month
  produces no row at all, because the model is built from inner joins
  to invoice data. Kimball's periodic snapshots are meant to be
  uniformly dense, a row per entity per period carrying zeros rather
  than absence. The effect is that a gap in a rep's line is ambiguous
  between "no sales" and "no data", and "which reps had no activity
  last month" cannot be answered from this fact table alone. Making it
  dense would mean generating the full employee-by-month grid and left
  joining the aggregates onto it.
*/
/* DAX measures (home table FACT_REP_PORTFOLIO)

// Measures are prefixed because DAX is case-insensitive and a measure
// cannot share a name with a column on its own table: [Revenue] would
// collide with FACT_REP_PORTFOLIO[REVENUE] and fail to resolve.

// Expected: $2,328.60 with all slicers cleared
Total Revenue = SUM ( FACT_REP_PORTFOLIO[REVENUE] )

// Expected: 412 with all slicers cleared
Total Invoices = SUM ( FACT_REP_PORTFOLIO[INVOICECOUNT] )

// ACTIVECUSTOMERCOUNT is semi-additive: it adds across reps within one
// month, never across months. A plain SUM over a twelve-month slicer
// range counts the same customer twelve times and inflates the figure
// by the number of months in scope, which then propagates into
// Revenue per Customer. This measure restricts the calculation to the
// latest month in whatever context the visual is in. MAX respects the
// filter context, so inside a single rep's row it returns that rep's
// latest month, and across a date range it returns the latest month in
// range. It reads only the fact table, so it does not depend on
// DIM_DATE being marked as a date table.
Active Customers =
VAR LastMonth = MAX ( FACT_REP_PORTFOLIO[MONTHDATEKEY] )
RETURN
CALCULATE (
    SUM ( FACT_REP_PORTFOLIO[ACTIVECUSTOMERCOUNT] ),
    FACT_REP_PORTFOLIO[MONTHDATEKEY] = LastMonth
)

// Non-additive ratios, calculated at query time from the additive
// components rather than stored in the fact table. Storing a ratio
// would make it wrong at every grain except the one it was computed
// at.
Revenue per Customer = DIVIDE ( [Total Revenue], [Active Customers] )

Avg Invoice Value    = DIVIDE ( [Total Revenue], [Total Invoices] )
*/

-- End of rep_portfolio.sql
