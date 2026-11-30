-- Run after 03_curate.sql. Rebuilding replaces Serving tables.
-- Project: data732; location: US

-- 01. Create the Serving dataset
CREATE SCHEMA IF NOT EXISTS `data732.weather_serving`
OPTIONS(location = 'US');

-- 02. Preserve both cold definitions
CREATE OR REPLACE TABLE `data732.weather_serving.ref_cold_definition` AS
SELECT 'V1' AS definition_code, -20.0 AS threshold_f
UNION ALL
SELECT 'V2', -15.0;

-- 03. Summarize by selected station and cold definition
CREATE OR REPLACE TABLE
  `data732.weather_serving.serving_station_cold_summary` AS
SELECT
  c.definition_code,
  c.threshold_f,
  s.station_key,
  s.station_id,
  s.station_name,
  s.state,
  COUNT(*) AS station_days,
  COUNTIF(f.has_valid_tmin) AS valid_tmin_days,
  COUNTIF(f.has_valid_tmin AND f.has_valid_snow) AS paired_days,
  COUNTIF(f.has_valid_tmin
    AND f.tmin_f <= c.threshold_f) AS extreme_cold_days,
  COUNTIF(f.has_valid_tmin AND f.has_valid_snow
    AND f.tmin_f <= c.threshold_f) AS cold_paired_days,
  COUNTIF(f.has_valid_tmin AND f.has_valid_snow
    AND f.tmin_f <= c.threshold_f
    AND f.snow_mm > 0 AND f.trace_snow = 0)
    AS cold_and_snow_days
FROM `data732.weather_curated.fact_station_daily_weather` AS f
JOIN `data732.weather_curated.dim_station` AS s
  ON f.station_key = s.station_key
CROSS JOIN `data732.weather_serving.ref_cold_definition` AS c
GROUP BY
  c.definition_code, c.threshold_f,
  s.station_key, s.station_id, s.station_name, s.state;

-- 04. Check Serving totals
SELECT
  definition_code,
  threshold_f,
  COUNT(*) AS station_count,
  SUM(valid_tmin_days) AS valid_tmin_days,
  SUM(extreme_cold_days) AS extreme_cold_days,
  SUM(cold_paired_days) AS cold_paired_days,
  SUM(cold_and_snow_days) AS cold_and_snow_days
FROM `data732.weather_serving.serving_station_cold_summary`
GROUP BY definition_code, threshold_f
ORDER BY definition_code;
