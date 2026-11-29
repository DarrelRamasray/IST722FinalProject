-- =====================================================================
-- track_reviews.sql · Business process: TRACK REVIEWS
-- IST 722 Data Warehouse, Fall 2026 · Team DIM Data · Owner: Insha Maniyar
-- Built November 2026 (Milestone 2, extended for Milestone 3).
--
-- Depends on: RAW.CHINOOK — the nine Chinook source tables, the
--   CHINOOK_CSV file format and CHINOOK_STAGE, as created by the
--   earlier processes. CUSTOMER and TRACK are read here.
-- Simulated data: none. customer-track-reviews.json is real source
--   data, committed to source_data/ next to this file.
-- Star: fact_track_review (one row per customer review of a track;
--   1,500 rows) with dim_customer and dim_track — both shared.
-- Verified: RAW 12/12 PASS · built as SQL, not dbt · star 15/15 PASS
--
-- Not built in dbt: dbt Cloud would not persist development
--   credentials on this account, so the models were run as SQL.
--   The MD5 expressions reproduce dbt_utils.generate_surrogate_key
--   exactly (coalesce to '_dbt_utils_surrogate_key_null_', fields
--   joined by '-'), so the keys match the dbt models in dbt_files.
--
-- How to read this file: run each STEP in the tool named in its header.
-- SQL blocks are plain code; CLI, YAML, DAX and Python go inside /* */.
-- =====================================================================


-- =====================================================================
-- STEP 1 · Extract the review data
-- Run in: MinIO (object store)
-- =====================================================================
/* Source: customer-track-reviews.json, a single JSON array of 1,500
   objects, each { CustomerId, TrackId, sentiment }.

   Semi-structured, so it is not extracted to CSV like the Chinook
   tables. The file is committed at:
       business_processes/04_track_reviews/source_data/

   Profiling before load:
     1,500 records, 1,500 distinct customer-track pairs, no nulls
     sentiment is binary: 954 'like', 546 'dislike'
     59 distinct customers (the whole Chinook customer list)
     1,154 distinct tracks, of 3,503 in the catalogue
     no timestamp of any kind — see STEP 6 on the missing dim_date
*/


-- =====================================================================
-- STEP 2 · Create the RAW table, file format and stage
-- Run in: Snowsight (role SYSADMIN, warehouse COMPUTE_WH)
-- =====================================================================

USE ROLE SYSADMIN;
USE WAREHOUSE COMPUTE_WH;
USE SCHEMA RAW.CHINOOK;

-- STRIP_OUTER_ARRAY splits the single 1,500-element array into
-- 1,500 rows rather than one VARIANT blob.
CREATE OR REPLACE FILE FORMAT REVIEWS_JSON
    TYPE = 'JSON'
    STRIP_OUTER_ARRAY = TRUE;

CREATE STAGE IF NOT EXISTS REVIEWS_STAGE
    FILE_FORMAT = REVIEWS_JSON;

-- Landing table keeps the semi-structured form. _SOURCE_FILE and
-- _LOADED_AT match the lineage columns on the Chinook RAW tables.
CREATE OR REPLACE TABLE RAW_TRACKREVIEWS (
    RAW VARIANT,
    _SOURCE_FILE VARCHAR,
    _LOADED_AT TIMESTAMP_LTZ
);


-- =====================================================================
-- STEP 3 · Upload the JSON file to the stage
-- Run in: Snowsight upload
-- =====================================================================
/* Catalog Explorer > RAW > CHINOOK > Stages > REVIEWS_STAGE
   > Upload Files > customer-track-reviews.json

   Check the destination reads RAW.CHINOOK / REVIEWS_STAGE before
   uploading; the dialog defaults to another stage.
*/

LIST @REVIEWS_STAGE;


-- =====================================================================
-- STEP 4 · Load the staged file (COPY INTO) and parse it
-- Run in: Snowsight
-- =====================================================================

COPY INTO RAW_TRACKREVIEWS (RAW, _SOURCE_FILE, _LOADED_AT)
FROM (
    SELECT
        t.$1, METADATA$FILENAME, METADATA$START_SCAN_TIME
    FROM @REVIEWS_STAGE t
)
PATTERN = '^(.*/)?customer-track-reviews[.]json([.]gz)?$'
FILE_FORMAT = (FORMAT_NAME = 'RAW.CHINOOK.REVIEWS_JSON')
ON_ERROR = 'ABORT_STATEMENT';

-- Parsed view: the relational shape sources.yml declares as
-- source('chinook', 'trackreviews').
CREATE OR REPLACE VIEW TRACKREVIEWS AS
SELECT
    RAW:CustomerId::INT   AS CUSTOMERID,
    RAW:TrackId::INT      AS TRACKID,
    RAW:sentiment::STRING AS SENTIMENT
FROM RAW_TRACKREVIEWS;


-- =====================================================================
-- STEP 5 · Verify the RAW tables (12 checks)
-- Run in: Snowsight
-- =====================================================================
-- Expected values come from profiling the source file in STEP 1.
-- Checks 10 and 11 confirm the reviews actually integrate with
-- Chinook rather than sitting beside it.

WITH checks AS (
    SELECT 1 AS n, 'TRACKREVIEWS row count' AS check_name, 1500 AS expected,
           (SELECT COUNT(*) FROM TRACKREVIEWS) AS actual
    UNION ALL SELECT 2, 'Distinct customer-track pairs', 1500,
           (SELECT COUNT(DISTINCT CUSTOMERID || '-' || TRACKID) FROM TRACKREVIEWS)
    UNION ALL SELECT 3, 'Rows with any NULL', 0,
           (SELECT COUNT(*) FROM TRACKREVIEWS
            WHERE CUSTOMERID IS NULL OR TRACKID IS NULL OR SENTIMENT IS NULL)
    UNION ALL SELECT 4, 'Distinct sentiment values', 2,
           (SELECT COUNT(DISTINCT SENTIMENT) FROM TRACKREVIEWS)
    UNION ALL SELECT 5, 'Sentiment values outside like/dislike', 0,
           (SELECT COUNT(*) FROM TRACKREVIEWS WHERE SENTIMENT NOT IN ('like','dislike'))
    UNION ALL SELECT 6, 'Likes', 954,
           (SELECT COUNT(*) FROM TRACKREVIEWS WHERE SENTIMENT = 'like')
    UNION ALL SELECT 7, 'Dislikes', 546,
           (SELECT COUNT(*) FROM TRACKREVIEWS WHERE SENTIMENT = 'dislike')
    UNION ALL SELECT 8, 'Distinct customers reviewing', 59,
           (SELECT COUNT(DISTINCT CUSTOMERID) FROM TRACKREVIEWS)
    UNION ALL SELECT 9, 'Distinct tracks reviewed', 1154,
           (SELECT COUNT(DISTINCT TRACKID) FROM TRACKREVIEWS)
    UNION ALL SELECT 10, 'CUSTOMERID values missing from CUSTOMER', 0,
           (SELECT COUNT(*) FROM TRACKREVIEWS r
            WHERE r.CUSTOMERID NOT IN (SELECT CUSTOMERID FROM CUSTOMER))
    UNION ALL SELECT 11, 'TRACKID values missing from TRACK', 0,
           (SELECT COUNT(*) FROM TRACKREVIEWS r
            WHERE r.TRACKID NOT IN (SELECT TRACKID FROM TRACK))
    UNION ALL SELECT 12, 'Rows missing _SOURCE_FILE or _LOADED_AT', 0,
           (SELECT COUNT(*) FROM RAW_TRACKREVIEWS
            WHERE _SOURCE_FILE IS NULL OR _LOADED_AT IS NULL)
)
SELECT n, check_name, expected, actual,
       IFF(actual = expected, 'PASS', 'FAIL') AS result
FROM checks
ORDER BY n;


-- =====================================================================
-- STEP 6 · Models and tests
-- Run in: Snowsight (the dbt models, run as SQL — see header)
-- =====================================================================
-- Equivalent dbt models in dbt_files:
--   stg_trackreviews.sql, dim_customer.sql, dim_track.sql,
--   fact_track_review.sql, with the tests in schema.yml
--   reproduced as STEP 7.

CREATE DATABASE IF NOT EXISTS ANALYTICS;
CREATE SCHEMA IF NOT EXISTS ANALYTICS.DBT_IMANIYAR_CHINOOK;
USE SCHEMA ANALYTICS.DBT_IMANIYAR_CHINOOK;

-- stg_trackreviews
CREATE OR REPLACE VIEW stg_trackreviews AS
SELECT
    customerid,
    trackid,
    sentiment
FROM RAW.CHINOOK.TRACKREVIEWS;

-- dim_customer · shared · one row per customer
CREATE OR REPLACE TABLE dim_customer AS
SELECT
    MD5(CAST(COALESCE(CAST(c.CustomerId AS VARCHAR),
        '_dbt_utils_surrogate_key_null_') AS VARCHAR))  AS customerkey,
    c.CustomerId    AS customerid,
    c.FirstName     AS firstname,
    c.LastName      AS lastname,
    c.Company       AS company,
    c.Address       AS address,
    c.City          AS city,
    c.State         AS state,
    c.Country       AS country,
    c.PostalCode    AS postalcode,
    c.Phone         AS phone,
    c.Email         AS email,
    c.SupportRepId  AS supportrepid
FROM RAW.CHINOOK.CUSTOMER c;

-- dim_track · shared · one row per track
-- Flattened: track + album + artist + genre + media type collapse
-- into one dimension, because each is one-per-track. Playlist stays
-- separate (many-per-track) and would break this grain if folded in
-- — which is why 05_playlist_composition has its own fact table.
CREATE OR REPLACE TABLE dim_track AS
SELECT
    MD5(CAST(COALESCE(CAST(t.TrackId AS VARCHAR),
        '_dbt_utils_surrogate_key_null_') AS VARCHAR))  AS trackkey,
    t.TrackId       AS trackid,
    t.Name          AS trackname,
    al.Title        AS album,
    a.Name          AS artist,
    m.Name          AS mediatype,
    g.Name          AS genre,
    t.Composer      AS composer,
    t.UnitPrice     AS unitprice,
    t.Milliseconds  AS lengthms,
    t.Bytes         AS sizebytes
FROM RAW.CHINOOK.TRACK t
LEFT JOIN RAW.CHINOOK.MEDIATYPE m  ON t.MediaTypeId = m.MediaTypeId
LEFT JOIN RAW.CHINOOK.GENRE     g  ON t.GenreId     = g.GenreId
LEFT JOIN RAW.CHINOOK.ALBUM     al ON al.AlbumId    = t.AlbumId
LEFT JOIN RAW.CHINOOK.ARTIST    a  ON a.ArtistId    = al.ArtistId;

-- fact_track_review
-- Grain: one row per customer review of a track.
-- Type:  Transaction. likecount and dislikecount are additive.
--
-- No dim_date. The source JSON carries CustomerId, TrackId and
-- sentiment only, so sentiment-over-time is not answerable from this
-- source. A source limitation, documented rather than worked around.
--
-- Inner joins are deliberate: a review whose customer or track is
-- absent from Chinook is a data-quality failure and should drop
-- rather than create an orphan fact row. STEP 7 check 2 proves
-- none do.
CREATE OR REPLACE TABLE fact_track_review AS
SELECT
    MD5(CAST(
        COALESCE(CAST(c.customerid AS VARCHAR), '_dbt_utils_surrogate_key_null_')
        || '-' ||
        COALESCE(CAST(t.trackid AS VARCHAR), '_dbt_utils_surrogate_key_null_')
    AS VARCHAR))                                            AS reviewkey,
    c.customerkey                                           AS customerkey,
    t.trackkey                                              AS trackkey,
    tr.customerid                                           AS customerid,
    tr.trackid                                              AS trackid,
    CASE WHEN tr.sentiment = 'like'    THEN 1 ELSE 0 END    AS likecount,
    CASE WHEN tr.sentiment = 'dislike' THEN 1 ELSE 0 END    AS dislikecount,
    1                                                       AS reviewcount
FROM stg_trackreviews tr
JOIN dim_track    t ON tr.trackid    = t.trackid
JOIN dim_customer c ON tr.customerid = c.customerid;

/* schema.yml tests for fact_track_review, as declared in dbt_files:

  - name: fact_track_review
    description: Transaction; One row per customer review of a track
    data_tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns: [customerid, trackid]
    columns:
      - name: customerkey
        data_tests: [not_null, relationships to dim_customer.customerkey]
      - name: trackkey
        data_tests: [not_null, relationships to dim_track.trackkey]
      - name: likecount
        data_tests: [not_null, accepted_values [0, 1]]
      - name: dislikecount
        data_tests: [not_null, accepted_values [0, 1]]
*/


-- =====================================================================
-- STEP 7 · Verify the star schema (15 checks)
-- Run in: Snowsight
-- =====================================================================

WITH checks AS (
    SELECT 1 AS n, 'fact_track_review row count' AS check_name, 1500 AS expected,
           (SELECT COUNT(*) FROM fact_track_review) AS actual
    UNION ALL SELECT 2, 'Rows lost to the joins (orphan reviews)', 0,
           (SELECT (SELECT COUNT(*) FROM stg_trackreviews)
                 - (SELECT COUNT(*) FROM fact_track_review))
    UNION ALL SELECT 3, 'reviewkey is unique', 0,
           (SELECT COUNT(*) - COUNT(DISTINCT reviewkey) FROM fact_track_review)
    UNION ALL SELECT 4, 'customerid + trackid combination is unique', 0,
           (SELECT COUNT(*) - COUNT(DISTINCT customerid || '-' || trackid)
            FROM fact_track_review)
    UNION ALL SELECT 5, 'customerkey not_null', 0,
           (SELECT COUNT(*) FROM fact_track_review WHERE customerkey IS NULL)
    UNION ALL SELECT 6, 'trackkey not_null', 0,
           (SELECT COUNT(*) FROM fact_track_review WHERE trackkey IS NULL)
    UNION ALL SELECT 7, 'customerkey resolves to dim_customer', 0,
           (SELECT COUNT(*) FROM fact_track_review f
            WHERE f.customerkey NOT IN (SELECT customerkey FROM dim_customer))
    UNION ALL SELECT 8, 'trackkey resolves to dim_track', 0,
           (SELECT COUNT(*) FROM fact_track_review f
            WHERE f.trackkey NOT IN (SELECT trackkey FROM dim_track))
    UNION ALL SELECT 9, 'likecount accepted values 0 or 1', 0,
           (SELECT COUNT(*) FROM fact_track_review WHERE likecount NOT IN (0,1))
    UNION ALL SELECT 10, 'dislikecount accepted values 0 or 1', 0,
           (SELECT COUNT(*) FROM fact_track_review WHERE dislikecount NOT IN (0,1))
    UNION ALL SELECT 11, 'Likes', 954,
           (SELECT SUM(likecount) FROM fact_track_review)
    UNION ALL SELECT 12, 'Dislikes', 546,
           (SELECT SUM(dislikecount) FROM fact_track_review)
    UNION ALL SELECT 13, 'dim_customer customerkey is unique', 0,
           (SELECT COUNT(*) - COUNT(DISTINCT customerkey) FROM dim_customer)
    UNION ALL SELECT 14, 'dim_track trackkey is unique', 0,
           (SELECT COUNT(*) - COUNT(DISTINCT trackkey) FROM dim_track)
    UNION ALL SELECT 15, 'Distinct tracks reviewed', 1154,
           (SELECT COUNT(DISTINCT trackkey) FROM fact_track_review)
)
SELECT n, check_name, expected, actual,
       IFF(actual = expected, 'PASS', 'FAIL') AS result
FROM checks
ORDER BY n;

-- Analytic queries behind the dashboard in STEP 8.

-- Sentiment by genre, genres with enough reviews to be meaningful
SELECT
    dt.genre,
    SUM(f.reviewcount)                                        AS reviews,
    SUM(f.likecount)                                          AS likes,
    ROUND(100.0 * SUM(f.likecount) / SUM(f.reviewcount), 1)   AS pct_positive
FROM fact_track_review f
JOIN dim_track dt ON f.trackkey = dt.trackkey
GROUP BY dt.genre
HAVING SUM(f.reviewcount) >= 20
ORDER BY pct_positive DESC;

-- Sentiment by customer country
SELECT
    dc.country,
    SUM(f.reviewcount)                                        AS reviews,
    ROUND(100.0 * SUM(f.likecount) / SUM(f.reviewcount), 1)   AS pct_positive
FROM fact_track_review f
JOIN dim_customer dc ON f.customerkey = dc.customerkey
GROUP BY dc.country
ORDER BY reviews DESC;

-- Catalogue coverage: only a third of tracks have been reviewed
SELECT
    (SELECT COUNT(*) FROM dim_track)                          AS tracks_total,
    (SELECT COUNT(DISTINCT trackkey) FROM fact_track_review)  AS tracks_reviewed;


-- =====================================================================
-- STEP 8 · Power BI: model, measures and dashboard page
-- Run in: Power BI Desktop
-- =====================================================================
/* Power BI build notes: tables, relationships, page and visuals

   Connection
     Get Data > Snowflake > Import
     Server:    CDWJODG-KQB38161.snowflakecomputing.com
     Warehouse: COMPUTE_WH
     Database:  ANALYTICS   Schema: DBT_IMANIYAR_CHINOOK

   Tables imported
     fact_track_review, dim_customer, dim_track
     (loaded in one model alongside fact_playlist and dim_playlist,
      so both facts share dim_track — conformance made visible)

   Relationships (all many-to-one, single cross-filter)
     fact_track_review[customerkey] -> dim_customer[customerkey]
     fact_track_review[trackkey]    -> dim_track[trackkey]

   Note: genre, artist, album and media type are columns on
   dim_track, not separate tables, so the model view is a true
   three-box star rather than the snowflake the source would give.

   Page: Track Reviews
     KPI strip            Reviews, % Positive, Tracks Reviewed
     Sentiment by Genre   100% stacked bar
                          Y: dim_track[genre]
                          X: Likes and Dislikes
                          Dislikes red, Likes blue
                          filtered to genres with 20+ reviews, so
                          one-review genres do not read as 0% or 100%
*/
/* DAX measures

   Reviews             = SUM(fact_track_review[reviewcount])
   Likes               = SUM(fact_track_review[likecount])
   Dislikes            = SUM(fact_track_review[dislikecount])
   % Positive          = DIVIDE([Likes], [Reviews])
   Tracks Reviewed     = DISTINCTCOUNT(fact_track_review[trackkey])
   Tracks in Catalogue = COUNTROWS(dim_track)
   Review Coverage %   = DIVIDE([Tracks Reviewed], [Tracks in Catalogue])
*/
