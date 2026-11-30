-- Run after 05_serving.sql. Compare Curated with Serving.
-- 01. Recalculate all six measures for each station and definition
WITH thresholds AS (
  SELECT 'V1' AS definition_code, -20.0 AS threshold_f
  UNION ALL
  SELECT 'V2', -15.0
),
fact_counts AS (
  SELECT
    f.station_key,
    t.definition_code,
    COUNT(*) AS station_days,
    COUNTIF(f.has_valid_tmin) AS valid_tmin_days,
    COUNTIF(f.has_valid_tmin AND f.has_valid_snow) AS paired_days,
    COUNTIF(f.has_valid_tmin
      AND f.tmin_f <= t.threshold_f) AS extreme_cold_days,
    COUNTIF(f.has_valid_tmin AND f.has_valid_snow
      AND f.tmin_f <= t.threshold_f) AS cold_paired_days,
    COUNTIF(f.has_valid_tmin AND f.has_valid_snow
      AND f.tmin_f <= t.threshold_f
      AND f.snow_mm > 0 AND f.trace_snow = 0)
      AS cold_and_snow_days
  FROM `data732.weather_curated.fact_station_daily_weather` AS f
  CROSS JOIN thresholds AS t
  GROUP BY f.station_key, t.definition_code
),
serving_counts AS (
  SELECT
    station_key,
    definition_code,
    COUNT(*) AS group_rows,
    SUM(station_days) AS station_days,
    SUM(valid_tmin_days) AS valid_tmin_days,
    SUM(paired_days) AS paired_days,
    SUM(extreme_cold_days) AS extreme_cold_days,
    SUM(cold_paired_days) AS cold_paired_days,
    SUM(cold_and_snow_days) AS cold_and_snow_days
  FROM `data732.weather_serving.serving_station_cold_summary`
  GROUP BY station_key, definition_code
)
SELECT
  (SELECT COUNT(*) FROM fact_counts) AS expected_groups,
  (SELECT COUNT(*)
   FROM `data732.weather_serving.serving_station_cold_summary`)
    AS serving_rows,
  COUNTIF(f.station_key IS NULL OR s.station_key IS NULL)
    AS missing_groups,
  COUNTIF(s.group_rows > 1) AS duplicate_groups,
  COUNTIF(
    COALESCE(f.station_days, -1) != COALESCE(s.station_days, -1)
    OR COALESCE(f.valid_tmin_days, -1) != COALESCE(s.valid_tmin_days, -1)
    OR COALESCE(f.paired_days, -1) != COALESCE(s.paired_days, -1)
    OR COALESCE(f.extreme_cold_days, -1) != COALESCE(s.extreme_cold_days, -1)
    OR COALESCE(f.cold_paired_days, -1) != COALESCE(s.cold_paired_days, -1)
    OR COALESCE(f.cold_and_snow_days, -1) != COALESCE(s.cold_and_snow_days, -1)
  ) AS mismatched_groups
FROM fact_counts AS f
FULL OUTER JOIN serving_counts AS s
  USING (station_key, definition_code);
