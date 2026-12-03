USE LONDONBURGLARY;
SELECT COUNT(*) FROM borough_level_crime;
SELECT * FROM borough_level_crime;

SELECT COUNT(*)      AS total_rows,
       SUM(MajorText = 'BURGLARY') AS burglary_rows
FROM borough_level_crime;

SELECT SUM(`201101`) AS jan_2011,
       SUM(`202403`) AS mar_2024
FROM borough_level_crime
WHERE MajorText = 'BURGLARY';

DROP TABLE IF EXISTS crime_long;

CREATE TABLE crime_long (
    major_text    VARCHAR(100) NOT NULL,   -- broad crime group, e.g. BURGLARY
    minor_text    VARCHAR(100) NOT NULL,   -- sub-category
    borough_name  VARCHAR(100) NOT NULL,
    month_date    DATE         NOT NULL,   -- first day of the month
    crime_count   INT          NOT NULL,   -- recorded offences in that month
    PRIMARY KEY (major_text, minor_text, borough_name, month_date)
);

SET SESSION group_concat_max_len = 1000000;

SELECT GROUP_CONCAT(
         CONCAT(
           'SELECT MajorText, MinorText, BoroughName, ',
           'STR_TO_DATE(''', COLUMN_NAME, '01'', ''%Y%m%d''), ',
           '`', COLUMN_NAME, '` ',
           'FROM borough_level_crime WHERE MajorText <> ''MajorText'''
         )
         ORDER BY COLUMN_NAME
         SEPARATOR ' UNION ALL '
       )
INTO @month_selects
FROM information_schema.COLUMNS
WHERE TABLE_SCHEMA = DATABASE()
  AND TABLE_NAME   = 'borough_level_crime'
  AND COLUMN_NAME REGEXP '^[0-9]{6}$'; 
  
  SET @insert_sql = CONCAT(
  'INSERT INTO crime_long ',
  '(major_text, minor_text, borough_name, month_date, crime_count) ',
  @month_selects
);

PREPARE unpivot_stmt FROM @insert_sql;
EXECUTE unpivot_stmt;
DEALLOCATE PREPARE unpivot_stmt;

SELECT COUNT(*)                                          AS total_rows,
       COUNT(DISTINCT month_date)                        AS months,
       MIN(month_date)                                   AS first_month,
       MAX(month_date)                                   AS last_month,
       SUM(crime_count)                                  AS all_crime_total,
       SUM(CASE WHEN major_text = 'BURGLARY'
                THEN crime_count END)                    AS burglary_total
FROM crime_long;

SELECT month_date, COUNT(*) AS rows_in_month
FROM crime_long
GROUP BY month_date
HAVING COUNT(*) <> 1092;

SELECT SUM(crime_count) AS burglary_jan_2011
FROM crime_long
WHERE major_text = 'BURGLARY'
  AND month_date = '2011-01-01';
  
  CREATE OR REPLACE VIEW burglary_monthly AS
SELECT borough_name      AS BoroughName,
       month_date        AS MonthStart,
       SUM(crime_count)  AS RecordedBurglaries   -- all burglary subcategories
FROM crime_long
WHERE major_text = 'BURGLARY'
GROUP BY borough_name, month_date;

SELECT COUNT(*)                 AS row_count,
       SUM(RecordedBurglaries)  AS total_burglaries
FROM burglary_monthly;

-- Part B. Winter vs summer, London total, per season year

WITH monthly_totals AS (
    -- one London-wide total per month (all boroughs added together)
    SELECT MonthStart,
           SUM(RecordedBurglaries) AS MonthlyBurglaries
    FROM burglary_monthly
    GROUP BY MonthStart
),
seasonal_months AS (
    -- keep winter and summer months; December moves to next year's winter
    SELECT YEAR(MonthStart) + (MONTH(MonthStart) = 12) AS SeasonYear,
           CASE WHEN MONTH(MonthStart) IN (12, 1, 2) THEN 'Winter'
                ELSE 'Summer'
           END                                       AS Season,
           MonthlyBurglaries,
           DAY(LAST_DAY(MonthStart))                 AS DaysInMonth
    FROM monthly_totals
    WHERE MONTH(MonthStart) IN (12, 1, 2, 6, 7, 8)
)
SELECT SeasonYear,
       Season,
       SUM(MonthlyBurglaries)                               AS TotalBurglaries,
       ROUND(SUM(MonthlyBurglaries) / SUM(DaysInMonth), 2)  AS BurglariesPerDay
FROM seasonal_months
WHERE SeasonYear BETWEEN 2011 AND 2023
GROUP BY SeasonYear, Season
HAVING COUNT(*) = 3            -- complete seasons only (all 3 months present)
ORDER BY SeasonYear, Season;

CREATE OR REPLACE VIEW london_winter_summer AS
WITH monthly_totals AS (
    -- one London-wide total per month
    SELECT MonthStart,
           SUM(RecordedBurglaries) AS MonthlyBurglaries
    FROM burglary_monthly
    GROUP BY MonthStart
),
seasonal_months AS (
    -- winter and summer months only; December moves to next year's winter
    SELECT YEAR(MonthStart) + (MONTH(MonthStart) = 12) AS SeasonYear,
           CASE WHEN MONTH(MonthStart) IN (12, 1, 2) THEN 'Winter'
                ELSE 'Summer'
           END                                       AS Season,
           MonthlyBurglaries,
           DAY(LAST_DAY(MonthStart))                 AS DaysInMonth
    FROM monthly_totals
    WHERE MONTH(MonthStart) IN (12, 1, 2, 6, 7, 8)
),
season_rates AS (
    -- one row per season: burglaries per day (complete seasons only)
    SELECT SeasonYear,
           Season,
           SUM(MonthlyBurglaries) / SUM(DaysInMonth) AS PerDay
    FROM seasonal_months
    WHERE SeasonYear BETWEEN 2011 AND 2023
    GROUP BY SeasonYear, Season
    HAVING COUNT(*) = 3
),
side_by_side AS (
    -- "pivot back": turn the two season rows into two columns
    SELECT SeasonYear,
           MAX(CASE WHEN Season = 'Summer' THEN PerDay END) AS SummerPerDay,
           MAX(CASE WHEN Season = 'Winter' THEN PerDay END) AS WinterPerDay
    FROM season_rates
    GROUP BY SeasonYear
)
SELECT SeasonYear,
       ROUND(SummerPerDay, 2)                                         AS SummerPerDay,
       ROUND(WinterPerDay, 2)                                         AS WinterPerDay,
       ROUND((WinterPerDay - SummerPerDay) / SummerPerDay * 100, 1)   AS WinterUpliftPct,
       CASE WHEN WinterPerDay > SummerPerDay THEN 'Yes' ELSE 'No' END AS WinterHigher,
       CASE WHEN SeasonYear IN (2020, 2021) THEN 'COVID-affected'
            ELSE 'Normal'
       END                                                            AS PeriodFlag
FROM side_by_side;

SELECT *
FROM london_winter_summer
ORDER BY SeasonYear;

SELECT 'All years 2011-2023'         AS Scope,
       COUNT(*)                      AS SeasonYears,
       SUM(WinterHigher = 'Yes')     AS YearsWinterHigher,
       ROUND(AVG(WinterUpliftPct), 1) AS AvgWinterUpliftPct,
       MIN(WinterUpliftPct)          AS MinUpliftPct,
       MAX(WinterUpliftPct)          AS MaxUpliftPct
FROM london_winter_summer

UNION ALL

SELECT 'Excluding COVID (2020-2021)',
       COUNT(*),
       SUM(WinterHigher = 'Yes'),
       ROUND(AVG(WinterUpliftPct), 1),
       MIN(WinterUpliftPct),
       MAX(WinterUpliftPct)
FROM london_winter_summer
WHERE PeriodFlag = 'Normal';

CREATE OR REPLACE VIEW london_monthly_profile AS
WITH monthly_totals AS (
    -- one London-wide total per month, complete calendar years only
    SELECT MonthStart,
           SUM(RecordedBurglaries) AS Burglaries
    FROM burglary_monthly
    WHERE MonthStart BETWEEN '2011-01-01' AND '2023-12-01'
    GROUP BY MonthStart
),
monthly_rates AS (
    SELECT MonthStart,
           YEAR(MonthStart)           AS Yr,
           MONTH(MonthStart)          AS MonthNum,
           Burglaries,
           DAY(LAST_DAY(MonthStart))  AS DaysInMonth
    FROM monthly_totals
),
with_index AS (
    -- each month's rate divided by its own year's average daily rate
    SELECT MonthStart, Yr, MonthNum, Burglaries, DaysInMonth,
           (Burglaries / DaysInMonth)
           / ( SUM(Burglaries)  OVER (PARTITION BY Yr)
             / SUM(DaysInMonth) OVER (PARTITION BY Yr) ) AS SeasonalIndex
    FROM monthly_rates
)
SELECT MonthNum,
       MONTHNAME(MIN(MonthStart))                                  AS MonthName,
       SUM(Burglaries)                                             AS TotalBurglaries,
       SUM(DaysInMonth)                                            AS TotalDays,
       ROUND(SUM(Burglaries) / SUM(DaysInMonth), 2)                AS AvgPerDay,
       ROUND(AVG(SeasonalIndex), 3)                                AS SeasonalIndex,
       ROUND(AVG(CASE WHEN Yr NOT IN (2020, 2021)
                      THEN SeasonalIndex END), 3)                  AS SeasonalIndexExclCOVID
FROM with_index
GROUP BY MonthNum;

-- Check A: expect 12 rows, Jan-Dec.
SELECT *
FROM london_monthly_profile
ORDER BY MonthNum;

-- ---------------------------------------------------------------------
-- Part B. Does burglary jump from October to November?
-- ---------------------------------------------------------------------
WITH monthly_totals AS (
    SELECT MonthStart,
           SUM(RecordedBurglaries) AS Burglaries
    FROM burglary_monthly
    GROUP BY MonthStart
),
per_day AS (
    SELECT MonthStart,
           Burglaries / DAY(LAST_DAY(MonthStart)) AS PerDay
    FROM monthly_totals
),
with_previous AS (
    -- LAG puts the previous month's rate on the same row
    SELECT MonthStart,
           PerDay,
           LAG(PerDay) OVER (ORDER BY MonthStart) AS PrevMonthPerDay
    FROM per_day
)
SELECT YEAR(MonthStart)                                              AS Yr,
       ROUND(PrevMonthPerDay, 1)                                     AS OctPerDay,
       ROUND(PerDay, 1)                                              AS NovPerDay,
       ROUND((PerDay - PrevMonthPerDay) / PrevMonthPerDay * 100, 1)  AS OctToNovChangePct
FROM with_previous
WHERE MONTH(MonthStart) = 11
ORDER BY Yr;

CREATE OR REPLACE VIEW borough_winter_summer AS
WITH seasonal_months AS (
    SELECT BoroughName,
           YEAR(MonthStart) + (MONTH(MonthStart) = 12) AS SeasonYear,
           CASE WHEN MONTH(MonthStart) IN (12, 1, 2) THEN 'Winter'
                ELSE 'Summer'
           END                                       AS Season,
           RecordedBurglaries,
           DAY(LAST_DAY(MonthStart))                 AS DaysInMonth
    FROM burglary_monthly
    WHERE MONTH(MonthStart) IN (12, 1, 2, 6, 7, 8)
      AND BoroughName NOT IN ('Unknown', 'London Heathrow and London City Airports')
),
season_rates AS (
    SELECT BoroughName,
           SeasonYear,
           Season,
           SUM(RecordedBurglaries) / SUM(DaysInMonth) AS PerDay
    FROM seasonal_months
    WHERE SeasonYear BETWEEN 2011 AND 2023
    GROUP BY BoroughName, SeasonYear, Season
    HAVING COUNT(*) = 3                           -- complete seasons only
),
side_by_side AS (
    SELECT BoroughName,
           SeasonYear,
           MAX(CASE WHEN Season = 'Summer' THEN PerDay END) AS SummerPerDay,
           MAX(CASE WHEN Season = 'Winter' THEN PerDay END) AS WinterPerDay
    FROM season_rates
    GROUP BY BoroughName, SeasonYear
)
SELECT BoroughName,
       SeasonYear,
       ROUND(SummerPerDay, 2)                                         AS SummerPerDay,
       ROUND(WinterPerDay, 2)                                         AS WinterPerDay,
       ROUND((WinterPerDay - SummerPerDay) / SummerPerDay * 100, 1)   AS WinterUpliftPct,
       CASE WHEN WinterPerDay > SummerPerDay THEN 'Yes' ELSE 'No' END AS WinterHigher,
       CASE WHEN SeasonYear IN (2020, 2021) THEN 'COVID-affected'
            ELSE 'Normal'
       END                                                            AS PeriodFlag
FROM side_by_side;

-- Check A: expect 416 rows and 32 boroughs.
SELECT COUNT(*)                     AS row_count,
       COUNT(DISTINCT BoroughName)  AS boroughs
FROM borough_winter_summer;

-- ---------------------------------------------------------------------
-- Part B. One row per borough: average uplift, consistency, rank
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW borough_uplift AS
WITH borough_summary AS (
    SELECT BoroughName,
           AVG(WinterUpliftPct)                                    AS AvgUplift,
           AVG(CASE WHEN PeriodFlag = 'Normal'
                    THEN WinterUpliftPct END)                      AS AvgUpliftExclCOVID,
           SUM(WinterHigher = 'Yes')                               AS YearsWinterHigher,
           COUNT(*)                                                AS SeasonYears
    FROM borough_winter_summer
    GROUP BY BoroughName
)
SELECT BoroughName,
       CASE WHEN BoroughName IN ('Camden', 'Hackney', 'Hammersmith and Fulham',
                                 'Haringey', 'Islington', 'Kensington and Chelsea',
                                 'Lambeth', 'Lewisham', 'Newham', 'Southwark',
                                 'Tower Hamlets', 'Wandsworth', 'Westminster')
            THEN 'Inner London'
            ELSE 'Outer London'
       END                                         AS InnerOuter,
       ROUND(AvgUplift, 1)                         AS AvgWinterUpliftPct,
       ROUND(AvgUpliftExclCOVID, 1)                AS AvgUpliftExclCOVIDPct,
       YearsWinterHigher,
       SeasonYears,
       RANK() OVER (ORDER BY AvgUplift DESC)       AS UpliftRank   -- 1 = biggest winter rise
FROM borough_summary;

-- Check B: expect 32 rows; Redbridge rank 1, Hackney rank 32.
SELECT *
FROM borough_uplift
ORDER BY UpliftRank;

-- ---------------------------------------------------------------------
-- Part C. Inner vs Outer London
-- ---------------------------------------------------------------------
SELECT InnerOuter,
       COUNT(*)                         AS Boroughs,
       ROUND(AVG(AvgWinterUpliftPct), 1) AS AvgWinterUpliftPct,
       MIN(AvgWinterUpliftPct)          AS MinUpliftPct,
       MAX(AvgWinterUpliftPct)          AS MaxUpliftPct
FROM borough_uplift
GROUP BY InnerOuter
ORDER BY InnerOuter;

SELECT *
FROM borough_uplift
ORDER BY UpliftRank;

CREATE OR REPLACE VIEW tableau_monthly AS
SELECT BoroughName,
       CASE WHEN BoroughName IN ('Unknown', 'London Heathrow and London City Airports')
                 THEN 'Not a borough'
            WHEN BoroughName IN ('Camden', 'Hackney', 'Hammersmith and Fulham',
                                 'Haringey', 'Islington', 'Kensington and Chelsea',
                                 'Lambeth', 'Lewisham', 'Newham', 'Southwark',
                                 'Tower Hamlets', 'Wandsworth', 'Westminster')
                 THEN 'Inner London'
            ELSE 'Outer London'
       END                                                     AS InnerOuter,
       MonthStart,
       YEAR(MonthStart)                                        AS CalYear,
       MONTH(MonthStart)                                       AS MonthNum,
       CASE WHEN MONTH(MonthStart) IN (12, 1, 2) THEN 'Winter'
            WHEN MONTH(MonthStart) IN (3, 4, 5)  THEN 'Spring'
            WHEN MONTH(MonthStart) IN (6, 7, 8)  THEN 'Summer'
            ELSE 'Autumn'
       END                                                     AS Season,
       YEAR(MonthStart) + (MONTH(MonthStart) = 12)             AS SeasonYear,
       RecordedBurglaries,
       DAY(LAST_DAY(MonthStart))                               AS DaysInMonth,
       ROUND(RecordedBurglaries / DAY(LAST_DAY(MonthStart)), 4) AS BurglariesPerDay,
       CASE WHEN YEAR(MonthStart) IN (2020, 2021) THEN 'COVID-affected'
            ELSE 'Normal'
       END                                                     AS PeriodFlag
FROM burglary_monthly
WHERE MonthStart BETWEEN '2011-01-01' AND '2023-12-01';

-- Check: expect 5304 rows and 953979 burglaries.
SELECT COUNT(*)                AS row_count,
       SUM(RecordedBurglaries) AS total_burglaries
FROM tableau_monthly;

-- ---------------------------------------------------------------------
-- The four exports. Run, then export each result tab to CSV.
-- ---------------------------------------------------------------------

-- Export 1 -> monthly_burglary_by_borough.csv
SELECT * FROM tableau_monthly ORDER BY BoroughName, MonthStart;

-- Export 2 -> winter_vs_summer_by_year.csv
SELECT * FROM london_winter_summer ORDER BY SeasonYear;

-- Export 3 -> borough_winter_uplift.csv
SELECT * FROM borough_uplift ORDER BY UpliftRank;

-- Export 4 -> london_monthly_profile.csv
SELECT * FROM london_monthly_profile ORDER BY MonthNum;

SELECT * FROM tableau_monthly … LIMIT 0, 1000;
SELECT * FROM london_monthly_profile ORDER BY MonthNum LIMIT 0, 1000
