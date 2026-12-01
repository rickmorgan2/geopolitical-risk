# Geopolitical Risk Data Pipeline

The data pipeline for **Pressure Points — Economic Shocks and Conflict Forecasts**. It ingests data from public sources into DuckDB and transforms it through the bronze and silver layers of a medallion architecture: raw tables in bronze, derived indicators in silver. It builds on a long chain of fits and starts around the idea that price volatility in a country's import and export baskets, triggered by geopolitical events and disruptions in international markets, increases political instability and the risk of civil unrest and conflict.

I have a lot of experience working with the data sources pulled into this project. Indeed, many of the ingest scripts have origins in other projects that I've done over the years. The raw Comtrade input is tens of millions of rows; DuckDB does the heavy lifting in SQL, and standard R packages handle the data management and wrangling.

The app and the models built on these data are separate projects (DECISIONS.md D-040).

---

## What it produces

Each run writes an updated `data/georisk.duckdb`:

| Layer | What is in it |
|---|---|
| **Bronze** | Raw and aggregated source tables: UN Comtrade (annual and monthly, by code, subcategory, partner), commodity prices and the MUV deflator, World Bank WDI, IMF WEO, WTO tariff profiles, USGS minerals, GDP, Census population, UCDP events, ViEWS forecasts |
| **Silver** | Derived indicators: monthly and annual trade group metrics (concentration, volatility, drawdowns, shocks), unit-value price indexes, value and price anomalies, critical mineral supply concentration, macro ratios, UCDP country-month fatalities |

Every table and column is described in the indicator guide (`docs/indicator_guide.md`, kept locally).

---

## Repository structure

```
geopolitical-risk/
|-- config.R                    # all paths and parameters -- edit here first
|-- run_pipeline.R              # bronze -> silver, end to end
|-- run_comtrade_update.R       # Comtrade download, parquet build, prices, Comtrade tables
|-- run_comtrade_profiles.R     # top-ten import and export profiles (download)
|-- country_code_frame.csv      # the 174 countries covered, with iso3c keys
|
|-- R/
|   |-- pipeline_helpers.R          # shared table writers
|   |-- ingest_comtrade_download.R  # Comtrade API -> CSVs
|   |-- ingest_comtrade_profiles.R  # top-ten profiles: annual data, profile list, monthly series
|   |-- ingest_comtrade_build.R     # CSVs -> parquet: remainders, CIF/FOB, mirrored gaps
|   |-- ingest_price_series.R       # prices and MUV deflator; enriches the parquet
|   |-- deflator.R, pink_sheet.R, price_helpers.R   # helpers for the price step
|   |-- ingest_comtrade.R           # parquet -> bronze Comtrade tables
|   |-- unit_value_index.R          # chained unit-value index ($/kg)
|   |-- ingest_worldbank.R          # World Bank WDI via wbstats
|   |-- ingest_imf.R                # IMF WEO DataMapper
|   |-- ingest_wto.R                # WTO tariff profiles
|   |-- ingest_gdp.R                # GDP from local CSV files
|   |-- ingest_population.R         # US Census Bureau IDB
|   |-- ingest_usgs.R               # USGS Mineral Commodity Summaries
|   |-- ingest_ucdp.R               # UCDP GED and Candidate events
|   |-- ingest_views.R              # ViEWS country-month forecasts
|   |-- compute_silver_comtrade.R   # silver: trade groups, unit-value indexes, anomalies
|   |-- compute_silver_usgs.R       # silver: mineral supply concentration
|   |-- transform_silver.R          # silver: macro ratios
|
|-- tests/testthat/             # offline tests
|
|-- data/                       # gitignored -- must be created locally
    |-- georisk.duckdb
    |-- comtrade_csv/, comtrade_csv_ext/   # downloaded CSVs (core and extension codes)
    |-- comtrade_parquet/                  # hive-partitioned: iso3c={}/yr={}/ (price-enriched)
    |-- comtrade_summaries/                # CIF/FOB ratio cache
    |-- all-commodity-codes.csv, comtrade_price_crosswalk.csv, comtrade_qty_codes.csv
    |-- raw_pink_sheet_price/              # World Bank Pink Sheet Excel files
    |-- raw_fred/, raw_usgs/, raw_wto/, raw_ucdp/, raw_views/   # caches (auto-created)
    |-- gdp_raw/                           # GDP CSV files keyed on gwcode
```

---

## Prerequisites

### R packages

```r
install.packages(c(
  "DBI", "duckdb", "dplyr", "tidyr", "readr", "purrr", "stringr", "glue",
  "httr", "httr2", "jsonlite", "readxl", "wbstats", "countrycode", "comtradr",
  "sbtools", "arrow", "zoo", "testthat", "withr"
))
```

### API access

| Service | Required for | How to obtain |
|---|---|---|
| **UN Comtrade** | `ingest_comtrade_download.R` | [comtradeplus.un.org](https://comtradeplus.un.org) -- free tier (500 calls/day) |
| **US Census Bureau IDB** | `ingest_population.R` | [api.census.gov](https://api.census.gov/data/key_signup.html) -- free |

IMF, World Bank, WTO, USGS, FRED (cached series), UCDP and ViEWS need no key.

Create a `.env` file in the repo root (it is gitignored):

```
COMTRADE_API_KEY=...
CENSUS_API_KEY=...
```

`run_pipeline.R` and `run_comtrade_update.R` load it with `readRenviron(".env")`.

---

## Running the pipeline

### Comtrade data

```r
source("run_comtrade_update.R")   # source once a day until the downloads are complete
```

It downloads one CSV per country-year to `data/comtrade_csv/` (and the extension codes to `data/comtrade_csv_ext/`), recording each outcome in a manifest, then builds the parquet, joins prices and writes the Comtrade bronze and silver tables. Downloads resume where they stopped and share one daily budget. `PREVIEW_ONLY <- TRUE` shows the plan without calling the API. For a full rebuild from the CSVs, set `FORCE_UPDATE <- TRUE` first.

### Top-ten import and export profiles

```r
source("run_comtrade_profiles.R")   # source once a day until it reports nothing left
```

Each country's ten largest imports and exports (four-digit HS, all goods), ranked over `PROFILE_WINDOW` and tracked monthly with every partner. Step 1 downloads annual data and writes `data/comtrade_profiles.csv`; after review, set `PROFILE_APPROVED_ID` in `config.R` and the monthly download (Step 3) starts on the next run. It shares the daily call budget with the main Comtrade download.

### Full run, bronze to silver

```r
setwd("geopolitical-risk")  # or open the .Rproj file
source("run_pipeline.R")
```

Steps: country frame; WDI, WEO, WTO, GDP, population, USGS, UCDP, ViEWS; prices and deflator; Comtrade bronze; silver. Set `RUN_SOURCES`, `RUN_PRICES`, `RUN_COMTRADE` or `RUN_SILVER` to `FALSE` before sourcing to skip a step, and `PIPELINE_DB <- "path"` to write to a copy of the database. A failed step is reported and the run carries on.

### Partial runs

Each script is self-contained once `config.R` is sourced and `con` exists:

```r
source("config.R")
con <- DBI::dbConnect(duckdb::duckdb(), DB_PATH)
source("R/compute_silver_comtrade.R")
DBI::dbDisconnect(con, shutdown = TRUE)
```

### Tests

```r
testthat::test_dir("tests/testthat")   # offline: no network, no data/
```

---

## Pipeline order

```
[.env + config.R]
        |
[country_code_frame.csv] --> bronze.country_frame
        |
[Comtrade, run_comtrade_update.R]
  ingest_comtrade_download.R -> ingest_comtrade_build.R
        |
[Bronze]
  ingest_worldbank.R, ingest_imf.R, ingest_wto.R, ingest_gdp.R,
  ingest_population.R, ingest_usgs.R, ingest_ucdp.R, ingest_views.R
  ingest_price_series.R   <-- enriches data/comtrade_parquet/ with prices
  ingest_comtrade.R       <-- reads the enriched parquet
        |
[Silver]  (reads bronze only)
  compute_silver_comtrade.R
  compute_silver_usgs.R
  transform_silver.R
```

---

## Data sources

| Source | Data | Update frequency | Access |
|---|---|---|---|
| UN Comtrade | Monthly bilateral trade by HS code | Monthly | API (free tier) |
| World Bank Pink Sheet | Commodity prices; MUV index | Monthly | Excel download (`download_pink_sheet()`) |
| IMF primary commodity prices | Prices the Pink Sheet lacks | Monthly | FRED (cached) |
| World Bank WDI | Reserves, debt, trade, growth, exchange rates | Annual | Public API via `wbstats` |
| IMF WEO | Current account, debt, fiscal balance, inflation, growth, with projections | Twice yearly | Public API |
| WTO | Tariff profiles | Annual | Public download |
| USGS MCS | Critical mineral production and reserves | Annual (January) | ScienceBase via `sbtools` |
| US Census Bureau IDB | Population | Annual | Public API |
| UCDP | Organized violence events (GED, Candidate) | Annual and monthly | Public download |
| ViEWS | Country-month violence forecasts | Monthly | Public API |

Pink Sheet: download `CMO-Historical-Data-Monthly.xlsx` and the annual file from [worldbank.org/en/research/commodity-markets](https://www.worldbank.org/en/research/commodity-markets) into `data/raw_pink_sheet_price/` (or run `download_pink_sheet()`).

---

## What collaborators need to supply

| Item | Why excluded | Where to get it |
|---|---|---|
| `data/georisk.duckdb` | Too large; rebuilt by the pipeline | Run `run_pipeline.R` |
| `data/comtrade_csv*/`, `data/comtrade_parquet/` | Too large | Run `run_comtrade_update.R`, or copy from shared storage |
| `data/all-commodity-codes.csv`, `data/comtrade_price_crosswalk.csv` | Companions to the parquet | Contact the repo maintainer |
| `data/raw_pink_sheet_price/` | Downloaded Excel files | `download_pink_sheet()` |
| `data/gdp_raw/` | Local CSV files keyed on gwcode | Contact the repo maintainer |
| `.env` | Private API keys | Create from the template above |

---

## License

Private -- for authorized collaborators only.
