-- =====================================================================
-- playlist_composition.sql · Business process: PLAYLIST COMPOSITION
-- IST 722 Data Warehouse, Fall 2026 · Team DIM Data · Owner: Insha Maniyar
-- Built November 2026 (Milestone 3).
--
-- Depends on: RAW.CHINOOK — the CHINOOK_CSV file format and
--   CHINOOK_STAGE created by the earlier processes, and the TRACK,
--   ALBUM, ARTIST, GENRE and MEDIATYPE tables read by dim_track.
--   The drill-across query at the end also needs
--   04_track_reviews.sql to have run.
-- Simulated data: none. Both source files are real Chinook CSVs
--   from the shared Drive.
-- Star: fact_playlist (one row per track in a playlist; 8,715 rows)
--   with dim_playlist and the shared dim_track.
-- Verified: RAW 8/8 PASS · built as SQL, not dbt · star 13/13 PASS
--
-- Note on the source tables: 01-03 create nine Chinook RAW tables;
--   PLAYLIST and PLAYLISTTRACK are not among them, although
--   sources.yml declares both. STEP 2-4 add them, in the same
--   pattern: same file format, same _SOURCE_FILE / _LOADED_AT
--   lineage columns, same PATTERN and ON_ERROR settings.
--
-- Not built in dbt: dbt Cloud would not persist development
--   credentials on this account, so the models were run as SQL.
--   The MD5 expressions reproduce dbt_utils.generate_surrogate_key
--   exactly, so the keys match the dbt models in dbt_files.
--
-- How to read this file: run each STEP in the tool named in its header.
-- SQL blocks are plain code; CLI, YAML, DAX and Python go inside /* */.
-- =====================================================================


-- =====================================================================
-- STEP 1 · Extract PLAYLIST and PLAYLISTTRACK to CSV
-- Run in: already extracted — shared Drive, CSV Files folder
-- =====================================================================
/* Source: Chinook.dbo.Playlist.csv and Chinook.dbo.PlaylistTrack.csv,
   exported from the school SQL Server with the other nine tables.

   Rename to plain lowercase, one extension only, so the COPY
   patterns in STEP 4 match:
       Chinook.dbo.Playlist.csv      ->  playlist.csv
       Chinook.dbo.PlaylistTrack.csv ->  playlisttrack.csv

   On Windows, turn on View > Show > File name extensions before
   renaming, or the files end up as playlist.csv.csv and the
   COPY silently matches nothing.

   Expected: 18 playlists, 8,715 playlist-track memberships.
*/


-- =====================================================================
-- STEP 2 · Create the RAW tables
-- Run in: Snowsight (role SYSADMIN, warehouse COMPUTE_WH)
-- =====================================================================

USE ROLE SYSADMIN;
USE WAREHOUSE COMPUTE_WH;
USE SCHEMA RAW.CHINOOK;

CREATE OR REPLACE TABLE PLAYLIST (
    PLAYLISTID INT NOT NULL,
    NAME VARCHAR(120),
    _SOURCE_FILE VARCHAR,
    _LOADED_AT TIMESTAMP_LTZ
);

CREATE OR REPLACE TABLE PLAYLISTTRACK (
    PLAYLISTID INT NOT NULL,
    TRACKID INT NOT NULL,
    _SOURCE_FILE VARCHAR,
    _LOADED_AT TIMESTAMP_LTZ
);


-- =====================================================================
-- STEP 3 · Upload the CSV files to the stage
-- Run in: Snowsight upload
-- =====================================================================
/* Catalog Explorer > RAW > CHINOOK > Stages > CHINOOK_STAGE
   > Upload Files > playlist.csv, playlisttrack.csv

   Check the destination reads RAW.CHINOOK / CHINOOK_STAGE before
   uploading; the dialog defaults to another stage.
*/

LIST @CHINOOK_STAGE;

-- Row counts in the staged files before loading (header not counted)
SELECT METADATA$FILENAME AS file_name, COUNT(*) AS data_rows
FROM @CHINOOK_STAGE (FILE_FORMAT => 'RAW.CHINOOK.CHINOOK_CSV') t
WHERE METADATA$FILENAME ILIKE '%playlist%'
GROUP BY METADATA$FILENAME
ORDER BY file_name;


-- =====================================================================
-- STEP 4 · Load the staged files (COPY INTO)
-- Run in: Snowsight
-- =====================================================================
-- One statement at a time. The playlist pattern is anchored with $
-- so it does not also match playlisttrack.csv.

-- PLAYLIST <- playlist.csv (expect 18 rows)
COPY INTO PLAYLIST (
    PLAYLISTID, NAME, _SOURCE_FILE, _LOADED_AT
)
FROM (
    SELECT
        t.$1, t.$2, METADATA$FILENAME, METADATA$START_SCAN_TIME
    FROM @CHINOOK_STAGE t
)
PATTERN = '^(.*/)?playlist[.]csv([.]gz)?$'
FILE_FORMAT = (FORMAT_NAME = 'RAW.CHINOOK.CHINOOK_CSV')
ON_ERROR = 'ABORT_STATEMENT';

-- PLAYLISTTRACK <- playlisttrack.csv (expect 8,715 rows)
COPY INTO PLAYLISTTRACK (
    PLAYLISTID, TRACKID, _SOURCE_FILE, _LOADED_AT
)
FROM (
    SELECT
        t.$1, t.$2, METADATA$FILENAME, METADATA$START_SCAN_TIME
    FROM @CHINOOK_STAGE t
)
PATTERN = '^(.*/)?playlisttrack[.]csv([.]gz)?$'
FILE_FORMAT = (FORMAT_NAME = 'RAW.CHINOOK.CHINOOK_CSV')
ON_ERROR = 'ABORT_STATEMENT';


-- =====================================================================
-- STEP 5 · Verify the RAW tables (8 checks)
-- Run in: Snowsight
-- =====================================================================
-- Checks 5 and 6 confirm the two new tables integrate with the nine
-- already loaded, rather than sitting beside them.

WITH checks AS (
    SELECT 1 AS n, 'PLAYLIST row count' AS check_name, 18 AS expected,
           (SELECT COUNT(*) FROM PLAYLIST) AS actual
    UNION ALL SELECT 2, 'PLAYLISTTRACK row count', 8715,
           (SELECT COUNT(*) FROM PLAYLISTTRACK)
    UNION ALL SELECT 3, 'Duplicate PLAYLISTID in PLAYLIST', 0,
           (SELECT COUNT(*) - COUNT(DISTINCT PLAYLISTID) FROM PLAYLIST)
    UNION ALL SELECT 4, 'Duplicate playlist-track pairs', 0,
           (SELECT COUNT(*) - COUNT(DISTINCT PLAYLISTID || '-' || TRACKID)
            FROM PLAYLISTTRACK)
    UNION ALL SELECT 5, 'PLAYLISTTRACK.PLAYLISTID values missing from PLAYLIST', 0,
           (SELECT COUNT(*) FROM PLAYLISTTRACK pt
            WHERE pt.PLAYLISTID NOT IN (SELECT PLAYLISTID FROM PLAYLIST))
    UNION ALL SELECT 6, 'PLAYLISTTRACK.TRACKID values missing from TRACK', 0,
           (SELECT COUNT(*) FROM PLAYLISTTRACK pt
            WHERE pt.TRACKID NOT IN (SELECT TRACKID FROM TRACK))
    UNION ALL SELECT 7, 'PLAYLIST rows missing lineage columns', 0,
           (SELECT COUNT(*) FROM PLAYLIST
            WHERE _SOURCE_FILE IS NULL OR _LOADED_AT IS NULL)
    UNION ALL SELECT 8, 'PLAYLISTTRACK rows missing lineage columns', 0,
           (SELECT COUNT(*) FROM PLAYLISTTRACK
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
--   stg_playlisttrack.sql, dim_playlist.sql, dim_track.sql,
--   fact_playlist.sql.

CREATE DATABASE IF NOT EXISTS ANALYTICS;
CREATE SCHEMA IF NOT EXISTS ANALYTICS.DBT_IMANIYAR_CHINOOK;
USE SCHEMA ANALYTICS.DBT_IMANIYAR_CHINOOK;

-- stg_playlisttrack
CREATE OR REPLACE VIEW stg_playlisttrack AS
SELECT
    playlistid,
    trackid
FROM RAW.CHINOOK.PLAYLISTTRACK;

-- dim_playlist · one row per playlist
-- Playlist stays its own dimension rather than folding into
-- dim_track: a track belongs to many playlists, so flattening it
-- would break dim_track's one-row-per-track grain. That is exactly
-- why PlaylistTrack is a fact table in its own right.
CREATE OR REPLACE TABLE dim_playlist AS
SELECT
    MD5(CAST(COALESCE(CAST(p.PlaylistId AS VARCHAR),
        '_dbt_utils_surrogate_key_null_') AS VARCHAR))  AS playlistkey,
    p.PlaylistId  AS playlistid,
    p.Name        AS playlistname
FROM RAW.CHINOOK.PLAYLIST p;

-- dim_track · shared with 04_track_reviews and 02_music_sales.
-- CREATE OR REPLACE and identical in both of my scripts, so either
-- runs alone on a clean account and both give the same table.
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

-- fact_playlist
-- Grain: one row per track in a playlist.
-- Type:  Factless. The event is a curator placing a track on a
--        playlist; there is no amount, quantity or duration to
--        record. placementcount is always 1 so memberships can be
--        counted and rolled up.
--
-- No dim_date. PlaylistTrack carries no added-date in the source,
-- so playlist growth over time is not answerable here.
--
-- Inner joins are deliberate, as in fact_track_review: a membership
-- pointing at a missing playlist or track is a data-quality failure
-- and should drop. STEP 7 check 5 proves none do.
CREATE OR REPLACE TABLE fact_playlist AS
SELECT
    MD5(CAST(
        COALESCE(CAST(pt.playlistid AS VARCHAR), '_dbt_utils_surrogate_key_null_')
        || '-' ||
        COALESCE(CAST(pt.trackid AS VARCHAR), '_dbt_utils_surrogate_key_null_')
    AS VARCHAR))                        AS playlisttrackkey,
    pt.playlistid                       AS playlistid,
    pt.trackid                          AS trackid,
    dp.playlistkey                      AS playlistkey,
    dt.trackkey                         AS trackkey,
    1                                   AS placementcount
FROM stg_playlisttrack pt
JOIN dim_playlist dp ON pt.playlistid = dp.playlistid
JOIN dim_track    dt ON pt.trackid    = dt.trackid;

/* schema.yml tests for fact_playlist:

  - name: fact_playlist
    description: Factless; One row per track in a playlist
    data_tests:
      - dbt_utils.unique_combination_of_columns:
          combination_of_columns: [playlistid, trackid]
    columns:
      - name: playlistkey
        data_tests: [not_null, relationships to dim_playlist.playlistkey]
      - name: trackkey
        data_tests: [not_null, relationships to dim_track.trackkey]
      - name: placementcount
        data_tests: [not_null, accepted_values [1]]
*/


-- =====================================================================
-- STEP 7 · Verify the star schema (13 checks)
-- Run in: Snowsight
-- =====================================================================

WITH checks AS (
    SELECT 1 AS n, 'dim_playlist row count' AS check_name, 18 AS expected,
           (SELECT COUNT(*) FROM dim_playlist) AS actual
    UNION ALL SELECT 2, 'dim_playlist playlistkey is unique', 0,
           (SELECT COUNT(*) - COUNT(DISTINCT playlistkey) FROM dim_playlist)
    UNION ALL SELECT 3, 'dim_playlist playlistname not_null', 0,
           (SELECT COUNT(*) FROM dim_playlist WHERE playlistname IS NULL)
    UNION ALL SELECT 4, 'fact_playlist row count', 8715,
           (SELECT COUNT(*) FROM fact_playlist)
    UNION ALL SELECT 5, 'Rows lost to the joins (orphan memberships)', 0,
           (SELECT (SELECT COUNT(*) FROM stg_playlisttrack)
                 - (SELECT COUNT(*) FROM fact_playlist))
    UNION ALL SELECT 6, 'playlisttrackkey is unique', 0,
           (SELECT COUNT(*) - COUNT(DISTINCT playlisttrackkey) FROM fact_playlist)
    UNION ALL SELECT 7, 'playlistid + trackid combination is unique', 0,
           (SELECT COUNT(*) - COUNT(DISTINCT playlistid || '-' || trackid)
            FROM fact_playlist)
    UNION ALL SELECT 8, 'playlistkey not_null', 0,
           (SELECT COUNT(*) FROM fact_playlist WHERE playlistkey IS NULL)
    UNION ALL SELECT 9, 'trackkey not_null', 0,
           (SELECT COUNT(*) FROM fact_playlist WHERE trackkey IS NULL)
    UNION ALL SELECT 10, 'playlistkey resolves to dim_playlist', 0,
           (SELECT COUNT(*) FROM fact_playlist f
            WHERE f.playlistkey NOT IN (SELECT playlistkey FROM dim_playlist))
    UNION ALL SELECT 11, 'trackkey resolves to dim_track', 0,
           (SELECT COUNT(*) FROM fact_playlist f
            WHERE f.trackkey NOT IN (SELECT trackkey FROM dim_track))
    UNION ALL SELECT 12, 'placementcount is always 1', 0,
           (SELECT COUNT(*) FROM fact_playlist WHERE placementcount <> 1)
    -- every track in the catalogue sits on at least one playlist
    UNION ALL SELECT 13, 'Distinct tracks on playlists', 3503,
           (SELECT COUNT(DISTINCT trackkey) FROM fact_playlist)
)
SELECT n, check_name, expected, actual,
       IFF(actual = expected, 'PASS', 'FAIL') AS result
FROM checks
ORDER BY n;

-- Analytic queries behind the dashboard in STEP 8.

-- Playlist size, largest first
SELECT
    dp.playlistname,
    SUM(f.placementcount) AS tracks
FROM fact_playlist f
JOIN dim_playlist dp ON f.playlistkey = dp.playlistkey
GROUP BY dp.playlistname
ORDER BY tracks DESC;

-- Genre mix across playlists
SELECT
    dt.genre,
    SUM(f.placementcount)           AS placements,
    COUNT(DISTINCT f.playlistkey)   AS playlists_appearing_in,
    COUNT(DISTINCT f.trackkey)      AS distinct_tracks
FROM fact_playlist f
JOIN dim_track dt ON f.trackkey = dt.trackkey
GROUP BY dt.genre
ORDER BY placements DESC;

-- Catalogue coverage: everything is shelved, a third is judged
SELECT
    (SELECT COUNT(*) FROM dim_track)                         AS tracks_total,
    (SELECT COUNT(DISTINCT trackkey) FROM fact_playlist)     AS tracks_on_playlists,
    (SELECT COUNT(DISTINCT trackkey) FROM fact_track_review) AS tracks_reviewed;

-- DRILL-ACROSS · sentiment and playlist reach, on the conformed
-- dim_track. The two facts are at different grains and come from
-- different sources (MinIO JSON and Chinook relational), so they
-- cannot be joined directly; each is aggregated to genre on its own
-- and the results compared on the shared dimension.
--
-- Question: are disliked tracks still being carried on playlists?
-- Requires 04_track_reviews.sql to have run.
SELECT
    dt.genre,
    ROUND(100.0 * SUM(r.likecount) / NULLIF(SUM(r.reviewcount), 0), 1) AS pct_positive,
    SUM(r.reviewcount)                                                 AS reviews,
    SUM(p.placementcount)                                              AS playlist_placements
FROM dim_track dt
LEFT JOIN fact_track_review r ON r.trackkey = dt.trackkey
LEFT JOIN fact_playlist     p ON p.trackkey = dt.trackkey
GROUP BY dt.genre
HAVING SUM(r.reviewcount) >= 20
ORDER BY pct_positive;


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
     fact_playlist, dim_playlist, dim_track
     (loaded in the same model as fact_track_review, so the two
      facts share dim_track — the conformance made visible)

   Relationships (all many-to-one, single cross-filter)
     fact_playlist[playlistkey] -> dim_playlist[playlistkey]
     fact_playlist[trackkey]    -> dim_track[trackkey]

   Page: Drill-Across
     Table        dim_track[genre], Reviews, % Positive, Placements
                  sorted by Reviews descending, so the well-sampled
                  genres sit at the top and sample size is visible
                  beside every percentage
     KPI strips   Tracks on Playlists vs Tracks Reviewed
                  (3,503 against 1,154 — everything shelved,
                   a third judged)
                  Tracks in Catalogue, Reviews, Placements
     Text box     states that the two facts come from different
                  sources at different grains and are compared on
                  the conformed dim_track rather than joined

   The two facts appear on one page only because dim_track is
   conformed. Nothing else connects them.
*/
/* DAX measures

   Placements               = SUM(fact_playlist[placementcount])
   Playlists                = DISTINCTCOUNT(fact_playlist[playlistkey])
   Tracks on Playlists      = DISTINCTCOUNT(fact_playlist[trackkey])
   Avg Placements per Track = DIVIDE([Placements], [Tracks on Playlists])
*/
