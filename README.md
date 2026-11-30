# Minnesota Winter Weather Operations Analytics

SEIS 732 — Data Warehousing

This project uses NOAA weather data to compare extreme cold and snowfall across selected Minnesota stations. I use a BigQuery data warehouse and plan to build a dashboard to support winter preparation and maintenance planning for facilities operations managers.

P0 checked the source and feasibility. P1 defined the daily model and the plan. P2 built Raw and Curated. In P3, I built Serving, checked its counts, and tested a rerun, update, and restore.

## P0 Files

- [Feasibility Report](docs/p0-feasibility.md)
- [BigQuery SQL](sql/00_feasibility.sql)
- [Query Results](evidence/p0-feasibility-results.md)

## P1 Files

- [P1 Plan](docs/p1-plan.md)
- [Model Diagram](docs/model.png)
- [BigQuery SQL](sql/01_source_profile.sql)

## P2 Files

- [P2 Build](docs/p2-build.md)
- [Ingestion SQL](sql/02_ingest.sql)
- [Curation SQL](sql/03_curate.sql)
- [Acceptance SQL](sql/04_acceptance.sql)

## P3 Files

- [Serving SQL](sql/05_serving.sql)
- [Report Check SQL](sql/06_report_check.sql)
- [Rerun, Update, and Restore SQL](sql/07_reliability.sql)
- [Source Change SQL](sql/08_source_change.sql)

P3 explanations and observed results are in the [updated P2 Build](docs/p2-build.md#p3--serving-reliability-quality-and-lineage).

## Data Source

NOAA GHCN-Daily (`bigquery-public-data.ghcn_d`)

Source tables: `ghcnd_2025`, `ghcnd_stations`

[NOAA GHCN-Daily Documentation](https://www.ncei.noaa.gov/pub/data/ghcn/daily/readme.txt)
