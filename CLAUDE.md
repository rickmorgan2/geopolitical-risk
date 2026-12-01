# CLAUDE.md

Guidance for Claude Code (and anyone new) working in this repository.

## What this is

The data pipeline of **Pressure Points — Economic Shocks and Conflict Forecasts** (DECISIONS.md D-024): an R and DuckDB pipeline that brings raw sources into a `bronze` layer and builds the `silver` indicators from them, for 174 countries.

- **Trade:** UN Comtrade monthly bilateral trade for 224 HS codes (food, energy, fertilizers, agriculture, metals and minerals, security, technology), with prices (World Bank Pink Sheet, IMF via FRED, Comtrade unit values) and the MUV deflator.
- **Other sources:** World Bank WDI, IMF WEO, WTO tariff profiles, USGS mineral production and reserves, GDP, Census population, UCDP organized violence, ViEWS forecasts.

**Scope (D-040):** this repo is the bronze → silver pipeline only. The app belongs to the design team and was archived to `archive/shiny/`; the models and gold-layer scripts belong to the modeling team and were archived to `archive/2026-11-30_pipeline_cleanup/`. Don't plan around either. The gold tables still in the database are theirs: leave them alone.

The core idea behind the data, from the owner's earlier research (the Morgan–Reinhardt commodity paper at the repo root): price volatility in a country's import and export baskets raises the risk of instability.

The tables and indicators are documented in `docs/indicator_guide.md` (local only: `docs/` is gitignored; browser preview `docs/indicator_guide.html`).

## Read first

- `LOG.md`: dated work log. Start with the latest entry.
- `DECISIONS.md`: what was decided and why, with status.
- End a session with `/close-up-shop` (`.claude/skills/close-up-shop/`). It adds the LOG entry, including the open threads, and keeps DECISIONS.md and this file current. It never commits.

## Layout and data flow

```
config.R                   all paths and parameters -- single source of truth; sources R/pipeline_helpers.R
run_pipeline.R             bronze -> silver, end to end (step flags, PIPELINE_DB override)
run_comtrade_update.R      Comtrade download -> parquet build -> prices -> Comtrade bronze and silver
run_comtrade_profiles.R    top-ten import/export profiles (D-041): annual data -> profile list -> monthly series
R/pipeline_helpers.R       write_bronze(), write_silver(), *_sql() versions, drop_tables()
R/ingest_*.R               bronze: raw sources -> DuckDB bronze.* tables
  ingest_comtrade_download.R  Comtrade API -> data/comtrade_csv*/ (core, ext) + manifests
  ingest_comtrade_profiles.R  top-ten profiles: annual all-HS4 data, data/comtrade_profiles.csv, monthly series with every partner
  ingest_comtrade_build.R     CSVs -> data/comtrade_parquet (remainders, CIF/FOB, mirroring; nominal values)
  ingest_price_series.R       prices in tiers (Pink Sheet, IMF via FRED, Comtrade unit values) and MUV deflation, joined into the parquet
  ingest_comtrade.R           parquet -> bronze Comtrade tables: annual, monthly twins, code-month base table
  ingest_worldbank.R, ingest_imf.R, ingest_wto.R, ingest_gdp.R, ingest_population.R, ingest_usgs.R, ingest_ucdp.R, ingest_views.R
R/deflator.R, R/pink_sheet.R, R/price_helpers.R   helpers for the price step
R/unit_value_index.R       chained unit-value index ($/kg), used by bronze and silver
R/compute_silver_comtrade.R, R/compute_silver_usgs.R, R/transform_silver.R   silver indicators (read bronze only)
tests/testthat/            offline tests (no network, no data/)
```

The DuckDB file is `data/georisk.duckdb` (`DB_PATH` in `config.R`), schemas `bronze` and `silver` (plus the modeling team's `gold`). `data/` is gitignored and large (~17 GB with the Comtrade CSVs).

## Running things

- **Tests:** `Rscript -e 'testthat::test_dir("tests/testthat")'` from the repo root.
- **Background runs:** don't edit any R script that a background run will still source: Rscript reads each script only when it reaches it.
- **Pipeline:** open the `.Rproj` (or `setwd` to the repo root), then `source("run_pipeline.R")`. Flags `RUN_SOURCES`, `RUN_PRICES`, `RUN_COMTRADE`, `RUN_SILVER` (set to FALSE before sourcing to skip a step). `PIPELINE_DB <- "<path>"` runs against a copy. A single script also runs once `config.R` is sourced and `con` exists.
- **Comtrade download:** `source("run_comtrade_update.R")` runs the agreed sequence step by step (D-023). Source it once a day; it resumes and shares one daily budget. Single calls: `source("R/ingest_comtrade_download.R")`, then `run_comtrade_download(<year>)` or `run_comtrade_world_download(<years>)`.
  - Two code sets (D-027), set by `code_set` in `data/all-commodity-codes.csv`: `core` (174 codes, from 2010) and `ext` (55 codes, from 2013 with 2013–2014 as burn-in only, in their own folders and manifest via `run_comtrade_ext_download()`). Don't edit `run_comtrade_update.R` while a background run is using it: Rscript reads the script as it goes.
  - Use `dry_run = TRUE` (or `PREVIEW_ONLY <- TRUE` before sourcing the step script) to preview without calling the API.
  - Only one R session may download at a time: two runs overwrite each other's manifest.
  - The free tier allows 500 calls/day and 100k rows per call.
  - Never list partner countries in the request: URLs around 2,000 characters get HTTP 414. See D-003.
- **Top-ten profiles (D-041):** `source("run_comtrade_profiles.R")` once a day; it shares the daily budget with the main download. Step 1 fetches annual all-heading data for `PROFILE_WINDOW`, Step 2 writes `data/comtrade_profiles.csv` for the owner to review, and Step 3 (monthly series, every partner) runs only once `PROFILE_APPROVED_ID` in `config.R` names the reviewed profile.
  - Step 2 ranks on the median year (`PROFILE_RANK_STAT`) and never overwrites an existing list. To rebuild it without API calls: `readRenviron(".env")` (the download code stops on an empty key), source `config.R` and `R/ingest_comtrade_profiles.R`, then `build_profiles()`. A new profile ID makes every monthly country-year download again (about 2,500 calls).
  - "Every reporter" requests leave the reporter list out of the URL (274 characters instead of 1,768). `AG4` (every four-digit heading) isn't in comtradr's code list, so it's swapped into the built request.
  - Calls at the 100,000-row cap or HTTP 414 split by flow, then reporters, then codes, then periods.
- **Comtrade build and prices:** `run_comtrade_update.R` runs the build steps once downloads are complete. For a full rebuild, set `FORCE_UPDATE <- TRUE` before sourcing it (about 34 minutes, no API calls).
  - Before a rebuild, refresh the Pink Sheet with `download_pink_sheet()` (source `config.R` and `R/pink_sheet.R`). The previous monthly file is kept for the precision splice.
  - Prices come from `price_source` in `data/comtrade_price_crosswalk.csv` (D-029). Codes marked `none`, and broad headings, count for exposure only. Manufactured codes (`manufactured` = 1: chips, magnets, arms, explosives) stay out of commodity totals, shares and baskets and have their own tables (D-032).
  - Both the build and the price step write to a staging folder and swap it in. A failed check leaves the parquet unchanged.
- **Indicator guide preview:** from `docs/`, `pandoc indicator_guide.md -f gfm -t html5 -s --math-method=mathjax -H preview_head.html --metadata pagetitle="Pressure Points indicator guide" -o indicator_guide.html`. Pandoc is installed but not on PATH (under the user's `AppData\Local\Pandoc`).

## Conventions

- **Country key:** `iso3c` in bronze, `country_code` in silver. Time keys are `year` and `month` in silver; Comtrade bronze uses `yr` and `mon` (and `mi` = year × 12 + month − 1 where a month index helps).
- **Writing tables:** use `write_bronze()` / `write_silver()` (or the `_sql()` versions for large tables), which overwrite whole tables and stamp `pull_ts` / `transform_ts`. A table a script stops writing is removed with `drop_tables()`.
- **Silver reads bronze only:** silver scripts never read the parquet or raw files.
- **Paths and parameters:** take them from `config.R`; never hard-code a path in a script, and never reassign a config value inside a script (a test checks `START_YR`).
- **Start year:** 2015 for every output (`START_YR`, D-027). Rolling windows read 2013–2014 as burn-in; only `bronze.comtrade_code_monthly` keeps those years. Macro and population sources are read from 2010 (`MACRO_START_YR`).
- **Monthly tables:** sums per calendar month; supplier HHIs and rankings over the trailing 12 calendar months (December equals the calendar year); each country-flow stops at its last month with data, never zero-filled beyond it.
- **HHIs:** only for food and fertilizer imports (supplier HHI) and each country's top-ten imports and exports (D-042, D-041). Don't add others.
- **Spelling:** American English in all project text: docs, comments, logs. Never respell code identifiers or source data values; `summarise()` and Pink Sheet series names stay as they are.
- **Secrets:** API keys live in `.env`, which is gitignored. Never print, read out, or edit `.env`.
- **Database inspection:** query a scratch copy of the DuckDB file in read-only mode, so you never lock or alter the live database.
- **Data use:** credit every source; anything published holds derived values only, never Comtrade records or vendor prices (D-037).

## Working rules from the owner

- The owner knows these data and what "right" looks like. Verify the math, and show evidence (queries, numbers) for claims about the data.
- Never bring back code the owner removed. Check LOG.md, DECISIONS.md, git history and `archive/` first, and ask if unsure.
- Retire files by moving them to `archive/<date>_<topic>/`, keeping their repo paths; never delete them (D-031). Keep bulk edits (sed, find) out of every `archive/` folder.
- Plan before changing anything non-trivial, and get approval.
- Do not commit or push unless explicitly asked.
- Legacy organization branding is gone from the files and from git history (D-001, rewritten and force-pushed 2026-11-23). Do not add organization names, logos or branding. The project name is in D-024.
