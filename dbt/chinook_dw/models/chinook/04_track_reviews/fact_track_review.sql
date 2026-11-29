-- =====================================================================
-- fact_track_review.sql
-- Location: models/chinook/04_track_reviews/
-- Design:   fact_track_review sheet, Bus_MatrixV7_simplified.xlsx
-- Grain:    one row per customer review of a track
--
-- Transaction fact. The source is the customer review JSON from MinIO,
-- the only semi-structured source in the project.
--
-- No date dimension. The review file carries customer, track and
-- sentiment only, with no timestamp of any kind, so sentiment cannot be
-- trended. That is a limit of the source, not a modelling choice.
--
-- sentiment is split into two additive flags rather than kept as text,
-- so likes and dislikes sum directly and a positive rate is a ratio of
-- the two. reviewcount is always 1 so reviews can be counted alongside.
-- =====================================================================

with stg_trackreviews as (
    select * from {{ source('chinook', 'customer_track_reviews') }}
)

select
    r.customerid                                        as customerid,
    r.trackid                                           as trackid,
    r.customerid                                        as customerkey,
    r.trackid                                           as trackkey,
    case when r.sentiment = 'like'    then 1 else 0 end as likecount,
    case when r.sentiment = 'dislike' then 1 else 0 end as dislikecount,
    1                                                   as reviewcount

from stg_trackreviews as r
