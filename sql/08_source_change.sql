-- Compare the current NOAA source with the P2 Raw backup.
-- Read only. NOAA data can change again.

-- 01. Record differences in count by element
WITH current_counts AS (
  SELECT element, COUNT(*) AS current_rows
  FROM `bigquery-public-data.ghcn_d.ghcnd_2025`
  WHERE date BETWEEN DATE '2025-01-01' AND DATE '2025-12-31'
    AND element IN ('TMIN', 'SNOW')
    AND id IN (SELECT id FROM `data732.weather_raw.raw_stations`)
  GROUP BY element
), backup_counts AS (
  SELECT element, COUNT(*) AS backup_rows
  FROM `data732.weather_raw.raw_weather_2025_p2_backup`
  GROUP BY element
)
SELECT COALESCE(c.element,b.element) AS element,
  b.backup_rows AS p2_backup_rows,
  c.current_rows AS current_noaa_rows,
  COALESCE(c.current_rows,0)-COALESCE(b.backup_rows,0) AS difference,
  CURRENT_TIMESTAMP() AS checked_at
FROM current_counts AS c FULL OUTER JOIN backup_counts AS b
  ON c.element=b.element
ORDER BY element;

-- 02. Count exact record differences, including repeat counts
WITH source_rows AS (
  SELECT id, date, element, value, mflag, qflag,
    COUNT(*) AS row_count
  FROM `bigquery-public-data.ghcn_d.ghcnd_2025`
  WHERE date BETWEEN DATE '2025-01-01' AND DATE '2025-12-31'
    AND element IN ('TMIN','SNOW')
    AND id IN (SELECT id FROM `data732.weather_raw.raw_stations`)
  GROUP BY id, date, element, value, mflag, qflag
), backup_rows AS (
  SELECT id, date, element, value, mflag, qflag,
    COUNT(*) AS row_count
  FROM `data732.weather_raw.raw_weather_2025_p2_backup`
  GROUP BY id, date, element, value, mflag, qflag
), differences AS (
  SELECT COALESCE(s.id,b.id) AS id,
    COALESCE(s.element,b.element) AS element,
    COALESCE(s.row_count,0) AS source_count,
    COALESCE(b.row_count,0) AS backup_count
  FROM source_rows AS s FULL OUTER JOIN backup_rows AS b
    ON s.id=b.id AND s.date=b.date AND s.element=b.element
    AND s.value IS NOT DISTINCT FROM b.value
    AND s.mflag IS NOT DISTINCT FROM b.mflag
    AND s.qflag IS NOT DISTINCT FROM b.qflag
)
SELECT d.element,
  IF(st.station_id IS NULL,'Other stations','Selected 85 stations')
    AS station_group,
  SUM(GREATEST(d.source_count-d.backup_count,0)) AS added_rows,
  SUM(GREATEST(d.backup_count-d.source_count,0)) AS removed_rows,
  SUM(d.source_count-d.backup_count) AS net_difference
FROM differences AS d
LEFT JOIN `data732.weather_curated.dim_station` AS st
  ON d.id=st.station_id
GROUP BY d.element, station_group
ORDER BY d.element, station_group;

-- 03. Check whether the station cohort changes
WITH source_station_days AS (
  SELECT id, date,
    COUNTIF(element='TMIN' AND NULLIF(TRIM(qflag),'') IS NULL
      AND value IS NOT NULL AND value != -9999)>0 AS valid_tmin,
    COUNTIF(element='SNOW' AND NULLIF(TRIM(qflag),'') IS NULL
      AND value IS NOT NULL AND value != -9999)>0 AS valid_snow
  FROM `bigquery-public-data.ghcn_d.ghcnd_2025`
  WHERE date BETWEEN DATE '2025-01-01' AND DATE '2025-12-31'
    AND element IN ('TMIN','SNOW')
    AND id IN (SELECT id FROM `data732.weather_raw.raw_stations`)
  GROUP BY id,date
), current_eligible AS (
  SELECT id FROM source_station_days
  GROUP BY id
  HAVING COUNTIF(valid_tmin AND valid_snow)>=300
    AND COUNTIF(valid_tmin AND valid_snow
      AND date BETWEEN DATE '2025-01-01' AND DATE '2025-03-31')>=72
    AND COUNTIF(valid_tmin AND valid_snow
      AND date BETWEEN DATE '2025-11-01' AND DATE '2025-12-31')>=49
), p2_eligible AS (
  SELECT id FROM `data732.weather_curated.selected_stations`
)
SELECT
  (SELECT COUNT(*) FROM p2_eligible) AS p2_selected_stations,
  (SELECT COUNT(*) FROM current_eligible) AS current_eligible_stations,
  COUNTIF(p.id IS NULL) AS newly_eligible_stations,
  COUNTIF(c.id IS NULL) AS no_longer_eligible_stations
FROM p2_eligible AS p
FULL OUTER JOIN current_eligible AS c USING (id);
