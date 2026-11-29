# IST 722 Data Warehouse · Team DIM Data

Syracuse University, Fall 2026
Team: Darrel Ramasray, Insha Maniyar, Melanie Thomas.

A Kimball-style data warehouse for the Chinook digital music store. It uses a bus matrix, conformed dimensions and one star schema per business process, built in Snowflake with dbt and reported in Power BI.

**Pipeline:** Chinook (school SQL Server) → CSV → Snowflake `RAW.CHINOOK` → dbt → `ANALYTICS.<dev schema>_CHINOOK` → Power BI

Each developer's dbt credentials build the project into their own schema, so the same models exist as `DBT_DRAMASRAY_CHINOOK`, `DBT_MTHOMAS_CHINOOK` and `DBT_IMANIYAR_CHINOOK`. The dimensions conform because they are built from the same model code, not because they are one physical copy. Each `.pbix` connects to the schema its author built.

## Business processes

| # | Process | Owner | Star schema | Code |
| --- | --- | --- | --- | --- |
| 01 | Employee Hire (salary simulated) | Darrel | `fact_employee` + the shared `dim_employee`, `dim_date` | [employee_hire.sql](business_processes/01_employee_hire/employee_hire.sql) |
| 02 | Music Sales | Darrel | `fact_sale` + `dim_date`, `dim_customer`, `dim_employee`, `dim_invoice`, `dim_track` | [music_sales.sql](business_processes/02_music_sales/music_sales.sql) |
| 03 | Track Playtime (plays simulated) | Darrel | `fact_track_playtime` + `dim_playlist` and the shared `dim_date`, `dim_customer`, `dim_track` | [track_playtime.sql](business_processes/03_track_playtime/track_playtime.sql) |
| 04 | Track Reviews (MinIO JSON) | Insha | `fact_track_review` + the shared `dim_customer`, `dim_track` | [track_reviews.sql](business_processes/04_track_reviews/track_reviews.sql) |
| 05 | Track Catalog | Melanie | `fact_track_catalog` + the shared `dim_track`, `dim_date` | [track_catalog.sql](business_processes/05_track_catalog/track_catalog.sql) |
| 06 | Support Rep Portfolio | Melanie | `fact_rep_portfolio` + the shared `dim_employee`, `dim_date` | [rep_portfolio.sql](business_processes/06_rep_portfolio/rep_portfolio.sql) |
| 07 | Playlist Composition | Insha | `fact_playlist` + `dim_playlist` and the shared `dim_track` | [playlist_composition.sql](business_processes/07_playlist_composition/playlist_composition.sql) |

Each `.sql` file is a complete record of one process, written as 8 steps: extract, create RAW tables, upload, load, verify RAW, dbt models and tests, verify the star, and Power BI. Each step names the tool it runs in.

Processes 05 and 06 add no new source data — they are built from dimensions that already exist in the warehouse. Their STEPS 1 to 5 are inherited from Music Sales rather than repeated, and say so in place. This is the payoff of conformed dimensions: a new business process that reuses existing dimensions costs one fact table, not a new pipeline.

## Verified results (29 November 2026)

| Process | RAW checks | dbt | Star checks | Key figures |
| --- | --- | --- | --- | --- |
| Employee Hire | 11/11 PASS | 1 model, 10 tests | 21/21 PASS | 8 hires, average age at hire 37.9 |
| Music Sales | 52/52 PASS | 6 models, 51 tests | 23/23 PASS | 2,240 sale lines, Total Sales $2,328.60 |
| Track Playtime | 19/19 PASS | 2 models, 18 tests | 20/20 PASS | 2,000 plays, 81.2% completion |
| Track Reviews | 12/12 PASS | 1 model, 11 tests | 15/15 PASS | 1,500 reviews, 63.6% positive, 1,154 of 3,503 tracks reviewed |
| Track Catalog | inherited 52/52 | 1 model, 11 tests | 16/16 PASS | 3,503 tracks per snapshot, Catalog Value $3,680.97 |
| Support Rep Portfolio | inherited 52/52 | 1 model, 9 tests | 16/16 PASS | 3 reps across 60 months, Total Revenue $2,328.60 |
| Playlist Composition | 8/8 PASS | 1 model, 8 tests | 13/13 PASS | 8,715 placements across 18 playlists, every track shelved |
| All together | | `dbt build`: 11 models + 99 tests = 110 PASS | | |

Support Rep Portfolio and Music Sales reach the same $2,328.60 from different grains, by different paths, without ever joining their fact tables. That agreement is the project's strongest evidence that the conformed dimensions resolve consistently.

## Repository layout

```
business_processes/
  01_employee_hire/employee_hire.sql
  01_employee_hire/simulated_data/      employeesalary.csv + generate_employeesalary.py
  02_music_sales/music_sales.sql
  03_track_playtime/track_playtime.sql
  03_track_playtime/simulated_data/     trackplays.csv + generate_trackplays.py
  04_track_reviews/track_reviews.sql
  04_track_reviews/source_data/         customer-track-reviews.json
  05_track_catalog/track_catalog.sql
  06_rep_portfolio/rep_portfolio.sql
  07_playlist_composition/playlist_composition.sql
  _template/process_template.sql        starting point for a new process
dbt/chinook_dw/                         the runnable dbt project
  models/chinook/shared_dimensions/     dim_date, dim_customer, dim_employee, dim_track (conformed)
  models/chinook/01_employee_hire/      fact_employee
  models/chinook/02_music_sales/        fact_sale, dim_invoice
  models/chinook/03_track_playtime/     fact_track_playtime, dim_playlist
  models/chinook/04_track_reviews/      fact_track_review
  models/chinook/05_track_catalog/      fact_track_catalog
  models/chinook/06_rep_portfolio/      fact_rep_portfolio
  models/chinook/07_playlist_composition/  fact_playlist
powerbi/                                theme, every DAX measure, report files
docs/                                   bus matrix workbook, decks, project document
```

## Simulated data

Chinook has no play events and no salaries, so two sources are generated with a fixed seed (722) and labelled as simulated everywhere they appear:

- **`employeesalary.csv`** (8 salaries) draws each salary inside a fixed range for the employee's real job title.
- **`trackplays.csv`** (2,000 plays) uses real customer, playlist and track IDs, and every track played is on its playlist.

The generators are next to each file, so the data can be recreated exactly.

Processes 04, 05, 06 and 07 use no simulated data.

## Conformed dimensions

`dim_date`, `dim_customer`, `dim_track` and `dim_employee` are built once, in `dbt/chinook_dw/models/chinook/shared_dimensions/`, and shared by the fact tables. This is what lets the reports drill across processes:

- hire facts beside sales by employee, through `dim_employee`
- Total Sales beside Play Count by genre, through `dim_track`
- catalog composition beside sales by genre and media type, through `dim_track`
- rep revenue beside sale lines by employee, through `dim_employee`
- sentiment beside playlist reach by genre, through `dim_track`

Drilling across means querying each fact table separately and aligning the answer sets on the shared attributes. Fact tables are never joined to each other on their foreign keys; the cardinality of such a join cannot be controlled and returns incorrect results.

`dim_date` runs from 1 January of the earliest event year to 31 December of a year at least two ahead of the current one: 2002-01-01 to 2028-12-31 today. The forward horizon is required by the two periodic snapshot processes, which stamp rows with the current date and have nothing to join to in a calendar that stops at the last invoice.

`datekey` is an integer `YYYYMMDD` and `full_date` carries the calendar date. The date dimension is the one dimension whose primary key is allowed to carry meaning; `full_date` is what Power BI marks as the date table.

## Security

No private keys, passwords or connection files are stored in this repository, and `.gitignore` blocks them. Snowflake and dbt sign in with key-pair authentication, configured outside the repository.

## Adding a business process (teammates)

1. Copy `business_processes/_template/process_template.sql` to `business_processes/NN_<process_name>/<process_name>.sql`, using the next number.
2. Fill in its 8 steps with the scripts you ran, keeping comments short. If the process adds no new source files, say so in STEPS 1 to 5 rather than leaving them blank.
3. Put any generated data in a `simulated_data/` folder next to it, with its generator.
4. Add your row to the two tables above.
