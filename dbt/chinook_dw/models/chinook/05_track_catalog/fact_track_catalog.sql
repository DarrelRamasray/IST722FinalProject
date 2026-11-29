-- =====================================================================
-- fact_track_catalog.sql
-- Location: models/chinook/05_track_catalog/
-- Design:  fact_track_catalog sheet, 1. Bus_MatrixV7_simplified.xlsx
-- Grain:   one row per track the company has on record, captured on
--          each update
--
-- Periodic snapshot, so the table APPENDS each capture. The default
-- table materialization would create-or-replace on every run and
-- destroy the previous snapshot, which cannot be rebuilt: the source
-- holds only current values. unique_key is the grain, so a second run
-- on the same day overwrites that day instead of double-counting it,
-- and full_refresh is disabled so the history cannot be dropped.
-- =====================================================================

{{ config(
    materialized = 'incremental',
    unique_key = ['snapshotdatekey', 'trackid'],
    incremental_strategy = 'merge',
    full_refresh = false
) }}

with stg_track as (
    select * from {{ source('chinook', 'track') }}
)

select
    t.trackid                                          as trackid,
    t.trackid                                          as trackkey,
    to_number(to_char(current_date(), 'YYYYMMDD'))     as snapshotdatekey,
    t.unitprice                                        as unitprice,
    t.milliseconds                                     as lengthms,
    t.bytes                                            as sizebytes,
    1                                                  as trackcount

from stg_track as t
