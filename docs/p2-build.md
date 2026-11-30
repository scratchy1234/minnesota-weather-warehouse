## 1. Establish the input and run ingestion

My project is for facilities operations managers who compare winter weather across Minnesota locations. I want to know how often selected stations record extreme cold (TMIN ≤ -20°F) and how often it occurs with measurable snowfall.

In P2, I built the Raw and Curated tables for these questions. I will build Serving in P3.

I used my BigQuery project `data732` in the `US` location, with the datasets `weather_raw` and `weather_curated`. My source was NOAA GHCN-Daily:

- `bigquery-public-data.ghcn_d.ghcnd_2025`, which includes TMIN and SNOW observations from January 1 to December 31, 2025.
- `bigquery-public-data.ghcn_d.ghcnd_stations`, which represents station information, filtered to `state = 'MN'`.

I ran [02_ingest.sql](../sql/02_ingest.sql) to create `raw_weather_2025` and `raw_stations`. One Raw weather row represents one station, date, and element. I kept the source values and quality flags, and added `loaded_at` to record when the data were copied.

| Raw result         | November 7, 2026 |
| ------------------ | ---------------: |
| Minnesota stations |            2,945 |
| TMIN rows          |           59,729 |
| SNOW rows          |          271,567 |
| Total weather rows |          331,296 |

I compared Raw with the current NOAA source and found zero row-count differences for TMIN and SNOW. All 2,945 station IDs were unique.

P0 had 331,368 weather rows, and P1 had 331,435, an increase of 67. P2 had 331,296 rows, which is 139 fewer than P1. I checked the earlier BigQuery job history and found source queries and temporary tables for P0 and P1, but no permanent source snapshot in the jobs I reviewed. I still cannot confirm which records changed. I saved a separate copy of the November 7 P2 Raw data as `data732.weather_raw.raw_weather_2025_p2_backup` for comparison in P3.

## 2. Build Curated at the intended grain

I ran [03_curate.sql](../sql/03_curate.sql) to combine TMIN and SNOW into station-day rows. Then, I excluded values with a nonblank `qflag`, a NULL value, or `-9999`. Missing readings remain NULL, not zero. I also converted TMIN from tenths of degrees Celsius to Fahrenheit, kept SNOW in millimeters, and recorded trace snowfall separately.

The 331,296 Raw weather rows became 290,077 station-day rows. I then used the P1 coverage rule: at least 300 valid paired days in 2025, including 72 in January–March and 49 in November–December. This selected 85 stations.

The fact grain is **one selected station per calendar day**, identified by `station_key` and `date_key`. The station dimension has 85 rows and the date dimension has 365 rows. I also kept calendar days without valid readings so missing data remain visible.

| Curated result      |   Rows |
| ------------------- | -----: |
| Fact station-days   | 31,025 |
| Valid TMIN and SNOW | 30,285 |
| TMIN only           |    233 |
| SNOW only           |    338 |
| Neither measurement |    169 |

These groups total 31,025 rows, or 85 stations × 365 days.

For the field trace, NOAA TMIN `value` and `qflag` were copied into Raw. Curated keeps valid TMIN and calculates `tmin_f = (value / 10) * 9 / 5 + 32`. The field is stored in `fact_station_daily_weather` and will support the P3 cold summary. For the selected stations, both Raw and Fact had 534 extreme-cold days.

## 3. Run and interpret two acceptance checks

I ran two acceptance checks using [04_acceptance.sql](../sql/04_acceptance.sql) after building Curated on November 7.

| Risk and affected result                                       | Check code                   | Expected result and why                                                                | Observed result                                                                | Interpretation or action                          |
| -------------------------------------------------------------- | ---------------------------- | -------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------ | ------------------------------------------------- |
| Duplicate or missing keys could affect daily counts and joins. | Query 1, `04_acceptance.sql` | No duplicate, missing, or unmatched keys; 31,025 fact rows for 85 stations × 365 days. | All key errors = 0; 31,025 fact rows.                                          | Passed. The fact grain and joins matched my plan. |
| Curation could change TMIN or extreme-cold counts.             | Query 2, `04_acceptance.sql` | Raw and Fact should match by station and month, with zero differences.                 | 1,020 groups; 0 mismatches. Both had 30,518 valid TMIN days and 534 cold days. | Passed. The main cold counts were preserved.      |

I also checked how missing SNOW affects the result. All valid TMIN days gave 534 extreme-cold days, but paired TMIN and SNOW days gave 531. Requiring both measurements would exclude 3 valid cold days. Therefore, I will use all valid TMIN days for the main cold question and paired days for the cold-and-snow question, which had 48 days.

Both checks passed, but they do not prove that every NOAA observation is correct. If a future check fails, I will investigate before using the results.

## 4. Make the run reproducible and record the next step

I ran the SQL in this order in BigQuery (`data732`, location `US`):

1. [02_ingest.sql](../sql/02_ingest.sql) — creates the datasets and replaces both Raw tables.
2. [03_curate.sql](../sql/03_curate.sql) — replaces the Curated tables, dimensions, and fact.
3. [04_acceptance.sql](../sql/04_acceptance.sql) — checks the results without changing data.
4. [05_serving.sql](../sql/05_serving.sql) — creates the Serving tables (added in P3).
5. [06_report_check.sql](../sql/06_report_check.sql) — checks Curated against Serving without changing data (added in P3).

The scripts need access to the public NOAA tables and permission to create tables in `data732`. I saved the P2 weather Raw backup before any further reload, because `02_ingest.sql` replaces the Raw tables. I will keep that backup for the P3 source comparison.

These results describe weather stations, not individual facilities. In P3, I will build Serving, check its counts against Curated, and test reruns and the -20°F and -15°F cold definitions. I will also compare the P2 Raw backup with NOAA to see whether new source changes affect the selected stations and results.

I used ChatGPT to help draft the plan and the SQL. I ran the queries in BigQuery and checked the results myself.

## P3 — Serving, reliability, quality, and lineage

### Part 1. Build Serving

I ran [05_serving.sql](../sql/05_serving.sql) in `data732` (`US`) to create `weather_serving.ref_cold_definition` and `weather_serving.serving_station_cold_summary`. Facilities operations managers can use the summary to compare cold conditions at the selected Minnesota stations. One Serving row represents one station and one cold definition version for 2025. There are 85 stations and two versions, so Serving has 170 rows.

| Serving measure | V1 (≤ -20°F) | V2 (≤ -15°F) |
|---|---:|---:|
| Valid TMIN days | 30,518 | 30,518 |
| Extreme cold days | 534 | 982 |
| Cold days with valid paired SNOW | 531 | 976 |
| Cold with measurable snowfall | 48 | 98 |

As planned in P1, I kept both definitions in Serving. V1 still gives 534 extreme cold days, while V2 gives 982, or 448 more, using the same valid TMIN days. I use all valid TMIN days for `extreme_cold_days` and paired TMIN and SNOW days for `cold_paired_days` and `cold_and_snow_days`. These counts represent station-days, not distinct dates or individual facilities.

### Part 2. Report check and field trace

I ran [06_report_check.sql](../sql/06_report_check.sql) to calculate expected Serving measures directly from the Curated daily fact, separately for each station and definition. The expected and observed number of station-definition groups were both 170. I found 0 missing, 0 duplicate, and 0 mismatched groups across the six measures. The comparison checks that the six Serving counts match the Curated counts calculated with the intended thresholds. I compared them by station and definition for the annual summary rather than by station and month as planned in P1.

| Cold count | Expected from Curated | Observed in Serving | Difference |
|---|---:|---:|---:|
| V1 extreme cold days | 534 | 534 | 0 |
| V2 extreme cold days | 982 | 982 | 0 |

For lineage, NOAA TMIN `value` and `qflag` go to Raw. A valid observation is converted from tenths of Celsius to Fahrenheit as `fact_station_daily_weather.tmin_f`. Serving `extreme_cold_days` counts Fact rows with valid TMIN and `tmin_f <= threshold_f`, using V1 or V2 from `ref_cold_definition`. Serving `cold_and_snow_days` also requires valid SNOW, `snow_mm > 0`, and `trace_snow = 0`.

### Part 3. Same-input rerun, update, and restore

I used `data732.weather_raw.raw_weather_2025_p2_backup` and the saved Raw station table as fixed inputs. I compared the weather fields and record counts in the backup with the P2 Raw table, excluding `loaded_at`, and found no differences. I ran the tests in `data732.weather_p3_test` without changing the main tables. The rebuild, update, and restore steps are in [07_reliability.sql](../sql/07_reliability.sql).

With the same input, the full test rebuild selected 85 stations and produced 31,025 Fact rows. Both the original and rerun Serving tables had 170 rows, with 0 original-only and 0 rerun-only rows.

I used `UPDATE` in the test Raw table to change the TMIN `value` for station `USC00210515` on January 3, 2025, from -283 to -300. In a separate station-day check, I observed Curated TMIN change from -18.94°F to -22°F. I expected V1 cold days to increase by one and V2 to stay the same because the original temperature already met the V2 threshold. SNOW was 0 mm, so I expected the cold-with-snow counts to stay the same. The downstream rebuild matched these expectations.

I then restored the Raw value to -283 with another `UPDATE` and reran the downstream steps.

| Measure | Original | Changed | Restored |
|---|---:|---:|---:|
| Raw TMIN value (tenths of °C) | -283 | -300 | -283 |
| V1 extreme cold days | 534 | 535 | 534 |
| V1 cold paired days | 531 | 532 | 531 |
| V1 cold with measurable snowfall | 48 | 48 | 48 |
| V2 extreme cold days | 982 | 982 | 982 |
| V2 cold paired days | 976 | 976 | 976 |
| V2 cold with measurable snowfall | 98 | 98 | 98 |

After restoration, both Serving set comparisons returned 0 different rows. The original results were restored.

### Source change investigation

On November 20, 2026, I compared the November 7 P2 Raw backup with NOAA using the station IDs in the saved `raw_stations` table. The queries are in [08_source_change.sql](../sql/08_source_change.sql). SNOW was unchanged, while TMIN increased by a net 119 rows (59,729 to 59,848). The record comparison found 180 added-side and 61 removed-side TMIN rows, all outside the selected 85 stations. Repeating the eligibility rules gave the same 85 stations, with none newly eligible or no longer eligible. So the observed changes would not affect my results with the same station metadata. I cannot confirm why NOAA changed these records or identify the earlier +67 and -139 row differences record by record without the P0 and P1 snapshots.

### Run notes and limitations

After the five main steps in Section 4, run [07_reliability.sql](../sql/07_reliability.sql) for the test rebuilds and [08_source_change.sql](../sql/08_source_change.sql) for the source comparison. The tests require the P2 weather backup, the saved Raw station table, and the original Serving table. The reliability script writes only to the test dataset, and the source comparison is read-only. Rerunning `02_ingest.sql` may capture newer NOAA data, including station metadata, so keep the P2 inputs unchanged until the tests are complete.

I used ChatGPT to help organize the P3 note and SQL files. I ran the test stages separately in BigQuery and checked their results. I have not run the combined `07_reliability.sql` file in one pass.
