# dbt project: chinook_dw

This one dbt project builds every business process from `RAW.CHINOOK`, grouped so each process's models sit together:

```
models/chinook/
  _chinook__sources.yml        the 13 RAW tables (2 simulated)
  shared_dimensions/           conformed: used by two or more processes
    dim_date  dim_customer  dim_employee  dim_track   + 29 tests
  01_employee_hire/
    fact_employee                                     + 10 tests
  02_music_sales/
    fact_sale  dim_invoice                            + 22 tests
  03_track_playtime/
    fact_track_playtime  dim_playlist                 + 18 tests
  04_track_reviews/
    fact_track_review                                 + 11 tests
  05_track_catalog/
    fact_track_catalog                                + 11 tests
  06_rep_portfolio/
    fact_rep_portfolio                                +  9 tests
  07_playlist_composition/
    fact_playlist                                     +  8 tests
```

- **Which process uses which dimension:**
  - Employee Hire: `dim_date`, `dim_employee`
  - Music Sales: `dim_date`, `dim_customer`, `dim_employee`, `dim_track`, `dim_invoice`
  - Track Playtime: `dim_date`, `dim_customer`, `dim_track`, `dim_playlist`
  - Track Reviews: `dim_customer`, `dim_track`
  - Track Catalog: `dim_date`, `dim_track`
  - Support Rep Portfolio: `dim_date`, `dim_employee`
  - Playlist Composition: `dim_playlist`, `dim_track`
- **Fact models read `source()`, not `ref()`.** Every fact table builds its `stg_` CTEs straight from `RAW.CHINOOK` and derives its dimension keys there, so the dbt lineage graph shows no edge from a fact to a dimension. The star schema relationships are declared and enforced by the `relationships` tests in each process's `_models.yml`, not by the DAG.
- **Processes 05 and 06 add no sources.** Both are built from RAW tables that Music Sales already registered, so `_chinook__sources.yml` is unchanged. A business process that reuses existing dimensions costs one fact table, not a new pipeline.
- **Run:** `dbt build`, which gives 13 models and 118 tests, all passing. `dbt_project.yml` builds every model under `models/chinook` (all subfolders) in `<dev schema>_CHINOOK`, for example `ANALYTICS.DBT_DRAMASRAY_CHINOOK` or `ANALYTICS.DBT_MTHOMAS_CHINOOK` or `ANALYTICS.DBT_IMANIYAR_CHINOOK`. Each developer's credentials build into their own schema, so the dimensions conform through shared model code rather than one physical copy.
- **Two models override the project default of `+materialized: table`.** Both periodic snapshot fact tables are `incremental` with `incremental_strategy = 'merge'`, keyed on their declared grain:
  - `fact_track_catalog` — `snapshotdatekey` + `trackid`. Also sets `full_refresh = false`, so `dbt build --full-refresh` skips it. The catalog snapshot captures state the source overwrites; dropping the table would destroy history that cannot be rebuilt.
  - `fact_rep_portfolio` — `monthdatekey` + `employeeid`. Full refresh stays available, because this table is derived from invoice history that persists. It reprocesses a two-month window on each run, since the current and prior months are still accumulating invoices.
- **`dim_date` is generated, not extracted.** It runs from 1 January of the earliest event year to 31 December of a year at least two ahead of the current one, so the calendar stays ahead of the next snapshot capture. `datekey` is an integer `YYYYMMDD`; `full_date` carries the calendar date for date arithmetic and for Power BI's Mark as date table.
- **dbt platform copy:** the live project is in repository `DarrelRamasray/ist722dbt`, folder `music_sales` (its Milestone 2 name). There, all these files sit in one `models/chinook` folder and the Music Sales and shared-dimension tests are one file, `_chinook__models.yml`. The models, tests and tables are the same; only the folders differ.
