-- =====================================================================
-- fact_rep_portfolio.sql
-- Location: models/chinook/06_rep_portfolio/
-- Design:  fact_rep_portfolio sheet, 1. Bus_MatrixV7_simplified.xlsx
-- Grain:   one row per support rep per month
--
-- Periodic snapshot, materialized incremental so months already loaded
-- are not rebuilt. unique_key is the grain, so the merge overwrites a
-- month rather than inserting a duplicate set. full_refresh is left
-- available, unlike fact_track_catalog: this table is derived from
-- invoice history that persists, so a rebuild reproduces it exactly.
-- The two-month lookback reprocesses the current and prior month,
-- which are still accumulating invoices.
-- =====================================================================

{{ config(
    materialized = 'incremental',
    unique_key = ['monthdatekey', 'employeeid'],
    incremental_strategy = 'merge'
) }}

with stg_invoice as (
    select * from {{ source('chinook', 'invoice') }}
),

stg_customer as (
    select * from {{ source('chinook', 'customer') }}
)

select
    c.supportrepid                                     as employeeid,
    c.supportrepid                                     as employeekey,
    to_number(to_char(date_trunc('month', i.invoicedate), 'YYYYMMDD'))
                                                       as monthdatekey,
    count(distinct c.customerid)                       as activecustomercount,
    count(i.invoiceid)                                 as invoicecount,
    cast(sum(i.total) as number(21, 2))                as revenue

from stg_invoice as i

-- Inner join loses no rows: Invoice.CustomerId is NOT NULL with an
-- enforced foreign key in the SQL Server source, and every customer
-- has a SupportRepId
inner join stg_customer as c
    on c.customerid = i.customerid

{% if is_incremental() %}
-- Two-month lookback from the newest month already loaded
where i.invoicedate >= dateadd(
        month,
        -2,
        (select to_date(to_char(max(monthdatekey)), 'YYYYMMDD') from {{ this }})
    )
{% endif %}

group by
    c.supportrepid,
    to_number(to_char(date_trunc('month', i.invoicedate), 'YYYYMMDD'))
