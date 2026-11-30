-- P3 Part 3: same-input rerun, changed input, and restore.

-- 01. Copy the fixed P2 input to test tables
CREATE SCHEMA IF NOT EXISTS `data732.weather_p3_test`
OPTIONS(location = 'US');

CREATE OR REPLACE TABLE
  `data732.weather_p3_test.raw_weather_rerun` AS
SELECT *
FROM `data732.weather_raw.raw_weather_2025_p2_backup`;

CREATE OR REPLACE TABLE
  `data732.weather_p3_test.raw_stations_rerun` AS
SELECT *
FROM `data732.weather_raw.raw_stations`;

CREATE OR REPLACE TABLE
  `data732.weather_p3_test.ref_cold_definition_rerun` AS
SELECT 'V1' AS definition_code, -20.0 AS threshold_f
UNION ALL
SELECT 'V2', -15.0;

-- 02. Rebuild Curated and Serving using the same rules as 03_curate and 05_serving

-- A. Curated station-day
CREATE OR REPLACE TABLE `data732.weather_p3_test.curated_station_day_rerun` AS
SELECT
  id, date,
  MAX(IF(element = 'TMIN' AND is_valid,
    (value / 10.0) * 9.0 / 5.0 + 32.0, NULL)) AS tmin_f,
  MAX(IF(element = 'SNOW' AND is_valid, value, NULL)) AS snow_mm,
  MAX(IF(element = 'SNOW' AND is_valid,
    IF(TRIM(mflag) = 'T', 1, 0), NULL)) AS trace_snow
FROM (
  SELECT *,
    NULLIF(TRIM(qflag), '') IS NULL
      AND value IS NOT NULL AND value != -9999 AS is_valid
  FROM `data732.weather_p3_test.raw_weather_rerun`
)
GROUP BY id, date;

-- B. Reapply P1 station coverage rules
CREATE OR REPLACE TABLE `data732.weather_p3_test.selected_stations_rerun` AS
WITH coverage AS (
  SELECT id,
    COUNTIF(tmin_f IS NOT NULL AND snow_mm IS NOT NULL) AS paired_year,
    COUNTIF(tmin_f IS NOT NULL AND snow_mm IS NOT NULL
      AND date BETWEEN DATE '2025-01-01' AND DATE '2025-03-31')
      AS paired_jan_mar,
    COUNTIF(tmin_f IS NOT NULL AND snow_mm IS NOT NULL
      AND date BETWEEN DATE '2025-11-01' AND DATE '2025-12-31')
      AS paired_nov_dec
  FROM `data732.weather_p3_test.curated_station_day_rerun`
  GROUP BY id
)
SELECT * FROM coverage
WHERE paired_year >= 300
  AND paired_jan_mar >= 72
  AND paired_nov_dec >= 49;

-- C. Station dimension
CREATE OR REPLACE TABLE `data732.weather_p3_test.dim_station_rerun` AS
SELECT ROW_NUMBER() OVER (ORDER BY s.id) AS station_key,
  s.id AS station_id, s.state, s.name AS station_name,
  s.latitude, s.longitude, s.elevation
FROM `data732.weather_p3_test.raw_stations_rerun` AS s
JOIN `data732.weather_p3_test.selected_stations_rerun` AS e
  ON s.id = e.id;

-- D. Date dimension
CREATE OR REPLACE TABLE `data732.weather_p3_test.dim_date_rerun` AS
SELECT CAST(FORMAT_DATE('%Y%m%d', calendar_date) AS INT64) AS date_key,
  calendar_date,
  EXTRACT(YEAR FROM calendar_date) AS calendar_year,
  EXTRACT(MONTH FROM calendar_date) AS calendar_month,
  EXTRACT(MONTH FROM calendar_date) IN (11,12,1,2,3) AS is_winter_month
FROM UNNEST(GENERATE_DATE_ARRAY(
  DATE '2025-01-01', DATE '2025-12-31')) AS calendar_date;

-- E. Daily Fact
CREATE OR REPLACE TABLE
  `data732.weather_p3_test.fact_station_daily_weather_rerun` AS
SELECT s.station_key, d.date_key, d.calendar_date,
  w.tmin_f, w.snow_mm, w.trace_snow,
  w.tmin_f IS NOT NULL AS has_valid_tmin,
  w.snow_mm IS NOT NULL AS has_valid_snow
FROM `data732.weather_p3_test.dim_station_rerun` AS s
CROSS JOIN `data732.weather_p3_test.dim_date_rerun` AS d
LEFT JOIN `data732.weather_p3_test.curated_station_day_rerun` AS w
  ON s.station_id = w.id AND d.calendar_date = w.date;

-- F. Serving summary
CREATE OR REPLACE TABLE
  `data732.weather_p3_test.serving_station_cold_summary_rerun` AS
SELECT c.definition_code, c.threshold_f,
  s.station_key, s.station_id, s.station_name, s.state,
  COUNT(*) AS station_days,
  COUNTIF(f.has_valid_tmin) AS valid_tmin_days,
  COUNTIF(f.has_valid_tmin AND f.has_valid_snow) AS paired_days,
  COUNTIF(f.has_valid_tmin AND f.tmin_f <= c.threshold_f)
    AS extreme_cold_days,
  COUNTIF(f.has_valid_tmin AND f.has_valid_snow
    AND f.tmin_f <= c.threshold_f) AS cold_paired_days,
  COUNTIF(f.has_valid_tmin AND f.has_valid_snow
    AND f.tmin_f <= c.threshold_f
    AND f.snow_mm > 0 AND f.trace_snow = 0) AS cold_and_snow_days
FROM `data732.weather_p3_test.fact_station_daily_weather_rerun` AS f
JOIN `data732.weather_p3_test.dim_station_rerun` AS s
  ON f.station_key = s.station_key
CROSS JOIN `data732.weather_p3_test.ref_cold_definition_rerun` AS c
GROUP BY c.definition_code, c.threshold_f,
  s.station_key, s.station_id, s.station_name, s.state;

-- 03. Compare the same-input Serving rerun with the original
CREATE OR REPLACE TABLE
  `data732.weather_p3_test.serving_baseline` AS
SELECT *
FROM `data732.weather_p3_test.serving_station_cold_summary_rerun`;

WITH original_only AS (
  SELECT *
  FROM `data732.weather_serving.serving_station_cold_summary`
  EXCEPT DISTINCT
  SELECT *
  FROM `data732.weather_p3_test.serving_baseline`
),
rerun_only AS (
  SELECT *
  FROM `data732.weather_p3_test.serving_baseline`
  EXCEPT DISTINCT
  SELECT *
  FROM `data732.weather_serving.serving_station_cold_summary`
)
SELECT
  (SELECT COUNT(*) FROM `data732.weather_p3_test.selected_stations_rerun`)
    AS selected_stations,
  (SELECT COUNT(*) FROM `data732.weather_p3_test.fact_station_daily_weather_rerun`)
    AS fact_rows,
  (SELECT COUNT(*) FROM `data732.weather_serving.serving_station_cold_summary`)
    AS original_serving_rows,
  (SELECT COUNT(*) FROM `data732.weather_p3_test.serving_baseline`)
    AS rerun_serving_rows,
  (SELECT COUNT(*) FROM original_only) AS original_only_rows,
  (SELECT COUNT(*) FROM rerun_only) AS rerun_only_rows;

-- 04. Update one valid TMIN measurement in test Raw
ASSERT (
  SELECT COUNT(*) = 1
  FROM `data732.weather_p3_test.raw_weather_rerun`
  WHERE id = 'USC00210515'
    AND date = DATE '2025-01-03'
    AND element = 'TMIN'
    AND value = -283
    AND NULLIF(TRIM(qflag), '') IS NULL
) AS 'Expected one original TMIN record';

UPDATE `data732.weather_p3_test.raw_weather_rerun`
SET value = -300
WHERE id = 'USC00210515'
  AND date = DATE '2025-01-03'
  AND element = 'TMIN'
  AND value = -283
  AND NULLIF(TRIM(qflag), '') IS NULL;

-- 05. Rebuild Curated and Serving using the same rules as 03_curate and 05_serving

-- A. Curated station-day
CREATE OR REPLACE TABLE `data732.weather_p3_test.curated_station_day_rerun` AS
SELECT
  id, date,
  MAX(IF(element = 'TMIN' AND is_valid,
    (value / 10.0) * 9.0 / 5.0 + 32.0, NULL)) AS tmin_f,
  MAX(IF(element = 'SNOW' AND is_valid, value, NULL)) AS snow_mm,
  MAX(IF(element = 'SNOW' AND is_valid,
    IF(TRIM(mflag) = 'T', 1, 0), NULL)) AS trace_snow
FROM (
  SELECT *,
    NULLIF(TRIM(qflag), '') IS NULL
      AND value IS NOT NULL AND value != -9999 AS is_valid
  FROM `data732.weather_p3_test.raw_weather_rerun`
)
GROUP BY id, date;

-- B. Reapply P1 station coverage rules
CREATE OR REPLACE TABLE `data732.weather_p3_test.selected_stations_rerun` AS
WITH coverage AS (
  SELECT id,
    COUNTIF(tmin_f IS NOT NULL AND snow_mm IS NOT NULL) AS paired_year,
    COUNTIF(tmin_f IS NOT NULL AND snow_mm IS NOT NULL
      AND date BETWEEN DATE '2025-01-01' AND DATE '2025-03-31')
      AS paired_jan_mar,
    COUNTIF(tmin_f IS NOT NULL AND snow_mm IS NOT NULL
      AND date BETWEEN DATE '2025-11-01' AND DATE '2025-12-31')
      AS paired_nov_dec
  FROM `data732.weather_p3_test.curated_station_day_rerun`
  GROUP BY id
)
SELECT * FROM coverage
WHERE paired_year >= 300
  AND paired_jan_mar >= 72
  AND paired_nov_dec >= 49;

-- C. Station dimension
CREATE OR REPLACE TABLE `data732.weather_p3_test.dim_station_rerun` AS
SELECT ROW_NUMBER() OVER (ORDER BY s.id) AS station_key,
  s.id AS station_id, s.state, s.name AS station_name,
  s.latitude, s.longitude, s.elevation
FROM `data732.weather_p3_test.raw_stations_rerun` AS s
JOIN `data732.weather_p3_test.selected_stations_rerun` AS e
  ON s.id = e.id;

-- D. Date dimension
CREATE OR REPLACE TABLE `data732.weather_p3_test.dim_date_rerun` AS
SELECT CAST(FORMAT_DATE('%Y%m%d', calendar_date) AS INT64) AS date_key,
  calendar_date,
  EXTRACT(YEAR FROM calendar_date) AS calendar_year,
  EXTRACT(MONTH FROM calendar_date) AS calendar_month,
  EXTRACT(MONTH FROM calendar_date) IN (11,12,1,2,3) AS is_winter_month
FROM UNNEST(GENERATE_DATE_ARRAY(
  DATE '2025-01-01', DATE '2025-12-31')) AS calendar_date;

-- E. Daily Fact
CREATE OR REPLACE TABLE
  `data732.weather_p3_test.fact_station_daily_weather_rerun` AS
SELECT s.station_key, d.date_key, d.calendar_date,
  w.tmin_f, w.snow_mm, w.trace_snow,
  w.tmin_f IS NOT NULL AS has_valid_tmin,
  w.snow_mm IS NOT NULL AS has_valid_snow
FROM `data732.weather_p3_test.dim_station_rerun` AS s
CROSS JOIN `data732.weather_p3_test.dim_date_rerun` AS d
LEFT JOIN `data732.weather_p3_test.curated_station_day_rerun` AS w
  ON s.station_id = w.id AND d.calendar_date = w.date;

-- F. Serving summary
CREATE OR REPLACE TABLE
  `data732.weather_p3_test.serving_station_cold_summary_rerun` AS
SELECT c.definition_code, c.threshold_f,
  s.station_key, s.station_id, s.station_name, s.state,
  COUNT(*) AS station_days,
  COUNTIF(f.has_valid_tmin) AS valid_tmin_days,
  COUNTIF(f.has_valid_tmin AND f.has_valid_snow) AS paired_days,
  COUNTIF(f.has_valid_tmin AND f.tmin_f <= c.threshold_f)
    AS extreme_cold_days,
  COUNTIF(f.has_valid_tmin AND f.has_valid_snow
    AND f.tmin_f <= c.threshold_f) AS cold_paired_days,
  COUNTIF(f.has_valid_tmin AND f.has_valid_snow
    AND f.tmin_f <= c.threshold_f
    AND f.snow_mm > 0 AND f.trace_snow = 0) AS cold_and_snow_days
FROM `data732.weather_p3_test.fact_station_daily_weather_rerun` AS f
JOIN `data732.weather_p3_test.dim_station_rerun` AS s
  ON f.station_key = s.station_key
CROSS JOIN `data732.weather_p3_test.ref_cold_definition_rerun` AS c
GROUP BY c.definition_code, c.threshold_f,
  s.station_key, s.station_id, s.station_name, s.state;

-- 06. Compare the Serving counts before and after the test update
WITH original AS (
  SELECT
    definition_code,
    SUM(extreme_cold_days) AS cold_days,
    SUM(cold_paired_days) AS paired_cold_days,
    SUM(cold_and_snow_days) AS snow_days
  FROM `data732.weather_p3_test.serving_baseline`
  GROUP BY definition_code
),
changed AS (
  SELECT
    definition_code,
    SUM(extreme_cold_days) AS cold_days,
    SUM(cold_paired_days) AS paired_cold_days,
    SUM(cold_and_snow_days) AS snow_days
  FROM `data732.weather_p3_test.serving_station_cold_summary_rerun`
  GROUP BY definition_code
)
SELECT
  o.definition_code,
  o.cold_days AS original_cold_days,
  c.cold_days AS changed_cold_days,
  c.cold_days - o.cold_days AS cold_difference,
  c.paired_cold_days - o.paired_cold_days AS paired_difference,
  c.snow_days - o.snow_days AS snow_difference
FROM original AS o
JOIN changed AS c
  USING (definition_code)
ORDER BY definition_code;

-- 07. Restore the original value with another UPDATE
ASSERT (
  SELECT COUNT(*) = 1
  FROM `data732.weather_p3_test.raw_weather_rerun`
  WHERE id = 'USC00210515'
    AND date = DATE '2025-01-03'
    AND element = 'TMIN'
    AND value = -300
) AS 'Expected one changed TMIN record';

ASSERT (
  SELECT COUNT(*) = 1
  FROM `data732.weather_raw.raw_weather_2025_p2_backup`
  WHERE id = 'USC00210515'
    AND date = DATE '2025-01-03'
    AND element = 'TMIN'
    AND value = -283
    AND NULLIF(TRIM(qflag), '') IS NULL
) AS 'Original backup record not found';

UPDATE `data732.weather_p3_test.raw_weather_rerun`
SET value = -283
WHERE id = 'USC00210515'
  AND date = DATE '2025-01-03'
  AND element = 'TMIN'
  AND value = -300
  AND NULLIF(TRIM(qflag), '') IS NULL;

-- 08. Rebuild Curated and Serving using the same rules as 03_curate and 05_serving

-- A. Curated station-day
CREATE OR REPLACE TABLE `data732.weather_p3_test.curated_station_day_rerun` AS
SELECT
  id, date,
  MAX(IF(element = 'TMIN' AND is_valid,
    (value / 10.0) * 9.0 / 5.0 + 32.0, NULL)) AS tmin_f,
  MAX(IF(element = 'SNOW' AND is_valid, value, NULL)) AS snow_mm,
  MAX(IF(element = 'SNOW' AND is_valid,
    IF(TRIM(mflag) = 'T', 1, 0), NULL)) AS trace_snow
FROM (
  SELECT *,
    NULLIF(TRIM(qflag), '') IS NULL
      AND value IS NOT NULL AND value != -9999 AS is_valid
  FROM `data732.weather_p3_test.raw_weather_rerun`
)
GROUP BY id, date;

-- B. Reapply P1 station coverage rules
CREATE OR REPLACE TABLE `data732.weather_p3_test.selected_stations_rerun` AS
WITH coverage AS (
  SELECT id,
    COUNTIF(tmin_f IS NOT NULL AND snow_mm IS NOT NULL) AS paired_year,
    COUNTIF(tmin_f IS NOT NULL AND snow_mm IS NOT NULL
      AND date BETWEEN DATE '2025-01-01' AND DATE '2025-03-31')
      AS paired_jan_mar,
    COUNTIF(tmin_f IS NOT NULL AND snow_mm IS NOT NULL
      AND date BETWEEN DATE '2025-11-01' AND DATE '2025-12-31')
      AS paired_nov_dec
  FROM `data732.weather_p3_test.curated_station_day_rerun`
  GROUP BY id
)
SELECT * FROM coverage
WHERE paired_year >= 300
  AND paired_jan_mar >= 72
  AND paired_nov_dec >= 49;

-- C. Station dimension
CREATE OR REPLACE TABLE `data732.weather_p3_test.dim_station_rerun` AS
SELECT ROW_NUMBER() OVER (ORDER BY s.id) AS station_key,
  s.id AS station_id, s.state, s.name AS station_name,
  s.latitude, s.longitude, s.elevation
FROM `data732.weather_p3_test.raw_stations_rerun` AS s
JOIN `data732.weather_p3_test.selected_stations_rerun` AS e
  ON s.id = e.id;

-- D. Date dimension
CREATE OR REPLACE TABLE `data732.weather_p3_test.dim_date_rerun` AS
SELECT CAST(FORMAT_DATE('%Y%m%d', calendar_date) AS INT64) AS date_key,
  calendar_date,
  EXTRACT(YEAR FROM calendar_date) AS calendar_year,
  EXTRACT(MONTH FROM calendar_date) AS calendar_month,
  EXTRACT(MONTH FROM calendar_date) IN (11,12,1,2,3) AS is_winter_month
FROM UNNEST(GENERATE_DATE_ARRAY(
  DATE '2025-01-01', DATE '2025-12-31')) AS calendar_date;

-- E. Daily Fact
CREATE OR REPLACE TABLE
  `data732.weather_p3_test.fact_station_daily_weather_rerun` AS
SELECT s.station_key, d.date_key, d.calendar_date,
  w.tmin_f, w.snow_mm, w.trace_snow,
  w.tmin_f IS NOT NULL AS has_valid_tmin,
  w.snow_mm IS NOT NULL AS has_valid_snow
FROM `data732.weather_p3_test.dim_station_rerun` AS s
CROSS JOIN `data732.weather_p3_test.dim_date_rerun` AS d
LEFT JOIN `data732.weather_p3_test.curated_station_day_rerun` AS w
  ON s.station_id = w.id AND d.calendar_date = w.date;

-- F. Serving summary
CREATE OR REPLACE TABLE
  `data732.weather_p3_test.serving_station_cold_summary_rerun` AS
SELECT c.definition_code, c.threshold_f,
  s.station_key, s.station_id, s.station_name, s.state,
  COUNT(*) AS station_days,
  COUNTIF(f.has_valid_tmin) AS valid_tmin_days,
  COUNTIF(f.has_valid_tmin AND f.has_valid_snow) AS paired_days,
  COUNTIF(f.has_valid_tmin AND f.tmin_f <= c.threshold_f)
    AS extreme_cold_days,
  COUNTIF(f.has_valid_tmin AND f.has_valid_snow
    AND f.tmin_f <= c.threshold_f) AS cold_paired_days,
  COUNTIF(f.has_valid_tmin AND f.has_valid_snow
    AND f.tmin_f <= c.threshold_f
    AND f.snow_mm > 0 AND f.trace_snow = 0) AS cold_and_snow_days
FROM `data732.weather_p3_test.fact_station_daily_weather_rerun` AS f
JOIN `data732.weather_p3_test.dim_station_rerun` AS s
  ON f.station_key = s.station_key
CROSS JOIN `data732.weather_p3_test.ref_cold_definition_rerun` AS c
GROUP BY c.definition_code, c.threshold_f,
  s.station_key, s.station_id, s.station_name, s.state;

-- 09. Compare restored Serving with the baseline, including every row
WITH original_only AS (
  SELECT *
  FROM `data732.weather_p3_test.serving_baseline`
  EXCEPT DISTINCT
  SELECT *
  FROM `data732.weather_p3_test.serving_station_cold_summary_rerun`
),
restored_only AS (
  SELECT *
  FROM `data732.weather_p3_test.serving_station_cold_summary_rerun`
  EXCEPT DISTINCT
  SELECT *
  FROM `data732.weather_p3_test.serving_baseline`
),
original AS (
  SELECT
    definition_code,
    SUM(extreme_cold_days) AS cold_days,
    SUM(cold_paired_days) AS paired_days,
    SUM(cold_and_snow_days) AS snow_days
  FROM `data732.weather_p3_test.serving_baseline`
  GROUP BY definition_code
),
restored AS (
  SELECT
    definition_code,
    SUM(extreme_cold_days) AS cold_days,
    SUM(cold_paired_days) AS paired_days,
    SUM(cold_and_snow_days) AS snow_days
  FROM `data732.weather_p3_test.serving_station_cold_summary_rerun`
  GROUP BY definition_code
)
SELECT
  o.definition_code,
  o.cold_days AS original_cold_days,
  r.cold_days AS restored_cold_days,
  r.cold_days - o.cold_days AS cold_difference,
  r.paired_days - o.paired_days AS paired_difference,
  r.snow_days - o.snow_days AS snow_difference,
  (SELECT COUNT(*) FROM original_only) AS original_only_rows,
  (SELECT COUNT(*) FROM restored_only) AS restored_only_rows
FROM original AS o
JOIN restored AS r
  USING (definition_code)
ORDER BY definition_code;
