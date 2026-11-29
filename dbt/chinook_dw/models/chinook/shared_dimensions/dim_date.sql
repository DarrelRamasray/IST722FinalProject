-- =====================================================================
-- dim_date.sql
-- Location: models/chinook/shared_dimensions/
--           (dbt platform: ist722dbt, music_sales/models/chinook/)
-- Design:   dim_date sheet, 1. Bus_MatrixV7_simplified.xlsx
-- Grain:    one row per calendar day, from 1 January of the earliest
--           event year to 31 December of a year at least two ahead of
--           today. Today: 2002-01-01 to 2028-12-31, 9,862 days.
--
-- Changed for Track Catalog and Support Rep Portfolio (Milestone 3).
-- Two changes, and the first one is not optional:
--
--   1. THE RANGE NOW RUNS FORWARD PAST THE LAST EVENT DATE.
--      Previously the range was read entirely from the data, so it
--      ended at 2013-12-31, the last invoice. Track Catalog is a
--      periodic snapshot: it stamps every track with TODAY'S date and
--      joins that key to dim_date. With a calendar that stops in 2013,
--      that join matches nothing and the snapshot writes zero rows.
--      The upper bound is now the later of the last event year and two
--      years past the current year, so the calendar stays ahead of the
--      next capture without anyone editing this file.
--
--   2. datekey is an integer YYYYMMDD and the calendar date moved to a
--      new full_date column.
--      This is the Kimball convention for a date dimension: the one
--      dimension whose primary key is allowed to carry meaning,
--      because an integer YYYYMMDD partitions cleanly. It also matches
--      the two fact tables for business processes 5 and 6, whose date
--      keys are already integers. full_date carries the real DATE for
--      date arithmetic and for Power BI's Mark as date table.
--
--      THIS CHANGE BREAKS EXISTING FACT MODELS until their date keys
--      are converted too. See the migration note at the bottom of this
--      file for the exact one-line edits.
--
-- Snowflake version of the sheet's SQL Server query:
--   * the day list uses Snowflake's GENERATOR instead of a recursive CTE
--   * QUARTER() and DAYOFWEEKISO() give the same values as the sheet's
--     (MONTH + 2) / 3 and DATEDIFF(...) % 7 + 1 (1 = Monday ... 7 = Sunday)
-- =====================================================================

{{ config(materialized='table') }}

-- Every date column in the warehouse that a fact table keys on. A new
-- business process with its own date column adds a UNION ALL here, so
-- the calendar's lower bound keeps covering the data.
with eventdates as (
    select cast(invoicedate as date) as d
    from {{ source('chinook', 'invoice') }}

    union all

    select cast(hiredate as date) as d
    from {{ source('chinook', 'employee') }}
    where hiredate is not null
),

bounds as (
    select
        date_from_parts(year(min(d)), 1, 1) as firstdate,
        -- The later of: the last event year, or two years past today.
        -- The second term is what keeps snapshot processes working as
        -- the current date moves forward.
        greatest(
            date_from_parts(year(max(d)), 12, 31),
            date_from_parts(year(current_date()) + 2, 12, 31)
        ) as lastdate
    from eventdates
),

-- 12,000 candidate days (about 32 years); the WHERE clause at the
-- bottom keeps only the days up to the last date. Raised from 10,000
-- because the forward horizon makes the range longer than it was.
spine as (
    select
        dateadd(day, row_number() over (order by seq4()) - 1, b.firstdate) as d,
        b.lastdate
    from table(generator(rowcount => 12000))
    cross join bounds as b
)

select
    to_number(to_char(d, 'YYYYMMDD'))         as datekey,
    d                                         as full_date,
    cast(year(d) as int)                      as year,
    cast(quarter(d) as int)                   as quarter,
    cast(month(d) as int)                     as month,
    cast(
        case month(d)
            when 1  then 'January'
            when 2  then 'February'
            when 3  then 'March'
            when 4  then 'April'
            when 5  then 'May'
            when 6  then 'June'
            when 7  then 'July'
            when 8  then 'August'
            when 9  then 'September'
            when 10 then 'October'
            when 11 then 'November'
            else 'December'
        end as varchar(9))                    as monthname,
    cast(day(d) as int)                       as dayofmonth,
    cast(dayofweekiso(d) as int)              as dayofweek,
    cast(
        case dayofweekiso(d)
            when 1 then 'Monday'
            when 2 then 'Tuesday'
            when 3 then 'Wednesday'
            when 4 then 'Thursday'
            when 5 then 'Friday'
            when 6 then 'Saturday'
            else 'Sunday'
        end as varchar(9))                    as dayname

from spine
where d <= lastdate


-- =====================================================================
-- MIGRATION NOTE · what change 2 breaks, and the fix for each
-- datekey was a DATE and is now a NUMBER. Anything that joins to it,
-- compares it to a date literal, or does date arithmetic on it needs
-- one of the edits below. Run dbt build on the whole project after
-- making them; the relationships tests catch anything missed.
-- =====================================================================
--
-- MODELS · every fact table's date foreign key
--   fact_sale.sql
--     - cast(i.invoicedate as date)                     as invoicedatekey
--     + to_number(to_char(i.invoicedate, 'YYYYMMDD'))   as invoicedatekey
--   Any other fact model with a date key (Track Playtime, Employee
--   Hire) takes the same one-line change.
--
-- YAML · shared_dimensions/_shared_dimensions__models.yml
--   dim_date gains a full_date column entry with unique and not_null.
--   The datekey description becomes "Dimension key; integer YYYYMMDD".
--
-- STAR CHECKS · music_sales.sql STEP 7
--   check 6   row count: 4,383 -> compute it rather than hardcode, so
--             it does not need editing every January:
--               (select datediff(day, min(full_date), max(full_date)) + 1
--                  from dim_date)
--   check 16  MIN(DATEKEY) = TO_DATE('2002-01-01')  ->  = 20020101
--   check 17  MAX(DATEKEY) = TO_DATE('2013-12-31')  ->  = 20281231
--   check 18  DATEDIFF(day, MIN(DATEKEY), MAX(DATEKEY))
--               -> use MIN(FULL_DATE) and MAX(FULL_DATE)
--   check 19  WHERE DATEKEY = TO_DATE('2009-01-01')  ->  = 20090101
--   check 20  WHERE DATEKEY = TO_DATE('2013-12-22')  ->  = 20131222
--   check 23  'FACT_SALE.INVOICEDATEKEY type is DATE' -> NUMBER(38,0)
--
-- POWER BI · every .pbix that loads DIM_DATE
--   The relationship FACT[...DATEKEY] -> DIM_DATE[DATEKEY] still works,
--   both sides are integers now. But Mark as date table must move from
--   DATEKEY to FULL_DATE, and any DAX time intelligence that reads
--   DIM_DATE[DATEKEY] as a date reads DIM_DATE[FULL_DATE] instead.
--
-- LOWER-RISK ALTERNATIVE, if there is no time to coordinate change 2
-- before the presentation: apply change 1 only. Keep datekey as the
-- DATE it is, add full_date and an integer datekeyint alongside it,
-- and point the business process 5 and 6 fact models at datekeyint.
-- Nothing on the Music Sales side changes at all. The cost is a
-- dimension with two key columns, where different fact tables join on
-- different ones.
--
-- End of dim_date.sql
