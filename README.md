# OSHA Severe Injury Reports: A PostgreSQL Analysis, 2015-2025

> Data cleaning, normalization, and four analyses of 105,996 severe injury reports using PostgreSQL.

## Overview

OSHA requires employers to report severe workplace injuries and publishes the reports as one raw file with inconsistent titles, non-unique ids, and text-only columns. This project cleans and restructures that file in PostgreSQL, then uses it to ask whether severe injury reports declined from 2015 to 2024, which injury types are most common, how winter weather shows up in reports, and which event types stand out by state.

## Key Findings

- **Severe injury reports fell about 8% from 2015 to 2024, but not steadily.** Serious incident reports (hospitalization or amputation) went from 9,822 in 2015 to 9,033 in 2024, with a peak of 11,156 in 2018 and a drop of about 19% between 2019 and 2020. They have been roughly flat since.
- **The most common injury types remained largely consistent.** Fractures were the most common type every year except 2015, when amputations led. A 2024 labeling change split amputations into two titles, but combined they still ranked below fractures.
- **Winter weather appears in about 2.24% of reports,** peaking in January (8.3% of that month's reports). Most are slips and falls (about 86.5% of weather reports).
- **Some event types stand out by state.** Outdoor heat exposure was 4.25 times more common in Florida than in other states, and ignition of vapors, gases, or liquids was 4.95 times more common in North Dakota. Many smaller states had weaker evidence.

These figures describe reported incidents in OSHA's federal-jurisdiction data, not injury rates. See [Limitations](#limitations).

## Data Source

The data comes from OSHA's [Severe Injury Reports](https://www.osha.gov/severe-injury-reports), which employers must submit after a work-related amputation, in-patient hospitalization, or loss of an eye. This project uses a snapshot of 105,996 reports from January 1, 2015 to November 30, 2025 (56 jurisdictions), included in `data/`. Each report has 28 columns, including employer, location, industry code, nature of injury, body part, event, source, and a written narrative, among others. 2025 is incomplete and is excluded from year-over-year comparisons. OSHA updates the dataset, so newer downloads will differ.

## Tools and Skills Demonstrated

**Tools:** PostgreSQL 18, pgAdmin 4, PowerShell (used to generate the raw table definition from the CSV header)

**SQL techniques**
- Common table expressions (CTEs) and subqueries
- Window functions: `RANK`, `ROW_NUMBER`, `SUM() OVER (PARTITION BY ...)`
- Regular expressions for text cleaning and keyword search (`REGEXP_REPLACE`, `~*`, word boundaries)
- Conditional aggregation with `FILTER` and `CASE`
- Joins, including `LEFT JOIN` across lookup tables
- `DISTINCT ON`, `UNION ALL`, `STRING_AGG`, `NULLIF`, `COALESCE`, `CONCAT_WS`
- Views, indexes, and constraints (primary keys, foreign keys, `UNIQUE`, `CHECK`)
- Type casting and date handling (`EXTRACT`, `::date`, `::numeric`)

**Data skills**
- Data cleaning: trimming whitespace, standardizing punctuation variants, merging split address fields, and deciding how to handle nulls
- Schema design: converting one raw table into a normalized database with generated keys, after finding that OSHA's codes map to more than one title
- Data validation: reconciling row counts between raw and cleaned tables, checking joins for failures, and manually sampling 50 narratives per round to raise keyword-matching precision from 88% to 96%
- Hypothesis-driven analysis, with each result stated as supported, partially supported, or not supported
- Documenting scope, limitations, and decisions alongside the code, in a re-runnable script with a reset block and verification counts

## Database Design

The raw OSHA file is loaded unchanged into `sir_raw` (28 text columns). From it, the script builds a normalized database: one cleaned fact table, `incident` (105,996 rows, with proper data types), and four lookup tables for nature of injury, body part, event, and source. Two views save repeated work: `incident_detail` joins `incident` to the lookup titles, and `incident_weather` flags reports whose narratives match winter weather keywords.

```mermaid
erDiagram
    nature_lookup ||--o{ incident : nature_id
    body_part_lookup ||--o{ incident : body_part_id
    event_lookup ||--o{ incident : event_id
    source_lookup ||--o{ incident : "source_id, secondary_source_id"

    incident {
        int incident_id PK
        text id
        date eventdate
        text state
        smallint hospitalized
        smallint amputation
        smallint loss_of_eye
        text final_narrative
        int nature_id FK
        int body_part_id FK
        int event_id FK
        int source_id FK
        int secondary_source_id FK
    }
    nature_lookup {
        int nature_id PK
        text nature_title
    }
    body_part_lookup {
        int body_part_id PK
        text body_part_title
    }
    event_lookup {
        int event_id PK
        text event_title
    }
    source_lookup {
        int source_id PK
        text source_title
    }
```

The diagram shows the keys and a few columns of `incident`; the full table also holds the employer, address, city, zip, coordinates, industry code, inspection, and `federalstate` columns.

- **One shared source table.** The primary and secondary source columns draw from the same set of titles (87% overlap), so they share `source_lookup`.
- **Employer not split into its own table.** About 67,000 distinct employers across about 106,000 reports means a separate table would add joins without removing much repetition.
- **Indexes** on `eventdate`, `state`, and each lookup key speed up the filtering and grouping the analyses rely on.

## Data Cleaning and Decisions

The raw table, `sir_raw`, is never modified. All cleaning happens as the data moves into `incident` and the lookup tables, so every step can be re-run from the original file.

### Checking the raw data
- **Duplicate ids.** OSHA's `id` appears more than once in some rows, and the rows sharing an id are separate incidents, so `incident` uses a generated primary key and keeps `id` as a regular column.
- **No exact duplicates.** The count of distinct rows equals the total row count (105,996).

### Inconsistent titles
The code columns (`nature`, `part_of_body`, `event`, `source`) do not map cleanly to titles. One code can have several titles, partly because OSHA changed titles over time (code 1230, for example, has one title used in 2016-2018 and another used only in 2024). Using the codes as keys would wrongly suggest one code means one title, so all four lookup tables use generated ids keyed on cleaned titles. The original codes remain in `sir_raw`. Cleaning the titles took two passes:
1. **Whitespace.** Trimming extra spaces reduced the number of nature codes with more than one title from 84 to 63.
2. **Case and punctuation.** Capitalization was not an issue, but punctuation variants were. Comparing titles after removing everything except letters and numbers merged 12 nature titles (303 down to 291), keeping the most common spelling.

The differences that remain are real title changes, not typos. Body part (32 codes down to 17 with more than one title), event (111 down to 97), and source (357 down to 298) showed the same pattern.

### Addresses and data types
- Street addresses were sometimes entered in `address2` instead of `address1`, or split across both. The two fields are merged into one `address` column. When `address1` contains coordinates instead of an address, only `address2` is kept.
- Every column was loaded as text. Dates, coordinates, and counts are converted to proper types in `incident`. The count columns are stored as decimals (such as "4.00"), so they are cast through numeric first.

### Missing values
- **`hospitalized`:** no nulls.
- **`amputation`:** 7 nulls, left as null. Reading the narratives, some describe a possible amputation and others do not, so there was no basis for assigning a value. These records are excluded from amputation counts but still count toward hospitalizations.
- **`loss_of_eye`:** 5 nulls, set to 0. I read the narratives and compared them against OSHA's own summary of eye loss, which did not count these reports.

## Results

### Hypotheses

**Hypothesis 1: Severe injury reports (hospitalizations and amputations) declined between 2015 and 2024.**

*Method:* Counted serious incident reports (any report with a hospitalization or amputation) by year, 2015-2024, then checked whether reporting coverage (jurisdictions reporting and the mix of `federalstate` values) could explain the trend.

Result: Partially supported. Serious incident reports were about 8% lower in 2024 (9,033) than in 2015 (9,822), but the trend was not a steady decline.
- Reports rose to a peak of 11,156 in 2018, fell about 19% between 2019 and 2020, and have been roughly flat since (8,703-9,109 per year, 2020-2024).
- Hospitalization incidents fell about 7% and amputation incidents about 10% from 2015 to 2024.

Without exposure data, the 2020 drop cannot be attributed to a cause. Reporting coverage (52-56 jurisdictions each year) and the mix of `federalstate` values did not explain the trend.

**Hypothesis 2: The most common types of injury (nature of injury) in severe injury reports differ from year to year.**

*Method:* Ranked injury types by number of reports within each year (2015-2024) and compared each year's top 5.

Result: Not supported. The top injury types were largely the same every year.
- Fractures were the most common type every year except 2015, when amputations exceeded fractures by 338 reports (about 3.4% of that year's reports).
- "Soreness, pain, hurt-nonspecified" ranked third every year except 2024, and "Cuts, lacerations" ranked fourth every year except 2015 and 2024, when it ranked fifth. Only the fifth-ranked type varied by year.

In 2024, OSHA split the amputation title into two, which ranked second and third. Combined, they still ranked below fractures, and total amputation volume was in line with other years, so this was a labeling change, not a real shift.

### Research Questions

**Research Question 1: How often do winter weather conditions (ice, snow, sleet, hail) appear in severe injury reports, and when and how do these incidents occur?**

*Method:* Searched report narratives for winter weather keywords (ice, icy, snow, sleet, hail, blizzard, freezing rain), refined the exclusion rules over three rounds of checking 50 random narratives each, then counted matches overall, by month, and by event type (2015-2024).

- **How often:** 2,178 of 97,284 reports (2.24%) matched the keywords.
- **When:** Reports peak in winter and nearly disappear in summer. January was highest (8.3% of that month's reports) and August lowest (under 0.1%).
- **How:** 8 of the 10 most common event types among weather reports were slips or falls, together 86.5% of weather reports.

These figures are estimates based on keyword matching (about 96% precision in the final manual check).

**Research Question 2: For each state, which type of incident (event type) occurs more frequently than in other states?**

*Method:* For each state and event type, compared the event type's share of that state's reports with its share of all other states' reports. Each state's top event type is reported, using only event types with at least 5 reports in the state and tiering the evidence by report count (2015-2024).

49 jurisdictions had enough reports to compare. 32 had a top event type with stronger evidence (20+ reports), 4 moderate (10-19), and 13 weak (under 10). Examples from the stronger tier:
- **Florida:** outdoor heat exposure was 4.25 times more common than in other states (50 of 10,624 reports).
- **Texas:** stings and venomous bites were 2.74 times more common (83 of 15,976).
- **North Dakota:** ignition of vapors, gases, or liquids was 4.95 times more common (22 of 890), the highest ratio in the stronger tier.

Heat exposure was the top type in six jurisdictions (Florida, Arkansas, Nevada, Utah, Kentucky, Maryland), and slips on the same level were the top type in several northern states (South Dakota, Montana, Minnesota, Michigan, Iowa), which is consistent with winter conditions, though this query does not test for weather. Results describe differences in reported incidents, not injury risk.

## Limitations

### Data and interpretation
- **No exposure data.** The dataset has report counts only, with no workforce size or hours worked, so results describe trends in reported incidents, not injury rates.
- **Federal jurisdiction only, and no fatalities.** According to [OSHA's Severe Injury Reports page](https://www.osha.gov/severe-injury-reports), the data covers incidents under federal OSHA jurisdiction only, excludes incidents under state plan jurisdiction, and excludes work-related fatalities (published separately). The dataset describes a subset of U.S. severe injuries, and state results reflect only the incidents federal OSHA covers in each state.
- **Employer-reported data.** Changes in reporting compliance could affect trends. Reporting coverage was stable (52-56 jurisdictions each year, 2015-2024), but this only shows each jurisdiction submitted at least one report that year, not that it reported all year.
- **Some columns are not defined in OSHA's data dictionary.**
  - `federalstate` (0 or 1): I read 0 as a state plan state and 1 as federal, which fits OSHA's state plan list. OSHA also says state plan jurisdiction is excluded, so what the 0 rows (2,492 reports) represent is unconfirmed.
  - `hospitalized` and `amputation`: I read them as the number of workers affected (0-6 hospitalized, 0-2 with amputations), based on the narratives and consistent with the worker totals on OSHA's dashboard. For amputations, counting incidents versus counting workers differs by no more than 6 in any year, so the interpretation has little effect on the results.
  - `loss_of_eye` matches OSHA's published severe injury summary.

### Trend analysis (2015-2024)
- **The 2020 drop cannot be explained.** Reports fell about 19% from 2019 to 2020. Without exposure data, I can't separate reduced work activity (e.g., COVID-19) from reporting changes. Reports coded 0 and 1 in `federalstate` both fell about 20%, so the drop was not specific to one group.
- **Loss of eye left out.** With only 35 reports, loss of eye was excluded from the trend analysis because of low volume.

### Injury type analysis
- **2024 rankings are not directly comparable.** OSHA split the amputation title in two in 2024, which moved amputations into the second and third positions. Total amputation volume did not change, so this is a labeling change, not a real shift in injuries.

### Winter weather analysis
- Weather reports are identified by keyword matching on narratives, so counts are approximate. Three rounds of manual review (50 random narratives each) raised estimated precision from 88% to 96%, but with n = 50 these figures are rough.
- The 96% figure measures false positives only. Winter weather incidents that do not use the searched terms (e.g., frost, slush) are missed, and I did not estimate that rate.

### State comparison
- **Uneven reporting.** Seven jurisdictions did not appear in all 10 years (Northern Mariana Islands and Vermont appear in only 6). A missing year could be a reporting gap or simply no events.
- **Small counts.** Seven jurisdictions had no event type with 5 or more reports and were excluded. Of the 49 compared, 17 had moderate or weak evidence. Report totals vary widely (Florida 10,624, Washington 157, Iowa 33), so small-state results are less stable.
- **Ratios are not comparable across tiers.** Rare event types produce very large ratios from small counts. Washington's top ratio was 77.33 (13 of 157 reports, "fall on water vehicle"), compared with 4.95 for the strongest-tier maximum (North Dakota, 22 of 890 reports). Many moderate and weak results have limited face validity.
- **Descriptive only.** There was no significance testing, so top ratios are partly chance, especially at small n. Event titles may also have changed over the period (as nature titles did in 2024), which I did not check.
- **Interpret categories carefully.** "Nonclassifiable" is the top type for Massachusetts and New Mexico, which shows the category is common there, not what kind of incident occurs. The regional patterns above fit local conditions, but the query does not test for weather or heat.

## How to Run It

### Requirements
- PostgreSQL 18 (developed on 18.6, Windows) and a SQL client such as pgAdmin 4 or psql


**Requirements:** PostgreSQL 18 (developed on 18.6, Windows) and a SQL client such as pgAdmin 4.

1. **Get the data.** Extract `data/January2015toNovember2025_OSHA.zip`. It contains one CSV with the snapshot behind every number in the Results section.
2. **Create the database and raw table.** Create a database named `safety_project`, then run `sql/01_create_raw_table.sql` to create the empty `sir_raw` table.
3. **Import the CSV.** In pgAdmin, right-click `sir_raw`, choose Import/Export Data, select Import, pick the CSV, set Format to csv, turn Header on, and set both Quote and Escape to `"`. Check the import: `SELECT COUNT(*) FROM sir_raw;` should return 105,996.
4. **Run the script.** Open `sql/02_osha_severe_injury_analysis.sql` and run it from the top. It takes a few minutes. The script drops and rebuilds everything it creates and never touches `sir_raw`, so it can be re-run from scratch. Part 1 (exploration, cleaning, and table creation) ends where the comment `PART 2: ANALYSIS` begins, and Part 2 can be run on its own once Part 1 has finished.
5. **Verify.** `SELECT COUNT(*) FROM incident;` should return 105,996, and `SELECT COUNT(*) FROM nature_lookup;` should return 291.

After the script finishes, `SELECT COUNT(*) FROM incident;` should return 105,996, and `SELECT COUNT(*) FROM nature_lookup;` should return 291. If you downloaded a newer snapshot, expect slightly different counts.

## Repository Contents

```
osha-severe-injury-sql-analysis/
├── README.md
├── data/
│   └── January2015toNovember2025_OSHA.zip
└── sql/
    ├── 01_create_raw_table.sql
    └── 02_osha_severe_injury_analysis.sql
```

- `data/`: the OSHA Severe Injury Reports snapshot used for this project, as a ZIP containing one CSV.
- `01_create_raw_table.sql`: creates the empty `sir_raw` table (28 TEXT columns) that the CSV is imported into.
- `02_osha_severe_injury_analysis.sql`: the full project script. **Part 1** covers data exploration, cleaning checks, and database setup. **Part 2** contains the two hypotheses and two research questions, each with its question, method, limitations, and result in comments.

## About

Built by William Katelansky, LMSW, as a data analysis portfolio project using publicly available OSHA data.
