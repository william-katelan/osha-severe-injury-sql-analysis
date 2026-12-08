-- ============================================================
-- PART 1: DATA EXPLORATION, CLEANING, AND DATABASE SETUP
-- ============================================================

-- Reset: drops everything derived from sir_raw so the script can be rerun from scratch.
-- Views first, then incident, then the tables it references.
DROP VIEW  IF EXISTS incident_weather;
DROP VIEW  IF EXISTS incident_detail;
DROP TABLE IF EXISTS incident;
DROP TABLE IF EXISTS nature_lookup, body_part_lookup, event_lookup, source_lookup;

--Basic understanding of the data

SELECT *
FROM sir_raw
LIMIT 50;

SELECT id, final_narrative
FROM sir_raw
LIMIT 50;

-- A check to confirm federalstate meaning, I believe that 0 is state,
-- 1 is federal, this aligns with Jurisdictions that have State Plans.
-- (https://www.osha.gov/stateplans/faqs)
-- Was not confirmed in OSHA's data dictionary.

SELECT federalstate, COUNT(*), COUNT(DISTINCT state)
FROM sir_raw
GROUP BY federalstate;

-- Checking for duplicate ids to know if id could be used as the primary key.
-- id can not be used due to duplicate id values.

SELECT id, COUNT(*)
FROM sir_raw
GROUP BY id
HAVING COUNT(*) > 1;

-- Identifying all duplicate id values, shows that all id duplicates were separate 
-- incidents with the same id.

SELECT *
FROM sir_raw
WHERE id IN (
    SELECT id
    FROM sir_raw
    GROUP BY id
    HAVING COUNT(*) > 1
)
ORDER BY id;

-- Counting total rows to compare against the next query. 
-- total_rows = 105,996

SELECT COUNT(*) AS total_rows
FROM sir_raw;

-- Would show duplicate entries by subtracting total_rows from distinct_rows
-- distinct_rows = total rows, no identical entries in the dataset

SELECT COUNT(*) AS distinct_rows
FROM (SELECT DISTINCT * FROM sir_raw) AS unique_rows;

-- Gathering column names to make tables

SELECT column_name
FROM information_schema.columns
WHERE table_name = 'sir_raw';

-- Attempted to create the table and insert the data from sir_raw, errored due to 
-- issues from 84 rows.
-- Trimming space issues, which looks like a common issue, 63 rows now.

SELECT nature, COUNT(DISTINCT TRIM(naturetitle))
FROM sir_raw
GROUP BY nature
HAVING COUNT(DISTINCT TRIM(naturetitle)) > 1;

-- Checking capitalization, no issues.

SELECT nature, COUNT(DISTINCT LOWER(TRIM(naturetitle)))
FROM sir_raw
GROUP BY nature
HAVING COUNT(DISTINCT LOWER(TRIM(naturetitle))) > 1;

-- Looking for potential problems by comparing duplicate natures to nature titles.

SELECT nature, TRIM(naturetitle) AS title, COUNT(*) AS row_count
FROM sir_raw
WHERE nature IN (
  SELECT nature
  FROM sir_raw
  GROUP BY nature
  HAVING COUNT(DISTINCT TRIM(naturetitle)) > 1
)
GROUP BY nature, TRIM(naturetitle)
ORDER BY nature, row_count DESC
LIMIT 30;

-- Using 1230 nature to check if duplicates could be caused by code changes after a 
-- specific date, confirms my suspicion, E.g., title "Sprains, strains, tears, unspecified"
-- was only used between 2016-2018 and
-- "Injuries to internal organs, major blood vessels unspecified" was only used in 2024.

SELECT nature, TRIM(naturetitle) AS title,
       COUNT(*) AS row_count,
       MIN(eventdate) AS first_seen,
       MAX(eventdate) AS last_seen
FROM sir_raw
WHERE nature IN ('1230')
GROUP BY nature, TRIM(naturetitle);

-- A single nature code maps to more than one nature_title (titles changed over time,
-- e.g. code 1230), so the code can't be used as a key. Using it as one could also
-- mislead readers into assuming one code means one title. The original code is still
-- available by joining back with sir_raw.
-- rebuilding the nature table with a generated nature_id.

CREATE TABLE IF NOT EXISTS nature_lookup (
	nature_id SERIAL PRIMARY KEY,
	nature_title TEXT UNIQUE
);

INSERT INTO nature_lookup (nature_title)
SELECT DISTINCT TRIM(naturetitle)
FROM sir_raw
WHERE naturetitle IS NOT NULL;

-- Checking that the table was made correctly.

SELECT COUNT(*) FROM nature_lookup;

SELECT COUNT(DISTINCT TRIM(naturetitle)) FROM sir_raw;

-- checking for empty strings/null, none were found.

SELECT * FROM nature_lookup
WHERE nature_title = '' OR nature_title IS NULL;

-- Two quick visual checks.

SELECT * FROM nature_lookup ORDER BY nature_title;

SELECT * FROM nature_lookup ORDER BY nature_id;

-- Found punctuation issues, identifying issues by removing everything except numbers &
-- letters,shows identical entries. 12 rows with identical names besides punctuation.

SELECT LOWER(REGEXP_REPLACE(nature_title, '[^a-zA-Z0-9]', '', 'g')) AS squished,
       COUNT(*) AS variants,
       STRING_AGG(nature_title, '  |  ') AS titles
FROM nature_lookup
GROUP BY squished
HAVING COUNT(*) > 1;

-- Rebuilding the table to adjust for 12 punctuation rows.

TRUNCATE nature_lookup RESTART IDENTITY;

INSERT INTO nature_lookup (nature_title)
SELECT DISTINCT ON (squished) title
FROM (
  SELECT TRIM(naturetitle) AS title,
         LOWER(REGEXP_REPLACE(naturetitle, '[^a-zA-Z0-9]', '', 'g')) AS squished,
         COUNT(*) AS n
  FROM sir_raw
  WHERE naturetitle IS NOT NULL
  GROUP BY 1, 2
) t
ORDER BY squished, n DESC;

-- Re-checking distinct title counts after cleaning:
-- original: 303 titles
-- current:  291 titles
-- 303 - 291 = 12 titles that were duplicates differing only by punctuation

SELECT COUNT(*) FROM nature_lookup;

-- Another visual check, table completed

SELECT * 
FROM nature_lookup 
ORDER BY nature_title;

-- Checking whether part_of_body / part_of_body_title have the same issues
-- as the nature table.
-- 32 part_of_body codes map to more than one title after trimming;
-- 17 still do after squishing (lowercase, non-alphanumerics removed).
-- Code 21 is checked individually below as an example.

SELECT part_of_body, COUNT(DISTINCT TRIM(part_of_body_title))
FROM sir_raw
GROUP BY part_of_body
HAVING COUNT(DISTINCT TRIM(part_of_body_title)) > 1;
SELECT part_of_body, COUNT(DISTINCT TRIM(part_of_body_title))
FROM sir_raw
GROUP BY part_of_body
HAVING COUNT(DISTINCT TRIM(part_of_body_title)) > 1;

-- Squished check (part_of_body): titles lowercased and stripped of all
-- non-alphanumeric characters before comparing. 17 codes still have more than one title.

SELECT part_of_body,
       COUNT(DISTINCT LOWER(REGEXP_REPLACE(part_of_body_title, '[^a-zA-Z0-9]', '', 'g')))
FROM sir_raw
GROUP BY part_of_body
HAVING COUNT(DISTINCT LOWER(REGEXP_REPLACE(part_of_body_title, '[^a-zA-Z0-9]', '', 'g'))) > 1;

-- Individual check of a duplicated code (part_of_body): code 21.
-- Lists each trimmed title variant with its row count.

SELECT part_of_body,
       TRIM(part_of_body_title) AS title,
       COUNT(*) AS row_count
FROM sir_raw
WHERE part_of_body = '21'
GROUP BY part_of_body, TRIM(part_of_body_title)
ORDER BY row_count DESC;

-- Checking for duplicates, 111 codes with more than one title. (event)

SELECT event, COUNT(DISTINCT TRIM(eventtitle))
FROM sir_raw
GROUP BY event
HAVING COUNT(DISTINCT TRIM(eventtitle)) > 1;

-- Squished check: 97 duplicates(event)

SELECT event,
       COUNT(DISTINCT LOWER(REGEXP_REPLACE(eventtitle, '[^a-zA-Z0-9]', '', 'g')))
FROM sir_raw
GROUP BY event
HAVING COUNT(DISTINCT LOWER(REGEXP_REPLACE(eventtitle, '[^a-zA-Z0-9]', '', 'g'))) > 1;

-- Individual check of a duplicated code: 129. (event)

SELECT event,
       TRIM(eventtitle) AS title,
       COUNT(*) AS row_count
FROM sir_raw
WHERE event = '129'
GROUP BY event, TRIM(eventtitle)
ORDER BY row_count DESC;

-- Checking for duplicates for source, 357 duplicates (source)

SELECT source, COUNT(DISTINCT TRIM(sourcetitle))
FROM sir_raw
GROUP BY source
HAVING COUNT(DISTINCT TRIM(sourcetitle)) > 1;

-- 298 Squished duplicate (source)

SELECT source,
       COUNT(DISTINCT LOWER(REGEXP_REPLACE(sourcetitle, '[^a-zA-Z0-9]', '', 'g')))
FROM sir_raw
GROUP BY source
HAVING COUNT(DISTINCT LOWER(REGEXP_REPLACE(sourcetitle, '[^a-zA-Z0-9]', '', 'g'))) > 1;

-- Individual check of a duplicated source code : code 1121. (source)

SELECT source,
       TRIM(sourcetitle) AS title,
       COUNT(*) AS row_count
FROM sir_raw
WHERE source = '1121' 
GROUP BY source, TRIM(sourcetitle)
ORDER BY row_count DESC;

-- The previous 3 series checks for event, source, and part_of_body show that the codes 
-- do not accurately correspond to titles. They all have the same issue as nature and 
-- can not be used as keys.
-- Creating the part_of_body table.

CREATE TABLE IF NOT EXISTS body_part_lookup (
	body_part_id SERIAL PRIMARY KEY,
	body_part_title TEXT UNIQUE
);

INSERT INTO body_part_lookup (body_part_title)
SELECT DISTINCT ON (squished) title
FROM (
  SELECT TRIM(part_of_body_title) AS title,
         LOWER(REGEXP_REPLACE(part_of_body_title, '[^a-zA-Z0-9]', '', 'g')) AS squished,
         COUNT(*) AS n
  FROM sir_raw
  WHERE part_of_body_title IS NOT NULL
  GROUP BY 1, 2
) t
ORDER BY squished, n DESC;

-- Checking if part of body was successfully inserted

SELECT *
FROM body_part_lookup;

-- Creating the event table.

CREATE TABLE IF NOT EXISTS event_lookup (
	event_id SERIAL PRIMARY KEY,
	event_title TEXT UNIQUE
);

INSERT INTO event_lookup (event_title)
SELECT DISTINCT ON (squished) title
FROM (
  SELECT TRIM(eventtitle) AS title,
         LOWER(REGEXP_REPLACE(eventtitle, '[^a-zA-Z0-9]', '', 'g')) AS squished,
         COUNT(*) AS n
  FROM sir_raw
  WHERE eventtitle IS NOT NULL
  GROUP BY 1, 2
) t
ORDER BY squished, n DESC;

CREATE TABLE IF NOT EXISTS source_lookup (
	source_id SERIAL PRIMARY KEY,
	source_title TEXT UNIQUE
);

-- Checking if source_title and secondary_source_title are pulled from the same group of
-- sources, before inserting, showed 87% overlap, which indicates they are from the same group

SELECT COUNT(DISTINCT TRIM(secondary_source_title)) AS secondary_titles,
       COUNT(DISTINCT CASE
             WHEN TRIM(secondary_source_title) IN
                  (SELECT TRIM(sourcetitle) FROM sir_raw WHERE sourcetitle IS NOT NULL)
             THEN TRIM(secondary_source_title) END) AS also_used_as_main
FROM sir_raw
WHERE secondary_source_title IS NOT NULL;

-- Inserting into source_lookup

INSERT INTO source_lookup (source_title)
SELECT DISTINCT ON (squished) title
FROM (
  SELECT TRIM(raw_title) AS title,
         LOWER(REGEXP_REPLACE(raw_title, '[^a-zA-Z0-9]', '', 'g')) AS squished,
         COUNT(*) AS n
  FROM (
    SELECT sourcetitle AS raw_title FROM sir_raw
    UNION ALL
    SELECT secondary_source_title FROM sir_raw
  ) x
  WHERE raw_title IS NOT NULL
  GROUP BY 1, 2
) t
ORDER BY squished, n DESC;

-- checking if employer has significant duplicates that justify its own table
-- with ~67k distinct_employers and ~106k rows, it does not seem necessary to create its
-- own table, requiring more joins

SELECT COUNT(*) AS total_rows,
       COUNT(DISTINCT UPPER(TRIM(employer))) AS distinct_employers
FROM sir_raw;

-- Checking what data types should be used for specific columns.
-- Hospitalized is a whole number between 0 and 6, likely number of people hospitalized
-- based on comparing to narratives.
-- Could not be confirmed with OSHA data dictionary.

SELECT COUNT(*), hospitalized
FROM sir_raw
GROUP BY hospitalized;

SELECT hospitalized, final_narrative 
FROM sir_raw
LIMIT 50;

SELECT hospitalized, final_narrative 
FROM sir_raw
where hospitalized = '4.00'
LIMIT 50;

-- amputation includes 7 nulls and whole numbers between 0 and 2.
-- I believe 0 means no amputation, 1 or 2 is the number of people who required an amputations
-- based on narratives.
-- Could not be confirmed with the OSHA data dictionary.

SELECT COUNT(*), amputation
FROM sir_raw
GROUP BY amputation;

SELECT amputation, final_narrative 
FROM sir_raw
LIMIT 50;

SELECT amputation, final_narrative 
FROM sir_raw
WHERE amputation = '2.00'
LIMIT 50;

-- loss_of_eye includes 5 nulls.
-- 1 means there was a loss of an eye, 0 means no loss of an eye.
-- Confirmed with OSHA data.

SELECT COUNT(*), loss_of_eye
FROM sir_raw
GROUP BY loss_of_eye;

-- Revisiting address problems. Common issues: the street address is entered
-- in address2 instead of address1, or the parts are split across both columns.
-- Plan: merge address1 and address2 into a single address column in the
-- incident table, so queries and string searches cover every location.

SELECT address1, address2
FROM sir_raw
WHERE NULLIF(TRIM(address2), '') IS NOT NULL;

SELECT address1, address2
FROM sir_raw
WHERE address2 IS not null;

-- Confirming the merge works well, no issues found.

SELECT address1, address2,
  CASE
    WHEN address1 ~ '^\s*-?\d{1,3}\.\d+\s*,?\s*-?\d{1,3}\.\d+'
         THEN NULLIF(TRIM(address2), '')
    ELSE NULLIF(CONCAT_WS(', ', NULLIF(TRIM(address1), ''),
                                NULLIF(TRIM(address2), '')), '')
  END AS address
FROM sir_raw
WHERE NULLIF(TRIM(address2), '') IS NOT NULL
LIMIT 50;

-- Creating the incident table.

CREATE TABLE IF NOT EXISTS incident (
    incident_id SERIAL PRIMARY KEY,
    id TEXT,
    upa TEXT,
    eventdate DATE,
    employer TEXT,
    address TEXT,
    city TEXT,
    state TEXT,
    zip TEXT,
    latitude NUMERIC(9,6),
    longitude NUMERIC(9,6),
    primary_naics TEXT,
    hospitalized SMALLINT,
    amputation SMALLINT,
    loss_of_eye SMALLINT,
    inspection TEXT,
    final_narrative TEXT,
    federalstate SMALLINT CHECK (federalstate IN (0,1)),
    nature_id INTEGER REFERENCES nature_lookup(nature_id),
    body_part_id INTEGER REFERENCES body_part_lookup(body_part_id),
    event_id INTEGER REFERENCES event_lookup(event_id),
    source_id INTEGER REFERENCES source_lookup(source_id),
    secondary_source_id INTEGER REFERENCES source_lookup(source_id)
);

-- A visual check of the table.
-- looks correct.

SELECT *
FROM incident
LIMIT 50;

-- Inserting data to incident

INSERT INTO incident (
    id, upa, eventdate, employer, address, city, state, zip,
    latitude, longitude, primary_naics, hospitalized, amputation,
    loss_of_eye, inspection, final_narrative, federalstate,
    nature_id, body_part_id, event_id, source_id, secondary_source_id
)
SELECT
    r.id,
    r.upa,
    NULLIF(TRIM(r.eventdate), '')::date,
    r.employer,
    CASE
      WHEN r.address1 ~ '^\s*-?\d{1,3}\.\d+\s*,?\s*-?\d{1,3}\.\d+'
           THEN NULLIF(TRIM(r.address2), '')
      ELSE NULLIF(CONCAT_WS(', ', NULLIF(TRIM(r.address1), ''),
                                  NULLIF(TRIM(r.address2), '')), '')
    END,
    r.city,
    r.state,
    r.zip,
    NULLIF(TRIM(r.latitude), '')::numeric(9,6),
    NULLIF(TRIM(r.longitude), '')::numeric(9,6),
    r.primary_naics,
    NULLIF(TRIM(r.hospitalized), '')::numeric::smallint,
    NULLIF(TRIM(r.amputation), '')::numeric::smallint,
    NULLIF(TRIM(r.loss_of_eye), '')::numeric::smallint,
    r.inspection,
    r.final_narrative,
    NULLIF(TRIM(r.federalstate), '')::numeric::smallint,
    n.nature_id,
    b.body_part_id,
    e.event_id,
    s1.source_id,
    s2.source_id
FROM sir_raw r
LEFT JOIN nature_lookup n
  ON LOWER(REGEXP_REPLACE(n.nature_title, '[^a-zA-Z0-9]', '', 'g'))
   = LOWER(REGEXP_REPLACE(r.naturetitle, '[^a-zA-Z0-9]', '', 'g'))
LEFT JOIN body_part_lookup b
  ON LOWER(REGEXP_REPLACE(b.body_part_title, '[^a-zA-Z0-9]', '', 'g'))
   = LOWER(REGEXP_REPLACE(r.part_of_body_title, '[^a-zA-Z0-9]', '', 'g'))
LEFT JOIN event_lookup e
  ON LOWER(REGEXP_REPLACE(e.event_title, '[^a-zA-Z0-9]', '', 'g'))
   = LOWER(REGEXP_REPLACE(r.eventtitle, '[^a-zA-Z0-9]', '', 'g'))
LEFT JOIN source_lookup s1
  ON LOWER(REGEXP_REPLACE(s1.source_title, '[^a-zA-Z0-9]', '', 'g'))
   = LOWER(REGEXP_REPLACE(r.sourcetitle, '[^a-zA-Z0-9]', '', 'g'))
LEFT JOIN source_lookup s2
  ON LOWER(REGEXP_REPLACE(s2.source_title, '[^a-zA-Z0-9]', '', 'g'))
   = LOWER(REGEXP_REPLACE(r.secondary_source_title, '[^a-zA-Z0-9]', '', 'g'));

-- A visual check of the completed table

SELECT *
FROM incident
LIMIT 50;

-- Checking row counts, should be 105,996 (total rows), matches exactly

SELECT COUNT(*) FROM incident;

-- Checking for rows with no lookup match: nature, event, and source each
-- have 1; part_of_body has 0.

SELECT COUNT(*) FILTER (WHERE nature_id IS NULL) AS no_nature,
       COUNT(*) FILTER (WHERE body_part_id IS NULL) AS no_body_part,
       COUNT(*) FILTER (WHERE event_id IS NULL) AS no_event,
       COUNT(*) FILTER (WHERE source_id IS NULL) AS no_source
FROM incident;

-- Comparing if the raw data has the same numbers of empty rows, there exactly the same
-- meaning there's not a failed join.

SELECT COUNT(*) FILTER (WHERE naturetitle IS NULL) AS raw_no_nature,
       COUNT(*) FILTER (WHERE part_of_body_title IS NULL) AS raw_no_body_part,
       COUNT(*) FILTER (WHERE eventtitle IS NULL) AS raw_no_event,
       COUNT(*) FILTER (WHERE sourcetitle IS NULL) AS raw_no_source
FROM sir_raw;

-- All tables are now created, now making decisions about nulls.
-- This shows there are 0 hospitalized nulls, 7 amputations and 5 loss of eye.

SELECT COUNT(*) FILTER (WHERE hospitalized IS NULL) AS null_hospitalized,
       COUNT(*) FILTER (WHERE amputation IS NULL) AS null_amputation,
       COUNT(*) FILTER (WHERE loss_of_eye IS NULL) AS null_loss_of_eye
FROM incident;

-- Comparing injuries and narrative to null amputation to decide what to do with the nulls.
-- Shows a mix, one mentions amputation, some don't align with amputation, leaving these as nulls.

SELECT incident_id, hospitalized, amputation, loss_of_eye, final_narrative
FROM incident
WHERE amputation IS NULL;

-- 2 out of 5 incidents could result in loss of eye, but seem unlikely.
-- comparing my data with an OSHA summary of eye loss based on the same data.
-- OSHA did not count these as eye loss, loss of eye nulls will be treated as 0.

SELECT incident_id, hospitalized, amputation, loss_of_eye, final_narrative
FROM incident
WHERE loss_of_eye IS NULL;

-- Updating incidents to make loss_of_eye nulls to zero.

UPDATE incident
SET loss_of_eye = 0
WHERE loss_of_eye IS NULL;

-- Confirming nulls are out of loss_of_eye, it did get rid of nulls

SELECT COUNT(*)
FROM incident
WHERE loss_of_eye IS NULL;

-- Creating an index for relevant categories

CREATE INDEX IF NOT EXISTS idx_incident_eventdate ON incident (eventdate);
CREATE INDEX IF NOT EXISTS idx_incident_state ON incident (state);
CREATE INDEX IF NOT EXISTS idx_incident_nature ON incident (nature_id);
CREATE INDEX IF NOT EXISTS idx_incident_body_part ON incident (body_part_id);
CREATE INDEX IF NOT EXISTS idx_incident_event ON incident (event_id);
CREATE INDEX IF NOT EXISTS idx_incident_source ON incident (source_id);

-- Creating a view to reduce joins need

CREATE OR REPLACE VIEW incident_detail AS
SELECT i.*, n.nature_title, b.body_part_title, e.event_title, s.source_title
FROM incident i
LEFT JOIN nature_lookup n ON n.nature_id = i.nature_id
LEFT JOIN body_part_lookup b ON b.body_part_id = i.body_part_id
LEFT JOIN event_lookup e ON e.event_id = i.event_id
LEFT JOIN source_lookup s ON s.source_id = i.source_id;

-- Gathering date range (2015-01-01/2025-11-30), Shows 2025 as an incomplete year

SELECT MIN(eventdate) AS first_event, MAX(eventdate) AS last_event
FROM incident;

-- ============================================================
-- PART 2: ANALYSIS
-- Everything above this line is data exploration, cleaning, and
-- database setup. Everything below answers the project's
-- hypotheses and research questions.
-- ============================================================

-- Hypothesis 1: Severe injury reports (hospitalizations and amputations) declined
-- between 2015 and 2024.

-- Scope: The dataset covers January 1, 2015 to November 30, 2025. 2025 is excluded
-- from year-over-year comparisons because it is an incomplete year, but remains in
-- the database. Loss of eye (n = 35) is excluded from trend analysis due to low volume.

-- Limitations:
-- 1. No exposure data. The dataset contains report counts only, with no workforce
--     size or hours-worked figures to use as a denominator. Results describe trends
--     in reported incidents, not injury rates.
-- 2. Counts reflect employer-submitted reports, so changes in reporting compliance
--     could affect trends. Coverage was checked below: 52-56 jurisdictions reported
--     every year from 2015 to 2024, and state-plan reporting was stable.
-- 3. amputation is coded 0/1/2 (2 likely = multiple amputations, unconfirmed in
--     OSHA's data dictionary). amputation_people is within 6 of amputation_incidents
--     every year, so this has a minimal effect.
-- Missing values: Seven records have a null amputation value. They are excluded from
-- amputation counts but still count toward hospitalization totals and serious_incidents
-- when hospitalized > 0.

-- Result: Partially supported. Serious incident reports were about 8% lower in 2024
-- (9,033) than in 2015 (9,822), but the trend was not a steady decline. Reports rose
-- to a peak of 11,156 in 2018, fell about 19% between 2019 and 2020, and have been
-- roughly flat since (8,703-9,109 per year, 2020-2024). Hospitalization incidents fell
-- about 7% and amputation incidents about 10% from 2015 to 2024. Because there is no
-- exposure data, the 2020 drop cannot be attributed to a cause (e.g., reduced work
-- activity during COVID-19 vs. changes in reporting).

SELECT EXTRACT(YEAR FROM eventdate)::int AS year,
       COUNT(*) FILTER (WHERE hospitalized > 0 OR amputation > 0) AS serious_incidents,
       COUNT(*) FILTER (WHERE hospitalized > 0) AS hospitalization_incidents,
       SUM(hospitalized) AS hospitalization_people,
       COUNT(*) FILTER (WHERE amputation > 0)   AS amputation_incidents,
       SUM(amputation)  AS amputation_people
FROM incident
WHERE eventdate >= '2015-01-01'
  AND eventdate <  '2025-01-01'
GROUP BY year
ORDER BY year DESC;

-- Reporting coverage check: I wanted to see whether the number of reporting
-- jurisdictions or the mix of reporting types changed over time, since that could
-- distort year-over-year trends.

-- Result: 52-56 jurisdictions reported in every year from 2015 to 2024, so no year
-- was excluded. Jurisdiction count does not explain the trend: 2018 had the fewest
-- (52) but the most reports. This shows a jurisdiction submitted at least one report,
-- not that it reported for the full year. 2025 is partial (through Nov 30).
-- State-plan reports were about 2-3% of reports each year and did not jump in
-- 2015-2016 (263, 269), so there is no sign of a reporting ramp-up. In 2020 both
-- groups fell by about 20% (state 259 to 206, federal 10,812 to 8,709), so the drop
-- was not specific to one reporting channel.

-- Note: federalstate 0 = state, 1 = federal is my interpretation, not confirmed in
-- OSHA's data dictionary.

SELECT EXTRACT(YEAR FROM eventdate)::int AS year,
       COUNT(*) AS reports,
       COUNT(DISTINCT state) AS states_reporting,
       COUNT(*) FILTER (WHERE federalstate = 0) AS state_plan_reports,
       COUNT(*) FILTER (WHERE federalstate = 1) AS federal_reports
FROM incident
WHERE eventdate >= '2015-01-01' AND eventdate < '2025-01-01'
GROUP BY year
ORDER BY year;

-- Hypothesis 2: The most common types of injury (nature of injury) in severe injury
-- reports differ from year to year.
-- Scope: Events from January 1, 2015 to December 31, 2024. Each year's top 5
-- injury types are ranked by number of reports, with pct_of_year showing each
-- type's share of that year's reports.
-- Result: Not supported. The top injury types were largely the same every year.
-- 1. Fractures were the most common type in every year except 2015, when
--     amputations exceeded fractures by 338 reports (about 3.4% of that year's
--     reports) 
-- 2. Soreness, pain, hurt-nonspecified was third in every year except 2024.
-- 3. Cuts, lacerations was fourth in every year except 2015 and 2024, when it was
--     fifth.
-- 4. Only the fifth-ranked type varied by year.
-- Note: In 2024 amputations were split into two titles ("Amputations, avulsions,
-- enucleations, unspecified" and "Amputations involving bone loss"), which ranked
-- second and third. This is a labeling change, not a real shift in injuries, so
-- 2024 ranks are not directly comparable to earlier years. The two checks below
-- confirm the split and show that total amputation volume did not change.

WITH yearly AS (
  SELECT EXTRACT(YEAR FROM i.eventdate)::int AS year,
         n.nature_title,
         COUNT(*) AS reports
  FROM incident i
  JOIN nature_lookup n ON n.nature_id = i.nature_id
  WHERE i.eventdate >= '2015-01-01'
    AND i.eventdate <  '2025-01-01'
  GROUP BY year, n.nature_title
),
ranked AS (
  SELECT year, nature_title, reports,
         ROUND(100.0 * reports / SUM(reports) OVER (PARTITION BY year), 1) AS pct_of_year,
         RANK() OVER (PARTITION BY year ORDER BY reports DESC) AS rank_in_year
  FROM yearly
)
SELECT year, rank_in_year, nature_title, reports, pct_of_year
FROM ranked
WHERE rank_in_year <= 5
ORDER BY year, rank_in_year;

-- Title change check: the older amputation title last appears in 2023 and the
-- two new titles first appear in 2024.

SELECT n.nature_title,
       MIN(i.eventdate) AS first_seen,
       MAX(i.eventdate) AS last_seen,
       COUNT(*) AS reports
FROM incident i
JOIN nature_lookup n ON n.nature_id = i.nature_id
WHERE n.nature_title ILIKE '%amput%'
   OR n.nature_title ILIKE '%avuls%'
GROUP BY n.nature_title
ORDER BY first_seen;

-- Consistency check: total amputation-related reports (all titles containing
-- "amput") per year, 2015-2024. 2024 is in line with other years, so the split
-- changed the labels, not the volume.

SELECT EXTRACT(YEAR FROM i.eventdate)::int AS year,
       COUNT(*) AS amputation_related_reports
FROM incident i
JOIN nature_lookup n ON n.nature_id = i.nature_id
WHERE n.nature_title ILIKE '%amput%'
GROUP BY year
ORDER BY year;

-- Research question 1: How often do winter weather conditions (ice, snow, sleet, hail)
-- appear in severe injury reports, and when and how do these incidents occur?
-- Method: keyword search of final_narrative for ice, icy, snow, sleet, hail,
-- blizzard, and freezing rain.

-- Narrative check 1: 50 random narratives matching the keywords (all years).
-- 6 of 50 were not weather related (e.g., an employee injured while installing
-- an "ice" machine), so about 88% were true weather reports.

SELECT incident_id, final_narrative
FROM incident
WHERE final_narrative ~* '\y(ice|icy|snow|sleet|hail|blizzard|freezing rain)\y'
ORDER BY random()
LIMIT 50;

-- Creating a view that flags weather reports, to reduce repetition.
-- First exclusions: dry ice, and "ice" followed by machine, maker, cream, skating,
-- rink, cube, chest, or bin.

CREATE OR REPLACE VIEW incident_weather AS
SELECT incident_id, eventdate, event_id, hospitalized, amputation, final_narrative,
       COALESCE(
         REGEXP_REPLACE(final_narrative,
           '\y(dry ice|ice (machine|maker|cream|skating|rink|cube|cubes|chest|bin))\y',
           '', 'gi') ~* '\y(ice|icy|snow|sleet|hail|blizzard|freezing rain)\y',
       false) AS is_weather
FROM incident;

-- Narrative check 2: 50 random narratives with the first exclusions added
-- (2015-2024). 4 were not weather related (an ice auger, an ice sculpture, and
-- two ice guards), so 46 of 50 (92%) were correct.

SELECT incident_id, final_narrative
FROM incident_weather
WHERE is_weather
  AND eventdate >= '2015-01-01' AND eventdate < '2025-01-01'
ORDER BY random()
LIMIT 50;

-- Second exclusions: added augers, sculptures, and guards, and allowed plural
-- forms of the earlier terms.

CREATE OR REPLACE VIEW incident_weather AS
SELECT incident_id, eventdate, event_id, hospitalized, amputation, final_narrative,
       COALESCE(
         REGEXP_REPLACE(final_narrative,
           '\y(dry ice|ice (machines?|makers?|cream|skating|rinks?|cubes?|chests?|bins?|augers?|sculptures?|guards?))\y',
           '', 'gi') ~* '\y(ice|icy|snow|sleet|hail|blizzard|freezing rain)\y',
       false) AS is_weather
FROM incident;

-- Narrative check 3: 50 random narratives with both sets of exclusions added
-- (2015-2024). 2 were not weather related (ice as a material, e.g., cutting "ice"
-- on a bandsaw), so 48 of 50 (96%) were correct. This sample is independent of
-- the one used to build the second exclusions. With n = 50 the figure is
-- approximate.

SELECT incident_id, final_narrative
FROM incident_weather
WHERE is_weather
  AND eventdate >= '2015-01-01' AND eventdate < '2025-01-01'
ORDER BY random()
LIMIT 50;

-- How often: 2178 of 97,284 reports (2.24%) matched the weather keywords. This is an
-- estimate: precision was about 96% in check 3, but terms not searched (e.g.,
-- frost, slush) are missed.

SELECT COUNT(*) AS all_reports,
       COUNT(*) FILTER (WHERE is_weather) AS winter_weather_reports,
       ROUND(100.0 * COUNT(*) FILTER (WHERE is_weather) / COUNT(*), 2) AS pct_winter_weather
FROM incident_weather
WHERE eventdate >= '2015-01-01' AND eventdate < '2025-01-01';

-- When: weather reports by month. pct_weather is the share of that month's
-- reports. January was highest (8.3% of January reports) and August lowest
-- (under 0.1%).

SELECT EXTRACT(MONTH FROM eventdate)::int AS month,
       COUNT(*) AS all_reports,
       COUNT(*) FILTER (WHERE is_weather) AS weather_reports,
       ROUND(100.0 * COUNT(*) FILTER (WHERE is_weather) / COUNT(*), 1) AS pct_weather
FROM incident_weather
WHERE eventdate >= '2015-01-01' AND eventdate < '2025-01-01'
GROUP BY month
ORDER BY month;

-- How: 10 most common event types among weather reports (percentages are shares
-- of weather reports). 8 of the 10 were slips or falls, together 86.5% of weather
-- reports. The other two were "Multiple types of overexertion involving outside
-- sources" (1.1%) and "Caught in running equipment or machinery during
-- maintenance, cleaning" (0.6%).

SELECT e.event_title,
       COUNT(*) AS weather_reports,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_of_weather_reports
FROM incident_weather w
JOIN event_lookup e ON e.event_id = w.event_id
WHERE w.is_weather
  AND w.eventdate >= '2015-01-01' AND w.eventdate < '2025-01-01'
GROUP BY e.event_title
ORDER BY weather_reports DESC
LIMIT 10;

-- Result: Winter weather keywords appear in about 2.24% of severe injury reports
-- (2015-2024). Reports peak in winter (January: 8.3% of that month's reports)
-- and nearly disappear in summer. Most weather-related incidents are slips and
-- falls. Based on keyword matching of narratives, so counts are approximate.

-- Research question 2: For each state, which type of incident (event type) occurs
-- more frequently than in other states?
-- Method: for each state and event type, compare the event type's share of that
-- state's reports with its share of all other states' reports
-- (times_more_common = state_pct / other_states_pct). Each state's top event type
-- is reported. Events from 2015-2024.

-- Reporting years check: number of years (2015-2024) each jurisdiction appears in
-- the data. Fewer than 10 years: Northern Mariana Islands and Vermont (6),
-- American Samoa and Puerto Rico (7), Virgin Islands (8), Iowa and Utah (9). All
-- others appear in all 10 years. A missing year means no reports in the data, which
-- could be a reporting gap or simply no events (more likely for small Territories).

SELECT state,
       COUNT(DISTINCT EXTRACT(YEAR FROM eventdate)::int) AS years_reporting,
       COUNT(*) AS reports
FROM incident
WHERE eventdate >= '2015-01-01' AND eventdate < '2025-01-01'
GROUP BY state
ORDER BY years_reporting, reports;

-- Jurisdiction check: 56 distinct state values, which matches the number of
-- states and Territories expected in the dataset. LENGTH helps catch stray
-- whitespace or variant spellings.

SELECT DISTINCT state, LENGTH(state) FROM incident ORDER BY state;

-- Exclusion check: 7 jurisdictions had no event type with 5 or more reports
-- (2015-2024), so they cannot appear in the comparison below. They are listed in
-- this query's output.

SELECT state, SUM(n) AS reports, MAX(n) AS largest_event_count
FROM (
  SELECT state, event_title, COUNT(*) AS n
  FROM incident_detail
  WHERE eventdate >= '2015-01-01' AND eventdate < '2025-01-01'
    AND event_title IS NOT NULL
  GROUP BY state, event_title
) c
GROUP BY state
HAVING MAX(n) < 5
ORDER BY largest_event_count;

-- Comparison: each state's most over-represented event type.
-- Only event types with at least 5 reports in a state are considered, and event
-- types that occur in only one state are skipped (no other-states share to compare).
-- Evidence tiers by report count: stronger (20+), moderate (10-19), weak (5-9).
-- Event types with 20+ reports are ranked first, so a state only gets a moderate or
-- weak pick if it has no event type with 20+ reports.
-- Ratios are not comparable across tiers. Event types with 20+ reports tend to be
-- common nationally, so their ratios are small (highest stronger: 4.95), while rare
-- event types can reach very large ratios from small counts (highest moderate:
-- 77.33, Washington, 13 of 157 reports).
-- Limitations:
--   * Descriptive only, with no significance testing, so the top ratio is partly
--     chance, especially at small n.
--   * Report totals vary a lot by jurisdiction (Florida 10,624; Washington 157;
--     Iowa 33), so small states have much less stable results.
--   * Event titles may have changed over the period (as with nature titles in
--     2024), which was not checked here.
--   * "Nonclassifiable" is the top type for Massachusetts and New Mexico. That
--     shows the category is common there, not what kind of incident occurs.

WITH counts AS (
  SELECT state, event_title, COUNT(*) AS n
  FROM incident_detail
  WHERE eventdate >= '2015-01-01' AND eventdate < '2025-01-01'
    AND event_title IS NOT NULL
  GROUP BY state, event_title
),
totals AS (
  SELECT state, event_title, n,
         SUM(n) OVER (PARTITION BY state)       AS state_total,
         SUM(n) OVER (PARTITION BY event_title) AS event_total,
         SUM(n) OVER ()                         AS grand_total
  FROM counts
),
compared AS (
  SELECT state, event_title, n, state_total,
         100.0 * n / state_total AS state_pct,
         100.0 * (event_total - n) / (grand_total - state_total) AS other_states_pct
  FROM totals
  WHERE n >= 5
    AND event_total > n
),
ranked AS (
  SELECT state, event_title, n, state_total,
         ROUND(state_pct, 2) AS state_pct,
         ROUND(other_states_pct, 2) AS other_states_pct,
         ROUND(state_pct / other_states_pct, 2) AS times_more_common,
         ROW_NUMBER() OVER (PARTITION BY state
                            ORDER BY (n >= 20) DESC,
                                     state_pct / other_states_pct DESC,
                                     n DESC) AS rk
  FROM compared
)
SELECT state, event_title, n, state_total, state_pct, other_states_pct, times_more_common,
       CASE WHEN n >= 20 THEN 'stronger (20+ reports)'
            WHEN n >= 10 THEN 'moderate (10-19)'
            ELSE 'weak (under 10)' END AS evidence
FROM ranked
WHERE rk = 1
ORDER BY (n >= 20) DESC, (n >= 10) DESC, times_more_common DESC;

-- Result: 49 jurisdictions had enough reports to compare. 32 had a top event type
-- with stronger evidence (20+ reports), 4 moderate, and 13 weak. Examples: Florida
-- had outdoor heat exposure 4.25 times more common than in other states (50 of
-- 10,624 reports), Texas had stings and venomous bites 2.74 times more common
-- (83 of 15,976), and North Dakota had ignition of vapors, gases, or liquids 4.95
-- times more common (22 of 890). Several patterns fit regional conditions: heat
-- exposure was the top type in six jurisdictions (Florida, Arkansas, Nevada, Utah,
-- Kentucky, Maryland), and slips on the same level were the top type in several
-- northern states (South Dakota, Montana, Minnesota, Michigan, Iowa), which is
-- consistent with winter conditions, though this query does not test for weather.
-- Results describe differences in reported incidents, not injury risk.
