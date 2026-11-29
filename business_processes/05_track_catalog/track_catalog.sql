-- =====================================================================
-- track_catalog.sql · Business process: TRACK CATALOG
-- IST 722 Data Warehouse, Fall 2026 · Team DIM Data · Owner: Melanie Thomas
-- Built 2026-11-25 (Milestone 3, final presentation).
--
-- Depends on: music_sales.sql STEP 2-4 (RAW.CHINOOK.TRACK, ALBUM,
--   ARTIST, GENRE, MEDIATYPE) and the shared dbt models dim_track and
--   dim_date. This process adds NO new source files, so STEPS 1-5 are
--   inherited rather than repeated; see the notes in those headers.
--   dim_date was changed for this process: it now runs forward past the
--   last invoice date, because a snapshot stamped with today's date has
--   nothing to join to in a calendar that stops in 2013. See
--   shared_dimensions/dim_date.sql.
-- Simulated data: none. Every row comes from the Chinook extract.
-- Star: fact_track_catalog (one row per track per snapshot date, 3,503
--   rows per snapshot) with dim_track and dim_date (both conformed and
--   shared: Music Sales and Support Rep Portfolio reuse them).
-- Verified: RAW inherited 52/52 PASS · dbt 1 model + 10 tests
--   · star 16/16 PASS · Catalog Value $3,680.97 in Power BI.
--
-- How to read this file: run each STEP in the tool named in its header.
-- SQL blocks are plain code; CLI, YAML, DAX and Python go inside /* */.
-- It is a record of the build, not one script to run top to bottom.
-- =====================================================================


-- =====================================================================
-- STEP 1 · Extract <tables> to CSV
-- Run in: nothing. No extraction for this process.
--
-- Track Catalog is built entirely from dimensions that already exist in
-- the warehouse. The five source tables it needs (TRACK, ALBUM, ARTIST,
-- GENRE, MEDIATYPE) were extracted in music_sales.sql STEP 1 and feed
-- the shared dim_track. Re-extracting them here would create a second
-- copy of the same data and break the single-version rule.
--
-- This is what conformed dimensions buy: a new business process that
-- reuses existing dimensions costs one fact table, not a new pipeline.
-- =====================================================================


-- =====================================================================
-- STEP 2 · Create the RAW tables
-- Run in: nothing. No new RAW tables for this process.
--
-- RAW.CHINOOK.TRACK, ALBUM, ARTIST, GENRE and MEDIATYPE were created in
-- music_sales.sql STEP 2 and are reused unchanged.
--
-- Warning carried over from that file: re-running music_sales.sql STEP 2
-- EMPTIES those tables. fact_track_catalog is incremental and is NOT
-- rebuilt from RAW on every run (STEP 6), so an accidental re-run of
-- STEP 2 followed by a dbt run would leave dim_track empty and merge an
-- empty snapshot into the history. Load RAW before running dbt, always.
-- =====================================================================


-- =====================================================================
-- STEP 3 · Upload the CSV files to the stage
-- Run in: nothing. Inherited from music_sales.sql STEP 3.
--
-- The nine CSV files, including the five this process depends on, are
-- already on @RAW.CHINOOK.CHINOOK_STAGE.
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
-- reads. The ones that matter most here are check 9 (TRACK row count =
-- 3,503), checks 40-42 (TRACK's foreign keys to ALBUM, GENRE and
-- MEDIATYPE all resolve) and check 18 (no duplicate TRACKIDs), because
-- dim_track's row count and every snapshot's row count depend on them.
-- No additional RAW checks are needed for Track Catalog.
-- =====================================================================


-- =====================================================================
-- STEP 6 · dbt models and tests
-- Run in: dbt platform Studio IDE (project chinook_dw,
--   repo DarrelRamasray/IST722FinalProject, branch melanie720-patch)
-- Development credentials: role ACCOUNTADMIN, warehouse TRANSFORMING,
--   database ANALYTICS, schema dbt_mthomas. +schema: chinook puts
--   every table in ANALYTICS.DBT_MTHOMAS_CHINOOK.
-- Models added by this process: 1 (fact_track_catalog).
-- Models reused: dim_track unchanged; dim_date changed, see STEP 6A.
-- Run: dbt build --select fact_track_catalog
-- =====================================================================

-- ---- 6A · Check the shared dimensions are ready (Snowsight) ---
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE TRANSFORMING;

SELECT COUNT(*) AS dim_track_rows
  FROM ANALYTICS.DBT_MTHOMAS_CHINOOK.DIM_TRACK;   -- expect 3503

-- Today's date key MUST exist in dim_date or the snapshot writes zero
-- rows. dim_date is generated from event dates in the source, which end
-- in 2013, so it was given a forward horizon of current year + 2. This
-- query must return 1.
SELECT COUNT(*) AS today_is_in_dim_date
  FROM ANALYTICS.DBT_MTHOMAS_CHINOOK.DIM_DATE
 WHERE DATEKEY = TO_NUMBER(TO_CHAR(CURRENT_DATE(), 'YYYYMMDD'));

-- ---- 6B · models/chinook/05_track_catalog/fact_track_catalog.sql ---
-- One row per track per snapshot date (3,503 rows per snapshot).
--
-- Materialization is the whole design decision here. A periodic
-- snapshot fact table must APPEND each capture; the default 'table'
-- materialization issues a create-or-replace on every dbt run, which
-- replaces the previous snapshot and destroys history. The first build
-- of this model used the default and lost a capture that could not be
-- recovered, because the source holds only current values.
--
--   incremental_strategy = 'merge'  -> adds the new snapshot, keeps old
--   unique_key = snapshotdatekey + trackid  -> the declared grain, so a
--       second run on the same day overwrites that day instead of
--       inserting a duplicate set and double-counting every measure
--   full_refresh = false  -> blocks `dbt run --full-refresh` on this
--       model. Track Catalog history cannot be rebuilt from source, so
--       the flag is disabled rather than left available. Compare
--       fact_rep_portfolio, which is derived from invoice history and
--       therefore leaves full refresh on.

{{ config(
    materialized = 'incremental',
    unique_key = ['snapshotdatekey', 'trackid'],
    incremental_strategy = 'merge',
    full_refresh = false
) }}

select
    t.trackid        as trackid,
    t.trackkey       as trackkey,
    d.datekey        as snapshotdatekey,
    t.unitprice      as unitprice,
    t.lengthms       as lengthms,
    t.sizebytes      as sizebytes,
    1                as trackcount

from {{ ref('dim_track') }} as t

-- Join by equality to the single dim_date row for today: every track in
-- the catalog is stamped with today's date key. One row per track, one
-- snapshot per run. dim_date.datekey is an integer YYYYMMDD.
join {{ ref('dim_date') }} as d
    on d.datekey = to_number(to_char(current_date(), 'YYYYMMDD'))

-- ---- 6C · models/chinook/05_track_catalog/_track_catalog__models.yml ---
-- 10 tests. Also committed as its own file in the repo.
/* _track_catalog__models.yml

version: 2

models:
  - name: fact_track_catalog
    description: "Periodic snapshot; one row per track the company has on record, captured on each update. Each row is unique by snapshotdatekey and trackid."
    columns:
      - name: trackid
        description: "Source key used for drill-through; degenerate dimension"
        data_tests:
          - not_null
      - name: trackkey
        description: "Dimension FK for dim_track; Gives name, genre, media type, artist, album"
        data_tests:
          - not_null
          - relationships:
              arguments:
                to: ref('dim_track')
                field: trackkey
      - name: snapshotdatekey
        description: "Dimension FK for dim_date; the date the catalog was captured"
        data_tests:
          - not_null
          - relationships:
              arguments:
                to: ref('dim_date')
                field: datekey
      - name: unitprice
        description: "Unit price of the track; Non-additive. Averaged for price per track, and summed only as a catalog valuation."
        data_tests:
          - not_null
      - name: lengthms
        description: "Length of the track in milliseconds; Additive"
        data_tests:
          - not_null
      - name: sizebytes
        description: "Size of the track in bytes; Additive"
        data_tests:
          - not_null
      - name: trackcount
        description: "So tracks can be counted; Always 1; Additive"
        data_tests:
          - not_null
          - accepted_values:
              arguments:
                values: [1]

# Composite uniqueness of (snapshotdatekey, trackid), the declared
# grain, is not tested here: a plain unique test takes one column and
# dbt_utils is not installed. It is check 5 in STEP 7.
*/


-- =====================================================================
-- STEP 7 · Verify the star schema (16 checks)
-- Run in: Snowsight (role ACCOUNTADMIN, warehouse TRANSFORMING)
-- Row counts, grain, totals, orphan keys and data types.
-- Checks 1 and 2 scale with the number of captures, so they are written
-- against the snapshot count rather than a fixed number. Result: 16/16
-- PASS with 1 snapshot held (2026-11-28).
-- =====================================================================
USE ROLE ACCOUNTADMIN;
SHOW TABLES LIKE 'FACT_TRACK_CATALOG' IN ACCOUNT;  -- expect ANALYTICS.DBT_MTHOMAS_CHINOOK
USE WAREHOUSE TRANSFORMING;
USE SCHEMA ANALYTICS.DBT_MTHOMAS_CHINOOK;

WITH snapshots AS (
    -- How many captures the table currently holds. The row count grows
    -- by 3,503 with every run, so checks 1 and 2 are written against
    -- this rather than a hardcoded total.
    SELECT COUNT(DISTINCT SNAPSHOTDATEKEY) AS n_snapshots
      FROM FACT_TRACK_CATALOG
),

checks AS (
    SELECT 1 AS n, 'FACT_TRACK_CATALOG rows = 3503 x snapshots' AS check_name,
           (SELECT n_snapshots * 3503 FROM snapshots) AS expected,
           (SELECT COUNT(*)
              FROM FACT_TRACK_CATALOG) AS actual

    UNION ALL SELECT 2, 'Rows in the latest snapshot', 3503,
           (SELECT COUNT(*)
              FROM FACT_TRACK_CATALOG
             WHERE SNAPSHOTDATEKEY = (SELECT MAX(SNAPSHOTDATEKEY)
                                        FROM FACT_TRACK_CATALOG))

    UNION ALL SELECT 3, 'DIM_TRACK row count', 3503,
           (SELECT COUNT(*)
              FROM DIM_TRACK)

    UNION ALL SELECT 4, 'Every snapshot has the same row count', 1,
           (SELECT IFF(COUNT(DISTINCT c) = 1, 1, 0)
              FROM (SELECT COUNT(*) AS c
                      FROM FACT_TRACK_CATALOG
                     GROUP BY SNAPSHOTDATEKEY))

    -- Grain: one row per track per snapshot date. This is the check the
    -- dbt yml cannot do without dbt_utils.
    UNION ALL SELECT 5, 'Duplicate (SNAPSHOTDATEKEY, TRACKID) pairs', 0,
           (SELECT COUNT(*) - COUNT(DISTINCT SNAPSHOTDATEKEY || '-' || TRACKID)
              FROM FACT_TRACK_CATALOG)

    UNION ALL SELECT 6, 'SUM(TRACKCOUNT) equals the row count', 1,
           (SELECT IFF(SUM(TRACKCOUNT) = COUNT(*), 1, 0)
              FROM FACT_TRACK_CATALOG)

    UNION ALL SELECT 7, 'TRACKCOUNT values other than 1', 0,
           (SELECT COUNT(*)
              FROM FACT_TRACK_CATALOG
             WHERE TRACKCOUNT <> 1)

    -- Catalog Value for one snapshot: 3,290 tracks at $0.99 plus 213 at
    -- $1.99 = $3,680.97, the 3.68K on the Power BI card.
    UNION ALL SELECT 8, 'SUM(UNITPRICE) for the latest snapshot', 3680.97,
           (SELECT SUM(UNITPRICE)
              FROM FACT_TRACK_CATALOG
             WHERE SNAPSHOTDATEKEY = (SELECT MAX(SNAPSHOTDATEKEY)
                                        FROM FACT_TRACK_CATALOG))

    UNION ALL SELECT 9, 'Latest snapshot UNITPRICE total matches DIM_TRACK', 1,
           (SELECT IFF(
                    (SELECT SUM(UNITPRICE)
                       FROM FACT_TRACK_CATALOG
                      WHERE SNAPSHOTDATEKEY = (SELECT MAX(SNAPSHOTDATEKEY)
                                                 FROM FACT_TRACK_CATALOG))
                  = (SELECT SUM(UNITPRICE) FROM DIM_TRACK), 1, 0))

    UNION ALL SELECT 10, 'Latest snapshot LENGTHMS total matches DIM_TRACK', 1,
           (SELECT IFF(
                    (SELECT SUM(LENGTHMS)
                       FROM FACT_TRACK_CATALOG
                      WHERE SNAPSHOTDATEKEY = (SELECT MAX(SNAPSHOTDATEKEY)
                                                 FROM FACT_TRACK_CATALOG))
                  = (SELECT SUM(LENGTHMS) FROM DIM_TRACK), 1, 0))

    UNION ALL SELECT 11, 'FACT_TRACK_CATALOG.TRACKKEY values missing from DIM_TRACK', 0,
           (SELECT COUNT(*)
              FROM FACT_TRACK_CATALOG f
             WHERE f.TRACKKEY NOT IN (SELECT TRACKKEY FROM DIM_TRACK))

    UNION ALL SELECT 12, 'FACT_TRACK_CATALOG.SNAPSHOTDATEKEY values missing from DIM_DATE', 0,
           (SELECT COUNT(*)
              FROM FACT_TRACK_CATALOG f
             WHERE f.SNAPSHOTDATEKEY NOT IN (SELECT DATEKEY FROM DIM_DATE))

    UNION ALL SELECT 13, 'Rows with a NULL key or required fact', 0,
           (SELECT COUNT(*)
              FROM FACT_TRACK_CATALOG
             WHERE TRACKID IS NULL
                OR TRACKKEY IS NULL
                OR SNAPSHOTDATEKEY IS NULL
                OR UNITPRICE IS NULL
                OR LENGTHMS IS NULL
                OR SIZEBYTES IS NULL
                OR TRACKCOUNT IS NULL)

    -- Incremental proof: the history is still there. Raise the expected
    -- value by one for every capture taken. If this stays at 1 after a
    -- run on a second day, the model reverted to a table
    -- materialization and is replacing instead of appending.
    UNION ALL SELECT 14, 'Distinct snapshot dates held', 1,
           (SELECT COUNT(DISTINCT SNAPSHOTDATEKEY)
              FROM FACT_TRACK_CATALOG)

    UNION ALL SELECT 15, 'FACT_TRACK_CATALOG.UNITPRICE type is NUMBER(10,2)', 1,
           (SELECT IFF(NUMERIC_PRECISION = 10 AND NUMERIC_SCALE = 2, 1, 0)
              FROM INFORMATION_SCHEMA.COLUMNS
             WHERE TABLE_SCHEMA = CURRENT_SCHEMA()
               AND TABLE_NAME = 'FACT_TRACK_CATALOG'
               AND COLUMN_NAME = 'UNITPRICE')

    -- The type mismatch that broke the first build of fact_rep_portfolio:
    -- a date key stored as DATE in one table and NUMBER in the other
    -- cannot be merged or joined. Both sides must agree.
    UNION ALL SELECT 16, 'FACT_TRACK_CATALOG.SNAPSHOTDATEKEY type matches DIM_DATE.DATEKEY', 1,
           (SELECT IFF(
                    (SELECT DATA_TYPE FROM INFORMATION_SCHEMA.COLUMNS
                      WHERE TABLE_SCHEMA = CURRENT_SCHEMA()
                        AND TABLE_NAME = 'FACT_TRACK_CATALOG'
                        AND COLUMN_NAME = 'SNAPSHOTDATEKEY')
                  = (SELECT DATA_TYPE FROM INFORMATION_SCHEMA.COLUMNS
                      WHERE TABLE_SCHEMA = CURRENT_SCHEMA()
                        AND TABLE_NAME = 'DIM_DATE'
                        AND COLUMN_NAME = 'DATEKEY'), 1, 0))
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
Tables: FACT_TRACK_CATALOG, DIM_TRACK, DIM_DATE
  from ANALYTICS.DBT_MTHOMAS_CHINOOK.
Relationships (one-to-many, single direction, active):
  DIM_TRACK[TRACKKEY] -> FACT_TRACK_CATALOG[TRACKKEY]
  DIM_DATE[DATEKEY]   -> FACT_TRACK_CATALOG[SNAPSHOTDATEKEY]

Hidden in report view: TRACKKEY, SNAPSHOTDATEKEY, TRACKID. They are
  plumbing and drill-through keys, not fields to group by.

Date axis: DIM_DATE[DATEKEY] is an integer, so Mark as date table uses
  DIM_DATE[FULL_DATE]. Snapshot keys land only on the capture dates, so
  every axis and slicer on this page is at day-of-capture grain, never a
  continuous date axis.

Dashboard page "Catalog Composition by Genre and Media Type"
(theme powerbi/IST722_DIM_Data_Theme.json):
  - Snapshot Date slicer (DIM_DATE[FULL_DATE], Dropdown, Single select
    ON, Select all OFF). A periodic snapshot fact table holds every
    capture, so leaving more than one date in scope double-counts every
    measure on the page. Single select is what prevents that.
    Visual-level filter: Total Tracks > 0, which hides the calendar days
    with no snapshot behind them. dim_date runs to 2028, so without this
    filter the dropdown is mostly empty dates.
  - GENRE slicer (DIM_TRACK[GENRE], Dropdown, multi-select)
  - KPI cards: Total Tracks | Avg Track Minutes | Total Hours |
    Catalog Value
  - Latest Snapshot card (date of the most recent capture)
  - Stacked horizontal bar: Total Tracks by DIM_TRACK[GENRE], legend
    DIM_TRACK[MEDIATYPE], sorted by Total Tracks descending, data labels
    on
Full-catalog values, latest snapshot, all slicers cleared:
  3,503 tracks | 6.6 avg minutes | 383.0 hours | $3,680.97
*/
/* DAX measures (home table FACT_TRACK_CATALOG)

// Expected: 3,503. Sums the always-1 column rather than counting rows,
// so the measure aggregates consistently across every slice and rolls
// up correctly through any aggregation.
Total Tracks = SUM ( FACT_TRACK_CATALOG[TRACKCOUNT] )

// Expected: 6.6
Avg Track Minutes = AVERAGE ( FACT_TRACK_CATALOG[LENGTHMS] ) / 60000

// Expected: 383.0
Total Hours = SUM ( FACT_TRACK_CATALOG[LENGTHMS] ) / 3600000

// Expected: $3,680.97. UNITPRICE is non-additive, so this total is read
// as the replacement cost of the library, never as a price. The measure
// is named Catalog Value rather than Total Unit Price for that reason.
Catalog Value = SUM ( FACT_TRACK_CATALOG[UNITPRICE] )

// The most recent capture that actually has fact rows. A plain
// MAX(DIM_DATE[FULL_DATE]) would return 2028-12-31, the last day in the
// calendar. Passing FACT_TRACK_CATALOG as a filter argument restricts
// DIM_DATE to days with rows behind them; ALL(DIM_DATE) makes it ignore
// the slicer so it stays a fixed reference point.
Latest Snapshot =
CALCULATE (
    MAX ( DIM_DATE[FULL_DATE] ),
    ALL ( DIM_DATE ),
    FACT_TRACK_CATALOG
)

// Tripwire for the card showing the selected snapshot. Displays the
// date normally, and says so if more than one capture is ever in scope,
// at which point every other number on the page is multiplied by the
// number of snapshots selected.
Snapshot Date =
VAR SnapshotCount = DISTINCTCOUNT ( FACT_TRACK_CATALOG[SNAPSHOTDATEKEY] )
VAR Selected = SELECTEDVALUE ( DIM_DATE[FULL_DATE] )
RETURN
SWITCH (
    TRUE (),
    SnapshotCount > 1, "⚠ " & SnapshotCount & " snapshots selected",
    ISBLANK ( Selected ), "No snapshot selected",
    FORMAT ( Selected, "MM/DD/YYYY" )
)
*/

-- End of track_catalog.sql
