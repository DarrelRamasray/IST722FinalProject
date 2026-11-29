-- =====================================================================
-- fact_playlist.sql
-- Location: models/chinook/07_playlist_composition/
-- Design:   fact_playlist sheet, Bus_MatrixV7_simplified.xlsx
-- Grain:    one row per track in a playlist
--
-- Factless fact. The event is a curator placing a track on a playlist;
-- there is no amount, quantity or duration to record. placementcount is
-- always 1 so memberships can be counted and rolled up.
--
-- Playlist is a dimension of its own rather than an attribute of
-- dim_track: a track belongs to many playlists, so folding it in would
-- break dim_track's one-row-per-track grain. That is why the
-- relationship needs a fact table to carry it.
--
-- No date dimension. PlaylistTrack records which tracks are on which
-- playlist but not when they were added.
-- =====================================================================

with stg_playlisttrack as (
    select * from {{ source('chinook', 'playlisttrack') }}
)

select
    pt.playlistid  as playlistid,
    pt.trackid     as trackid,
    pt.playlistid  as playlistkey,
    pt.trackid     as trackkey,
    1              as placementcount

from stg_playlisttrack as pt
