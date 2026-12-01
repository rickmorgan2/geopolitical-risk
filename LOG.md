# Work log

Dated entries, newest first. Decisions live in DECISIONS.md; this file records what was done and found.

---

## 2026-11-30

### Top-ten profiles: collection script, annual data, median profile approved, monthly download started (uncommitted; D-041, D-042)

**Task:** build the top-ten import and export profiles designed in the entry below: collect the annual data, rank the list, get it reviewed, start the monthly series with every partner.

**What changed**
- **New files:** `R/ingest_comtrade_profiles.R` (483 lines), `run_comtrade_profiles.R` (daily runner), `tests/testthat/test-comtrade-profiles.R` (53 expectations, stubbed API).
  - Step 1: own annual reports, all HS4 (`AG4`), 10 reporters per call against World; partners' reports for each country-year without an own report.
  - Step 2: `build_profiles()` writes `data/comtrade_profiles.csv`.
  - Step 3: monthly, every partner, the profile's codes plus `TOTAL`. Own reports where the main manifest says `ok`; partners' reports where it doesn't, or where it has fewer than 12 months. The manifest's `source` column holds the profile ID.
  - `profile_fetch()` splits a call at the 100,000-row cap or on HTTP 414 (flow, then reporters, then codes, then periods) and stops on 401, 403 or 429.
- **`config.R`:** a `PROFILE_*` block (paths, `PROFILE_WINDOW` 2022:2024, `PROFILE_TOP_N` 10, `PROFILE_RANK_STAT` "median", `PROFILE_EXCLUDE_RE` "^99", `PROFILE_YEARS` 2013 on, `PROFILE_APPROVED_ID`).
- **`R/ingest_comtrade_download.R`:** `CALL_MANIFESTS` includes the four profile manifests, so all Comtrade downloads share one daily budget.
- **Step 1, complete (from the manifests):**

  | Calls | Result |
  |---|---|
  | 18 own-report calls | 519 country-years: 438 with data, 81 without (22, 23, 36 in 2022–2024) |
  | 81 partner-side calls | the 81 country-years without own reports, all `ok`, no splits needed |

- **Profile `2022-2024_median_2026-11-30`**, approved by the owner and set in `config.R`:
  - 3,460 rows: 173 countries, 346 country-flows, exactly 10 each, 427 distinct headings.
  - Source by country-flow: 270 own reports, 40 partners' reports, 36 mixed.
  - Median top-ten coverage: 67.5% of exports, 35.4% of imports.
  - The mean-ranked list is kept as `data/comtrade_profiles_2022-2024_2026-11-30.csv`.
- **Step 3 (monthly), started tonight in the background:** 1,548 own-report and 966 partner-report country-years, about 2,514 calls; 396 left in today's budget. Log: `data/comtrade_profile_run_2026-11-30.log`.
- **Tests:** 336 expectations, 0 failures.

**Why / decisions**
- **Plan approved with the recommended defaults** (D-041): window 2022–2024; chapter 99 never ranks, gold and electricity do; the profile download runs before the next main refresh; partners' reports fill partial years.
- **Median ranking (owner, "use the median"; D-041).** On the mean list, 109 of 3,460 entries had one year above 80% of their window total, and 26 traded in only one year. A heading absent in a year counts 0, so it needs trade in two of the three years to place. Against the mean, the median replaces 259 entries in 194 country-flows. Example: Nigeria's 8710 imports were $9.2 billion in 2023, against $56 million and $2 million in the other years.
- **Shares stay on mean values**, so `cum_share` reads as coverage of average trade.
- **The profile ID includes the ranking method**, so a median list can't be mistaken for a mean one; `build_profiles()` keeps the previous file whenever the ID changes.

**What failed**
- **The first median version split headings by description.** 226 headings have more than one description across years and reporters (HS-edition wording, capitalization). `complete()` keyed on code plus description, padding each wording with zeros. 38 headings traded in all three years dropped out, and 286 entries changed instead of 259. Fixed by keying on the code and taking the latest year's most common description; the spike test now covers a heading whose wording changes.
- **Rebuilding the list without `.env`** stopped at sourcing: the download code checks the API key even when no call is made.

**Open threads**
- **Profile monthly download (Step 3):**
  - tonight's batch is running; its results go in this entry once it finishes;
  - then `source("run_comtrade_profiles.R")` once a day, about five more days (to around 2026-12-05);
  - don't run `run_comtrade_update.R` on those days: one session at a time, and one shared budget;
  - the main Comtrade refresh comes after the profile download (D-041 default).
- **Profile build (not written):** monthly profile files → bronze and silver, with the top-ten partner and basket HHIs (D-042). The indicator guide doesn't cover profiles yet.
- **Commit (owner):** the profile work: the three new files, `config.R`, `R/ingest_comtrade_download.R`, CLAUDE.md, README, DECISIONS, LOG.
- **Owner review:** the index method change and net-weight kilograms (D-040).
- **Data threads:**
  - the wood codes disagree between the two files (4402, 4403, 4407);
  - cashews (080130 split into 080131 and 080132 in HS2012);
  - World totals not loaded (D-014); provisional months (D-013); estimated quantities (D-015); CIF/FOB by reporter (D-016); HS concordance (D-017); HS 2710 in the energy basket;
  - the Morgan–Reinhardt 3-month smoothing; the USGS and Kimberley price checks (D-029); the hand-kept MPIA list; the GDP files' origin.
- **Before any sale (D-037):** IMF permission, Pink Sheet terms, ViEWS terms, the IMF series from the IMF instead of FRED.
- **Backups:** the owner may delete `data/georisk_backup_2026-11-30*.duckdb`.
- **Housekeeping:** the `fix/comtrade-download` branches can be deleted.
- **Moved out of this repo (D-040):** see the pipeline entry below.

**Notes for picking this up**
- **A new profile ID re-downloads everything:** each monthly country-year is keyed to the profile ID, so next year's review costs about 2,500 calls.
- **Key headings on `cmd_code` only:** descriptions vary by year and reporter.
- **Rscript processes 26592 and 21064** run `sandbox/rick/website/scripts/serve.R`; the other R processes are VS Code's R extension. None of them downloads.

### Pipeline-only scope: cleanup, fixes, monthly Comtrade tables, unit-value index; live database rebuilt (committed in 6f9ae8a; D-040, D-042)

**Task:** the owner narrowed the repo to the bronze → silver pipeline ("your goal is to create an efficient bronze to silver data pipeline"). The asks: move unused scripts to archive and check the rest work as planned; keep all non-Comtrade sources; build the annual Comtrade tables plus monthly versions; add a unit-value index for all kilogram subcategories; update the live database. Later the owner limited HHIs (D-042).

**What changed**
- **Archived** to `archive/2026-11-30_pipeline_cleanup/`, repo paths kept: `R/models/` (with its `archive/` and the 6 GB brms `cache/`), `compute_context_layer.R`, `compute_tiers.R`, `compute_changes.R`, `compute_narratives.R`, `compute_silver_comtrade_3monrollsum.R`, `view_table.R`, and the old `R/archive/` (58 files). The owner moved `shiny/` to `archive/shiny/`.
- **New files:** `R/pipeline_helpers.R` (writers, `_sql` versions, `drop_tables()`; sourced by `config.R`), `R/unit_value_index.R`; tests `test-unit-value-index.R`, `test-pipeline-rules.R`, `test-comtrade-bronze-silver.R` (end to end on a made-up parquet).
- **`config.R`:** loses the model, tier and narrative settings; gains GDP, WTO and USGS paths, `MACRO_START_YR`, `USGS_MCS_EDITIONS` and the `UV_*` settings.
- **`run_pipeline.R`:** bronze → silver end to end. Flags `RUN_SOURCES`, `RUN_PRICES`, `RUN_COMTRADE`, `RUN_SILVER`; `PIPELINE_DB` runs against a copy; a failed step is reported and the run continues.
- **Bugs fixed:**

  | Where | Bug | Evidence |
  |---|---|---|
  | `ingest_imf.R`, `ingest_worldbank.R` | Reset the global `START_YR` to 2010 | Code |
  | `transform_silver.R` | Landlocked list had NAM and TZA, missed AUT, CHE, CZE | NAM and TZA have 12 years of LSCI |
  | `ingest_usgs.R` | ScienceBase listing capped at 20 children | MCS 2022–2024 loaded 3–7 minerals; now 26–28 |
  | `ingest_usgs.R` | Platinum-group metals were palladium only | ZAF 2023 74,900 kg; now platinum + palladium (ZAF 2024: 208,600 kg) |
  | `ingest_usgs.R` | Titanium mixed concentrates and sponge; copper refinery vs mine output; MCS 2026 rounded duplicates; tantalum never matched | Measure rules in `MINERAL_KEYS` |
  | `ingest_usgs.R` | "United States" written with a non-breaking space | 14 US rows dropped |
  | `ingest_usgs.R` | Wrong unit labels: titanium MCS 2025, chromium MCS 2023–24 | Values agree across editions |
  | `ingest_imf.R` | Curaçao let through; projections unflagged; empty `imf_ifs_monthly` placeholder | Now `is_projection`; placeholder dropped |
  | `ingest_wto.R` | WTP 2026 renamed the country files | `WTP26_E145_USA.xlsx` |
  | `ingest_population.R` | Census API outages | 2010, 2012, 2023 missing; now retries and keeps old rows |
  | silver Comtrade | Future months zero-filled | 10,380 rows for 2026, now 7,685 |
  | silver Comtrade | Annual HHI repeated every month; HHI on 0–10,000; windows counted rows; basket price mixed units; unpriced weight counted as zero | Supplier HHI now 12 distinct values per country-year |
  | silver Comtrade | Hong Kong included, not in the country frame | US$91bn of food imports |
  | `ingest_comtrade.R` | `cmd_meta.critical_mineral` forced to 0 | Code |

- **Bronze Comtrade:** a code-month base table (4,972,379 rows, from 2013); monthly versions of the annual tables; `comtrade_d4_bilateral` renamed `comtrade_bilateral_imports`; a partner-concentration table, now food and fertilizer imports only (48,462 rows). The annual tables reproduce the previous build exactly (same counts and totals).
- **Silver:** reads bronze only. New `comtrade_unit_value_index_monthly` (778,772 rows, 20 subcategories) and `comtrade_anomalies_monthly` (237,086). Dropped: the d2/d3 tables, `monthly_disruption_*`, `bilateral_category_shares`.
- **Unit-value index:** annual-overlap method; kilograms from net weight (before 2017, 50–76% of self-reported rows lack a quantity while 79–94% carry a net weight; where both exist the median ratio is 1). 96.5% of import and 93.5% of export basket-months have a value. Median gap to the annual chained benchmark: 0.052 (2019), 0.064 (2024).
- **HHIs limited (D-042):** dropped `comtrade_cereal_hhi` and `comtrade_export_hhi` with their monthly versions; `commodity_hhi` out of the group tables; partner HHIs out of the export group tables and the manufactured-goods tables.
- **Live database:** run on a copy, verified, compacted with `COPY FROM DATABASE` (884 → 454 MB; 686 → 413 MB after D-042), swapped in. Now 64 tables (37 bronze, 11 silver, 16 gold untouched), 413 MB (was 173). Backups: `data/georisk_backup_2026-11-30.duckdb` (before the cleanup) and `data/georisk_backup_2026-11-30_pre_hhi.duckdb`.
- **Checks on real data:** December's 12-month figures equal the calendar year to 1e-15; no rows after a country's last month. Tests: 283 expectations, 0 failures.
- **Docs:** CLAUDE.md and README describe only the pipeline. The README introduction was trimmed, including the owner's note on building the project with Claude.

**Why / decisions**
- **Scope (D-040):** archive the models (owner's choice); keep the anomaly measures under neutral names (owner's choice); in the guide, remove D1–D4 and model mentions but keep the D-0xx references; Comtrade's estimated quantities count in the index (owner's choice).
- **Method change, not yet reviewed by the owner:** the chained index in the approved plan was replaced, on evidence (What failed).
- **Partner HHIs are computed country by country from the parquet.** Storing partner-level monthly rows would take 17.7 million rows.
- **The annual bronze tables were kept** as the monthly tables' companions.

**What failed**
- **The plan's chained monthly index drifted.** Across 2,066 import baskets its median gap to the annual benchmark was 0.52 log points, 45% off by more than a factor of 2; Ukraine's cereal imports read 18.8 in 2020 and 307 in 2024.
- **The first annual-overlap version also drifted** (gap 0.17–0.25): the base was a median but the link was the mean of the monthly levels. Geometric-mean levels for both fixed it.
- **Lifting the USGS 20-item cap** made the 2025 file selection pick a vermiculite statistics file; the world-data file is now picked by name.
- **Editing `R/unit_value_index.R` while a background run sourced it** left a mixed run that had to be stopped and redone.
- **`python` from Git Bash** hung on the Windows Store stub.
- **DuckDB reserved words:** `level`, `months`, `groups`, `by` can't be aliases.
- **After D-042, `transform_silver.R` failed:** its country check still read `comtrade_export_hhi`. The end-to-end test doesn't run that script.

**Open threads**
- **Commit (owner):** every R, test and doc change in `git status`, including the archive deletions and the five new files. `docs/` is local only.
- **Owner review:** the index method change and net-weight kilograms (D-040).
- **Top-ten profiles:** entry below.
- **Data threads:**
  - wood codes disagree between the two files (4402, 4403, 4407 inactive in the code file, active in the crosswalk);
  - cashews (080130) aren't tracked: HS2012 split the code into 080131 and 080132;
  - World totals downloaded but not loaded (D-014); provisional recent months (D-013); estimated quantities in the price step's unit values (D-015); CIF/FOB by reporter (D-016); HS concordance (D-017); HS 2710 in the energy basket;
  - the Morgan–Reinhardt 3-month smoothing; the USGS and Kimberley price checks (D-029); the hand-kept MPIA list; the GDP files' origin.
- **Before any sale (D-037):** IMF permission, Pink Sheet terms, ViEWS terms, the IMF series from the IMF instead of FRED.
- **Backups:** the owner may delete `data/georisk_backup_2026-11-30*.duckdb`.
- **Housekeeping:** the `fix/comtrade-download` branches can be deleted.
- **Moved out of this repo (D-040):** the design doc review and its Claude Docs copy; the dashboard rethink, scenario tool, Shiny data copy and gold rerun; manufactured-goods features, narratives, the ViEWS backcast request and the country-month panel.

**Notes for picking this up**
- **Run times:** a full run takes about 32 minutes (sources about 6 including USGS downloads, prices 4, Comtrade bronze 1–1.5, silver about 10). `PIPELINE_DB` plus a compacting copy is the safe way to update the live file.
- **Rscript processes 26592 and 21064** were running before this session and aren't ours.
- **Test scripts and logs** are in the scratchpad, which isn't durable.

### Top-ten import and export profiles: design and test calls (no repo changes; D-041, D-042)

**Task:** track each country's own main imports and exports monthly with every partner, including countries that don't report.

**What changed**
- **Owner's choices:** four-digit headings; top ten per flow; profile fixed and reviewed yearly; every partner.
- **Non-reporters:** 52–81 countries a year have no monthly reports; 51 have none at all in 2022–2025.
- **Six API calls, none recorded in the manifests:**

  | Call | Result |
  |---|---|
  | All reporters vs Bangladesh, 2023, `AG4` | Accepted (comtradr lacks the code; it is swapped in after the request is built). 34,455 rows |
  | Germany, monthly 2024, every partner, 10 headings | 23,473 rows |
  | Netherlands' own reports, 2022–2024, `AG4` | 7,358 rows. Top ten: 29.7% of exports, 32.6% of imports |
  | All reporters vs the Netherlands, 2023, `AG4` | **Hit the 100,000-row cap**: such calls must be split |
  | Netherlands, monthly 2024, every partner, 12 codes + total | 31,549 rows |

- **The Netherlands:** its own and its partners' top tens share 7 export and 8 import headings.
- **Bangladesh from partner reports:** top five exports all garments, 56.5% of exports; top five imports only 22.9% of imports.

**Open threads**
- **Decisions:** the profile window (2022–2024 proposed); whether chapter 99 and gold can rank; the download order relative to the main refresh.
- **Then:** Step 1 profiles (about 150–200 calls, partner-side calls split by flow) → owner reviews the list → Step 2 monthly series (about 2,500 calls) → Step 3 build, with the top-ten partner and basket HHIs (D-042).

### Indicator guide: raw data and processed indicators (`docs/` is gitignored; D-040)

**What changed**
- **Drafted 2026-11-29** at the owner's request ("just the raw data and processed indicators"): `docs/indicator_guide.md` and its HTML preview, with a commodity appendix of all 224 codes.
- **Updated 2026-11-30:** D1–D4 and model mentions removed, D-0xx references kept; the new tables, the index and the HHI scope added; 9 known issues remain.
- **A correction:** food unit values are in kilograms except live animals; their problem is the mix of goods, not the units.

**Notes for picking this up**
- **HS 1512** as stored is sunflower plus safflower oil: cottonseed oil is subtracted as its child code. Safflower can't be separated at six digits.

## 2026-11-27

### Build fix: integer months; full rebuild with the extension codes (uncommitted; D-027, D-032)

**Task:** finish the build steps that `run_comtrade_update.R` starts once downloads are complete. They stopped in the price step after day 5.

**What changed**
- **The bug:** the build wrote `mon` as double and the price step writes it as int32.
  - Day 5's incremental build rewrote 16,505 files and left 589 enriched int32 files from Nov 23: all of 2010–2012, plus 5–8 country-years a year.
  - The price step's `open_dataset(COMTRADE_PARQUET, unify_schemas = TRUE)` stopped with "Field mon has incompatible types". It stops before writing, so nothing was lost.
- **`R/ingest_comtrade_build.R`:**
  - `build_read_csv()` reads `yr` and `mon` as integers.
  - `build_write()`, the single write point for steps 2 and 4, casts both to integer before writing.
- **Tests:** two cases in `tests/testthat/test-comtrade-build.R`, with helpers `mon_types()` and `rewrite_partition()`.
  - An incremental build next to an enriched int32 partition.
  - A forced build over mirror-only partitions stored as double.
  - Each fails on the code it guards against with tonight's error. The suite: 52 tests, 227 expectations, 0 failures (223 on Nov 23).
- **Runs** (UTC; no API calls after day 5):

  | Run | Result |
  |---|---|
  | Day 5 with automatic build, 22:28–00:07 | Build done (1,472 country-years rebuilt); price step failed "int32 vs double"; R exit 1 |
  | Full rebuild 1, after the read fix, 00:21–00:40 | Build done; price step failed "double vs int32" |
  | Full rebuild 2, after the write fix, 00:53–01:26 | Exit 0: build 18.7 min, then enrichment, bronze, silver |

- **Result:**

  | Check | Nov 23 rebuild | Nov 27 rebuild |
  |---|---|---|
  | Parquet rows / partitions | 33,698,179 / 2,939 | 50,062,180 / 2,939 |
  | Files | — | One per partition, all int32 `mon`, 30 columns |
  | Build rows / mirrored rows | — | 44,149,235 / 5,912,945 (26,624 country-month flows mirrored) |
  | Rows with a price | — | 81–82% every year, 2010–2026 |
  | Enrichment, USA 2024 | — | price 80.5%, quantity 77.6%, deflated 100% |

  - **Extension codes:** 53 of 55 are in the parquet, about 0.9–1.2 million self-reported rows a year from 2013. The missing two are the retired 3002 and 3004. 8806 (drones) starts in 2021, since the code exists only from HS2022.
  - **Bronze:** rewritten. `cmd_meta` 224 codes; `comtrade_mirror_share` 48,488 rows (37.6% of months have mirror data); `comtrade_d4_bilateral` 182,547; `comtrade_manufactured_trade` 13,890 (172 countries).
  - **Silver:** rewritten, 173 countries, 2015–2026; `monthly_disruption_d2` and `_d3` 24,912 rows each. The bronze view reads 32,424,989 rows (2015 on, commodities only); silver reads 37,593,726 (2013 on, for burn-in).
  - **Live database:** reflects D-032 and the retired codes.

**Why / decisions**
- **The fix is at the writer, not the reader.** Reading with an explicit schema with `mon` as int32 worked in a read-only test (50,024,610 rows, matching DuckDB). But it takes its columns from one file, so a column a later build adds could be dropped silently.
- **The cast sits in `build_write()`.** That covers both steps and also repairs mixed files already on disk.
- **A full rebuild was needed:** an incremental build skips every partition that is newer than its CSV.

**What failed**
- **The read-side fix alone.** Step 4 reads existing partitions with DuckDB's `union_by_name`, which widened the leftover double mirror-only files and the new int32 rows to double. All 1,237 partitions step 4 rewrote came out double again.
- **The task's "exit code 0."** My wrapper's final `echo` set the exit code. R's own exit is on the log line before it.
- **Running R from Git Bash:**
  - A heredoc to `Rscript -` mangled `"\\."` in a regex, so scripts with backslashes went into scratchpad files.
  - `Rscript -e` with a `|` printed nothing.
  - `nulls` is a reserved word in DuckDB, so it can't be a column alias.

**Open threads**
- **Commit (owner):**
  - Uncommitted: `R/ingest_comtrade_build.R`, `tests/testthat/test-comtrade-build.R`, and this close-up's edits to LOG.md, DECISIONS.md and CLAUDE.md.
  - `docs/` is gitignored, so the design doc lives only on this machine. Tracking `docs/design_doc.md` is the owner's call.
- **Design doc review (owner):** the gate for all modeling, now `docs/design_doc.md`. Its open questions:
  - the go/no-go threshold;
  - food inflation and currency depreciation in the shock part;
  - D-035 adoption, and which data for its demand route;
  - the app's form (D-039).
- **Claude Docs copy:** superseded at rev 85. A "moved" note at its top was offered and awaits the owner.
- **Dashboard rethink (owner, D-039):**
  - The scenario tool is a pending project. The plan doc is on hold and the prototype is in `archive/scenario/`.
  - Name and domain are deferred (owner, Nov 27).
- **Dashboard copy and gold:**
  - `shiny/data/georisk.duckdb` hasn't been refreshed: it still has the WGI table and old tiers, and none of this run.
  - Gold and the models were not rerun, so gold predates this silver.
- **Before any sale (D-037):**
  - IMF permission;
  - Pink Sheet terms;
  - ViEWS written terms;
  - the IMF series from the IMF instead of FRED.
- **Manufactured features** (arms-import surges, chip-supplier dependence) wait for the design-doc review.
- **Still to do (D-029):** the USGS and Kimberley price checks.
- **Forecast plan:**
  - the UCDP Candidate and ViEWS refresh routines, and the country-month panel;
  - V-Dem is deferred (D-026);
  - the owner to ask the ViEWS team for pre-2021 forecasts and 2016–2021 backcasts.
- **Remediation:**
  - Phase 3 silver fixes not started; the silver just rebuilt still has those defects.
  - The 3-month-smoothing script waits for the Phase 3 decision.
  - Other phases are re-planned (D-030).
  - `fix/comtrade-download` is merged; the local and remote branches still exist and can be deleted.
- **Narratives:** 2 of 835 stored narratives mention governance in passing.

**Notes for picking this up**
- **Run time:** a full rebuild (`FORCE_UPDATE <- TRUE`, then `source("run_comtrade_update.R")` once downloads are complete) takes about 34 minutes through silver. It makes no API calls.
- **Many files per partition:** after the build, mirror partitions held up to 57 files each. The price step rewrites them to one per partition. The likely cause is arrow's open-file limit (step 4 writes 1,237 partitions at once), but it wasn't checked.

### Extension download days 4 and 5: complete (no repo changes; D-027)

**Task:** finish the extension-code download.

**What changed**
- **Day 4:** Nov 26, 03:26–05:26 UTC, exit 0. 495 calls: 350 with data, 145 with none, 0 errors.
- **Day 5:** started 22:28 UTC Nov 27. 460 calls: 249 with data, 211 with none, 0 errors. Then the build steps ran (entry above).

  | Extension manifest | Nov 23 | Nov 24 | Nov 25 | Nov 26 | Nov 27 | Total |
  |---|---|---|---|---|---|---|
  | Calls | 478 | 495 | 495 | 495 | 460 | 2,423 |
  | With data | 303 | 340 | 311 | 350 | 249 | 1,553 |
  | No data | 175 | 154 | 184 | 145 | 211 | 869 |
  | Errors outstanding | 0 | 0 | 0 | 0 | 0 | 0 |

- 2,422 of 2,422 country-years are done (173 countries, 2013–2026). The update script prints "Nothing: downloads complete."

**Open threads**
- In the entry above.

### Design doc moved to `docs/design_doc.md`; scenario tool kept as a pending project (docs/ is gitignored; D-019, D-024, D-039)

**Task:** the owner asked: "Keep the scenario-tool as a pending project... please update the design doc. Punting on a domain right now, use the ViEWS data as needed, fair use. I'd like the design doc to be a md file saved to docs and previewed in the browser."

**What changed**
- **New files:**
  - `docs/design_doc.md` (33.5 KB), converted from Claude Docs rev 85;
  - `docs/figures/design_architecture.svg` and `design_rollout.svg`, static versions of the two embedded diagrams. The rollout figure marks finished work with ✓ and lists "Scenarios (pending)".
  - `docs/design_doc.html`, the preview, rendered by pandoc with `docs/preview_head.html` (gray page, white panel, light only).
- **Content:**
  - A new section, "Keeping the scenario tool possible", in two parts:
    - needed for the headline either way: a separable shock part, the Shapley channel split, external shocks only;
    - needed only if the tool goes ahead: about 400 draws per release, buffers as a function, commodity shocks through basket weights, horizons 3/6/12/24.
  - "What users get" is now split into "settled, whatever form the app takes" and a candidate-features table with a "Needed for" column.
  - The commodity table has a Status column.
  - ViEWS is "used as needed under fair use," with a new risk row for it.
  - New open questions: the app's form; name and domain deferred.
  - The overfitting row now cites the July 2024 hold-out (D-022).
- **Stale facts corrected:**
  - 66 codes still described as unused (they were switched on Nov 23);
  - pharmaceuticals, now retired;
  - semiconductors, now manufactured goods (D-032);
  - the held-out period, which the doc gave inconsistently;
  - British spellings.
- The Claude Docs copy (https://claude.ai/artifact/NENMJC2hgoaRMhU16RCQP1) is superseded and no longer edited.

**What failed**
- **Claude Docs `read`** is refused without `kind` (`view`, `search` or `history`).
- **Edge drew unchecked task-list boxes as dark squares** until the style set `color-scheme: light`.
- **A full-page screenshot** (1300×15452) was unreadable, so clips by CSS selector were used. The DevTools screenshot script needs an absolute output path.
- **Pandoc's `--mathjax`** is deprecated; use `--math-method=mathjax`.

**Open threads**
- In the entry at the top of this date.

## 2026-11-25

### Dashboard: licensing review, scenario-tool plan and prototype, then archived (committed in 0dfabbf; D-019, D-033, D-035, D-036, D-037, D-038, D-039)

**Task:** plan the dashboard as a self-hosted product, check whether the data allow it, and build a first version. The owner then asked to archive the build and rethink the dashboard.

**What changed**
- **Product (D-037):** not Shiny on shinyapps.io but a self-contained app the owner hosts.
  - The owner first meant to sell it, then decided on a free public tool until it is out of beta; licensing is reviewed before any sale.
  - The owner owns all prior work this project grew from.
- **Licensing review** (pages read 2026-11-25; quotes in the session):

  | Source | Terms found | For a free public tool | Before a sale |
  |---|---|---|---|
  | UN Comtrade | Help Center: transformed data "no longer subject to copyright restrictions", "no distinction between profit and non-profit"; unchanged records stay restricted | Fine, with "Source: UN Comtrade" | Ship derived values only |
  | IMF (WEO, commodity prices) | Data terms allow derivative works with attribution, but "any potential commercial reuse" needs permission | Fine, with citation | Email copyright@imf.org |
  | FRED (7 IMF series) | Labeled "Copyrighted: Citation Required"; the full terms bar commercial use without consent and bar caching | Fine, with citation | Take the series from the IMF directly |
  | World Bank WDI | CC BY 4.0 (catalog) | Fine | Fine |
  | World Bank Pink Sheet, MUV | No license on the page or in either workbook. The dataset terms default to CC BY 4.0 but restrict third-party series. The workbook credits Bloomberg (about 55 series), Refinitiv (15), S&P Global (11), Oil World (11), ISTA Mielke (11) and Platts (8) | Fine as model inputs | Confirm with the Bank |
  | UCDP | CC BY 4.0, cite the listed papers; API 5,000 requests a day with a token | Fine | Fine |
  | ViEWS | No data license on its site or API; code is MIT | Owner handles | Written terms |
  | SIPRI | Non-commercial only | Dropped (D-033) | — |
- **SIPRI dropped (D-033 rejected).** Its row was removed from the design doc (rev 78).
- **Crimea (D-038).** The old dashboard's echarts world map already puts Simferopol, Sevastopol and Kerch in Ukraine. world-atlas (Natural Earth's de facto layer) puts them in Russia at the 110m and 50m scales.
- **Domains** (registry RDAP, 2026-11-25):
  - pressure-points.org, pressurepoints.app, .io, .world, .global and .dev were unregistered.
  - pressurepoints.com is parked with Afternic, so it is probably for sale.
  - pressurepoints.org, .net and .info, and pressure-points.com, are taken.
  - Alternatives with free domains: Strainpoint (.com, .org, .app), Kindling Index (.com, .org, .app), Shock Atlas (.org, .app).
- **Scenario tool plan** ([plan doc](https://claude.ai/artifact/CJ8s1pgKbdsKqeWdvhgyV4)):
  - Users: analysts, researchers, desk officers, journalists, business professionals, government planners and policy wonks.
  - Screens and wireframes.
  - The release contract.
  - The stack: SvelteKit, Observable Plot, a Web Worker, a static host.
  - Phases.
  - Its open questions, answered by the owner:
    - Release files stay app internals; there are no downloads for now.
    - Users can vary buffers.
    - English only; monthly releases; no accounts.
    - Both input modes, with commodity sliders only for a country's top three imports and exports.
    - A supply-disruption control.
    - A light gray theme.
  - The owner first asked that no data leave the app, then withdrew that the same day, so the browser computes each scenario.
  - Now marked on hold at its top.
- **Design doc** (rev 78 → 85):
  - The SIPRI row is removed.
  - "Proposed: contagion through trade (D-035)".
  - "What users get" is rewritten around the scenario tool, and Alerts dropped.
  - "Requirements from the scenario tool".
  - "Data timing and lags (D-036)".
  - A licensing note under the data sources, and a Rollout link to the plan.
  - Risks: "primary user" and "commercial use" ticked; new questions on the exposure window (now decided), food inflation and currency depreciation, and D-035.
- **DECISIONS.md:**
  - D-033 rejected; D-035 proposed; D-036, D-037, D-038 and D-039 accepted.
  - D-019 notes the owner's go-ahead on ViEWS.
  - D-034 notes D-036.
  - D-003's status now says committed.
- **Prototype, then archived (D-039).** The owner installed Node v26.13.1 and npm 11.20.
  - **Built in `app/`:**
    - A SvelteKit 3 app on a simulated release from `R/export_release_mock.R`: random numbers, a fixed seed, 174 real countries, 400 draws, 4.8 MB.
    - A TypeScript scenario engine with an exact Shapley split by channel, run in a Web Worker.
    - `R/scenario_reference.R`, the same math in R, writing golden files.
    - Scenario state carried in the URL.
    - A map with the Crimea fix.
    - Scenario, country, compare and methods pages.
  - **Checks:**
    - 20 of 20 tests passed. The engine matched R within 1e-6 percentage points on 4 scenarios × 15 countries. The bridge identity held: normal-price risk plus channel parts equals scenario risk.
    - Svelte-check found 0 errors, and the static build was 5.3 MB.
    - Screenshots of every page were taken at desktop and phone width.
  - **Moved** to `archive/scenario/` (`app/` and the two R scripts), with a README on how to restore it.
  - `config.R` and `.gitignore` are back to their committed state; restoring the prototype needs their two lines back.

**Why / decisions**
- **Derived values only:** release files hold estimates, draws, weights and indices, never Comtrade records or vendor prices. A later sale then needs permissions, not a rebuild (D-037).
- **Lagged trade weights (D-036):** Comtrade's delays can't then hold up a monthly release. Weights fixed before the shock also suit the shift-share argument.
- **D-035 supply route first:** its data is in hand. The demand route needs total bilateral trade, either Comtrade's all-goods total (about 2,400 calls) or IMF trade-direction data.
- **The prototype's design choices** are listed in D-039. They are under review with the rest of the dashboard.

**What failed**
- **Vitest from a lowercase `c:\` working directory** loads itself twice, and every test fails with "Cannot read properties of undefined (reading 'config')". Running from `C:\...` works; changing directory inside `vite.config.ts` is too late.
- **Headless Edge `--screenshot` with `--virtual-time-budget`** stalled the Web Worker; the page stayed on "Loading the release…". Driving Edge over the DevTools protocol (a small Node script) worked, and caught console errors.
- **SvelteKit 3 navigation API:**
  - `replaceState` is deprecated.
  - `goto` no longer takes `keepFocus` or `noScroll`.
  - The fix: `goto(url, { state, shallow: true, replace: true, reset: false })`.
- **A long-running dev server**, after many edits and a build, showed wrong slider values (0% for preset moves). A fresh build showed the right ones.
- **The root `.gitignore` ignores `*.html`**, which would drop a SvelteKit app's `src/app.html`. Any future app needs the exception.
- **Lookups:**
  - rdap.org rate-limited after about 10 lookups (HTTP 429), so the registries' own RDAP servers were used.
  - DNS is no guide to registration: pressure-points.com is registered but has no name servers.
  - The World Bank summary-terms page returned 403, and no Pink Sheet license was found anywhere.

**Open threads**
- **Extension download:** 955 country-years left. Source `run_comtrade_update.R` once per UTC day:
  - November 26: 495 calls, about 4 hours.
  - November 27: about 460 calls, then the build steps run on their own.
- **Dashboard rethink (owner, D-039).**
  - The plan doc is on hold, and the prototype is in `archive/scenario/`.
  - Afterwards, revisit the design doc's "What users get" and "Requirements from the scenario tool".
  - Domain or name still to choose. Consider registering pressure-points.org and pressurepoints.app; run a trademark search first.
- **Design doc review (owner):** the gate for all modeling. Its open questions:
  - the go/no-go threshold (proposed);
  - food inflation and currency depreciation in the shock part;
  - D-035 adoption, and which data for its demand route.
- **Before any sale (D-037):**
  - IMF permission;
  - Pink Sheet terms;
  - ViEWS written terms (owner);
  - the IMF commodity series from the IMF instead of FRED.
- **Live database:** bronze and silver pick up D-032 and the retired codes at the next `ingest_comtrade.R` and `compute_silver_comtrade.R` run (the build steps after the downloads finish).
- **Manufactured features:** arms-import surges and chip-supplier dependence wait for the design-doc review.
- **Still to do (D-029):** the USGS and Kimberley price checks.
- **Forecast plan:**
  - The UCDP Candidate and ViEWS refresh routines, and the country-month panel.
  - V-Dem is deferred (D-026).
  - The owner to ask the ViEWS team for pre-2021 forecasts and 2016–2021 backcasts.
- **Remediation:**
  - The `.env` key rename is resolved: the owner confirmed only `COMTRADE_API_KEY` remains.
  - The 3-month-smoothing script waits for the Phase 3 decision.
  - `fix/comtrade-download` is merged and can be deleted.
  - Phase 3 not started; other phases re-planned (D-030).
- **Dashboard copy, narratives:** the Shiny copy still has the WGI table and the old tiers until it is next copied. 2 of 835 stored narratives mention governance in passing.
- **Commit:** uncommitted: DECISIONS.md, LOG.md, CLAUDE.md. `archive/` is gitignored, so the prototype stays local.

**Notes for picking this up**
- **Restoring the prototype:** `archive/scenario/README.md` explains how. Reusable parts:
  - the R-reference golden tests;
  - the Crimea fix and its test (`app/src/lib/geo/world.ts`);
  - the URL codec.
- **Screenshot script:** the DevTools one lived in the session scratchpad and won't survive a reboot. The memory note on the local toolchain describes the approach.

### Extension download day 3 (no repo changes; D-027)

**Task:** day 3 of the extension-code download.

**What changed**
- **Run:** `run_comtrade_update.R`, 01:58–05:45 UTC on November 25, exit 0, 495 calls. 311 with data, 184 no data, 0 errors.
- **Covered:** HRV 2019 onward, then Haiti through Mali. Mali has 11 of its 14 years.

  | Extension manifest | Nov 23 | Nov 24 | Nov 25 | Total |
  |---|---|---|---|---|
  | Calls made | 478 | 495 | 495 | 1,468 |
  | With data | 303 | 340 | 311 | 954 |
  | No data reported | 175 | 154 | 184 | 513 |
  | Errors outstanding | 0 | 0 | 0 | 0 |

  104 of 173 countries are complete, 954 CSVs are in `data/comtrade_csv_ext/`, and 955 country-years are left. Every country-year still took one call; the largest file is still DEU 2025.

**What failed**
- **Session closed by accident** about 8 minutes into the run. The R process and the shell that launched it both survived, and the run finished normally; a watcher on the R process reported the end.

**Open threads**
- In the entry above.

## 2026-11-24

### Extension download day 2; daily cap raised to 495 (committed in 7798563; D-003, D-027)

**Task:** continue the extension-code download (D-027), and set the daily cap so it finishes on day 5.

**What changed**
- **Day 2 run** (`run_comtrade_update.R`, 01:15–05:10 UTC, exit 0): 480 calls.
  - Steps 1–6 found nothing to do; the World totals check matched again without new calls.
  - Step 6b: 333 ok, 146 no data, 1 error (ESP 2022, HTTP 500). It covered 2013–2014 for day 1's 40 countries, every year for CUB through GRC, and HND 2013–2018.
- **Daily cap 480 → 495** (owner, so the download ends on day 5): `DAILY_CALL_BUDGET` in `R/ingest_comtrade_download.R`; the README line follows. A no-call preview showed 1,465 left and 15 calls left today; offline tests 223 pass, 0 fail.
- **Second run on today's 15 calls** (18:43–18:51 UTC, exit 0): the ESP 2022 retry succeeded (35,901 rows, 12 months); HND 2019–2026 no data; HRV 2013–2018 ok.

  | Extension manifest | Nov 23 | Nov 24 | Total |
  |---|---|---|---|
  | Calls made | 478 | 495 | 973 |
  | With data | 303 | 340 | 643 |
  | No data reported | 175 | 154 | 329 |
  | Errors outstanding | 0 | 0 | 0 |

  70 countries started; 643 CSVs in `data/comtrade_csv_ext/`. Every country-year took one call; the largest file is DEU 2025 (56,796 rows), well under the 100k cap.
- **LOG:** the 2026-11-23 manufactured-goods entry's Commit thread now says `725ba33`.

**Why / decisions**
- After day 2, 1,465 were left: just over three days at 480 (1,440). At 495, days 3–5 give 1,485, so 35 spare after today's 15, for retries or a file that needs a second call.
- 495 stays 5 under the free tier's 500; a quota error (429) stops the run cleanly, and the all-or-nothing file write loses nothing.

**What failed**
- ESP 2022 got HTTP 500 (a Comtrade server error) on day 2; the same-day retry worked.

**Open threads**
- **Extension download:** 1,450 country-years left, from HRV 2019. Source `run_comtrade_update.R` once per UTC day on November 25, 26 and 27 (495 calls, about 4 hours each). The build steps run on their own after the November 27 run.
- **Design doc review (owner):** the gate for all modeling. Still describing the forecast as the product, and due for revision after the review: "What users get" and "Modeling approach". The new go/no-go row's threshold is a proposal.
- **Live database:** bronze and silver pick up D-032 and the retired codes at the next `ingest_comtrade.R` and `compute_silver_comtrade.R` run (the build steps after the downloads finish).
- **SIPRI (D-033):** decided after the design-doc review; open questions are the commercial-use status, deliveries versus orders, and smoothing.
- **Manufactured features:** arms-import surges and chip-supplier dependence wait for the design-doc review.
- **Still to do (D-029):** the USGS and Kimberley price checks.
- **Forecast plan:** UCDP Candidate and ViEWS refresh routines and the country-month panel; V-Dem deferred (D-026); owner to ask the ViEWS team for pre-2021 forecasts and 2016–2021 backcasts.
- **Remediation:** Phase 1: the `.env` key rename (owner), and the 3-month-smoothing script after the Phase 3 decision; `fix/comtrade-download` is merged and can be deleted. Phase 3 not started. Other phases re-planned (D-030).
- **Dashboard copy** still has the WGI table and the old tiers until it is next copied; **narratives:** 2 of 835 mention governance in passing; **dashboard redesign:** later, when the owner asks.
- **Commit:** these changes, with the 2026-11-23 headline entry's, are in `7798563`.

**Notes for picking this up**
- The manifest keeps one row per country-year, so a retried error replaces its row and the failed call drops out of the day's count: the manifest shows 494 calls on November 24, but 495 were made. Same-day retries can push the real count a call or two above the cap; the 5-call margin under 500 covers that.
- Run logs are in the session scratchpad (`comtrade_ext_day2.log`, `comtrade_ext_day2b.log`) and won't survive a reboot; the manifest is the durable record.

## 2026-11-23

### Headline reframed: extra conflict risk from external shocks (committed in 7798563; D-018, D-034)

**Task:** make the extra risk of violence from external economic shocks the project's goal, with the forecast as its engine and validation.

**What changed**
- **D-034 (accepted, owner):** the headline output is the extra risk of organized violence from external economic shocks, per country-month, with a credible interval, split by channel (food, fuel, fertilizer, export prices), plus scenario stress tests. D-018's status now says its headline role is superseded; its target, horizons and data stand.
- **CLAUDE.md:** the headline paragraph now describes the extra-risk goal, the forecast as engine and check, D2 and D3 as exposure and D1 as buffers.
- **Memory:** `project-direction` updated (description, the shift and why, the forecast kept as fallback); the MEMORY.md index line follows.
- **Design doc (rev 70 → 77), Summary, Goals and Validation only:**
  - Summary: the lead sentence and the "one question" sentence now state the extra-risk goal; a new first bullet, "The headline is the extra risk from shocks."
  - Goals: success means an analyst sees how much shocks add, by channel, and the estimate passes Validation. Goals list rewritten, extra risk first and the forecast as "the engine". Two non-goals reworded: ViEWS is the benchmark for the forecast engine; causal readings only where prices are outside a country's control and weights are fixed in advance.
  - Validation: a new lead (the extra risk can't be checked against outcomes directly); a fourth nested model, without the shock terms, so the key comparison is (4) against (3); new items for placebo tests, simulation recovery and exogeneity; a criterion row, "CRPS skill over the same model without shock terms", threshold marked **proposed** (above zero at horizons 3–24 for at least one violence type).

**Why / decisions**
- The forecast alone mostly reflects conflict history, where ViEWS is already strong; the commodity data's value is the shock attribution (the Morgan–Reinhardt thesis). The forecast stays because the extra risk is computed from it, its out-of-sample skill is the only outside check, and it is the fallback product if shock effects prove small.
- ViEWS already enters the design as an input with a nested comparison, so the reframing extends that rather than reopening D-019.
- Known episodes for checks must fall inside the data window (2015 on, 2013–2014 burn-in): the 2014–15 oil collapse and the 2022 spike qualify; the 2007–08 and 2010–11 food spikes do not.

**Open threads**
- **Design doc review (owner):** the gate for all modeling. Still describing the forecast as the product, and due for revision after the review: "What users get" and "Modeling approach". The new go/no-go row's threshold is a proposal.
- **Live database:** bronze and silver pick up D-032 and the retired codes at the next `ingest_comtrade.R` and `compute_silver_comtrade.R` run (the build steps after the downloads finish).
- **SIPRI (D-033):** decided after the design-doc review; open questions are the commercial-use status, deliveries versus orders, and smoothing.
- **Manufactured features:** arms-import surges and chip-supplier dependence wait for the design-doc review.
- **Extension download:** day 1 done (478 country-years); about 1,944 left. Source `run_comtrade_update.R` once per UTC day from 00:00 UTC on November 24 until done, around November 28. Its build steps then run incrementally.
- **Still to do (D-029):** the USGS and Kimberley price checks.
- **Forecast plan:** UCDP Candidate and ViEWS refresh routines and the country-month panel; V-Dem deferred (D-026); owner to ask the ViEWS team for pre-2021 forecasts and 2016–2021 backcasts.
- **Remediation:** Phase 1: the `.env` key rename (owner), and the 3-month-smoothing script after the Phase 3 decision; `fix/comtrade-download` is merged and can be deleted. Phase 3 not started. Other phases re-planned (D-030).
- **Dashboard copy** still has the WGI table and the old tiers until it is next copied; **narratives:** 2 of 835 mention governance in passing; **dashboard redesign:** later, when the owner asks.
- **Commit:** this entry's edits (LOG.md, DECISIONS.md, CLAUDE.md) are in `7798563`; everything earlier is in `725ba33`.

### Manufactured goods kept apart; health codes retired; SIPRI arms transfers reviewed (committed in 725ba33; D-029, D-032, D-033)

**Task:** decide what 3002 was for, keep chips, magnets, arms and explosives out of commodity totals without losing them (option 2), and look into SIPRI arms transfer data.

**What changed**
- **3002 and 3004 retired (owner, D-029):** 3002 ("vaccines and blood products") is by value mostly biologic drugs, and 3004 is medicaments; both are manufactured and unpriced. They are `in_data` FALSE and stay in the download list. Active codes: 224 (216 commodity, 8 manufactured).
- **`manufactured` flag (D-032):** a new last column in `data/comtrade_price_crosswalk.csv` and `data/all-commodity-codes.csv`; 1 for 8541, 8542, 850511, 93, 8710, 8806, 3602, 3603 and the retired 3002 and 3004. Backups before the change: `data/old/*_before_manufactured_2026-11-23.csv`. The downloader, build and price step read both files by column name, so the extra column is safe.
- **`R/ingest_comtrade.R`:** `cmd_meta` carries `manufactured`; the commodity view `comtrade_raw` joins only `broad_heading = 0 AND manufactured = 0`; a second view, `comtrade_manufactured`, feeds the new section F, which writes `bronze.comtrade_manufactured_trade` (country, year, flow, group: constant and nominal value, mirror share, months reported, partners, partner HHI, top partner and its share).
- **`R/compute_silver_comtrade.R`:** its `comtrade_raw` view also requires `manufactured = 0`.
- **Checked on a scratch copy of the database** (`ingest_comtrade.R` run there, not on the live file):
  - `bronze.cmd_meta`: 216 commodity codes, 8 manufactured; 283523, 3002 and 3004 gone.
  - No manufactured code in any commodity table.
  - `comtrade_manufactured_trade`: rows for 120 countries for semiconductor imports and 82 for arms imports (2015–2026), mostly from partner reports until the extension downloads finish.

  | 2023 imports | Tracked total before | After | Food share before | After |
  |---|---|---|---|---|
  | Australia | $69.8bn | $56.4bn | 6.3% | 7.9% |
  | Argentina | $14.7bn | $11.9bn | 6.7% | 8.3% |
  | Azerbaijan | $4.3bn | $3.7bn | 30.2% | 35.6% |

  The drops include the retired health codes (Australia's 3002 alone was $4.6bn). Australia's 2023 arms imports: $525m from 55 partners, 41% from the US; semiconductors $1.8bn, 79% from China.
- **Silver, same scratch copy:** `compute_silver_comtrade.R` ran in 7.5 minutes with no errors. 2023 shares in the silver group tables (D3 export independence is 1 minus the priced share):

  | | Food share of imports (D2) | Priced share of exports (D3) |
  |---|---|---|
  | Australia | 0.063 → 0.079 | 0.930 → 0.941 |
  | Argentina | 0.067 → 0.083 | 0.911 → 0.927 |
  | Azerbaijan | 0.302 → 0.356 | 0.985 → 0.985 |
  | Angola | 0.293 → 0.316 | 0.953 → 0.953 |
  | Armenia | 0.107 → 0.114 | 0.579 → 0.588 |

  Only reporters whose extension files reached the parquet before the rebuild show a change so far.
- **SIPRI review (D-033, Proposed):** see Why / decisions.
- **Docs:** D-029 status (health codes), D-032 added (accepted), D-033 added (proposed). CLAUDE.md: the price-tier line notes the flag and the new table; the code-set line now says the extension codes start in 2013 (burn-in), and warns against editing `run_comtrade_update.R` during a run. Design doc (owner's request): a SIPRI row in the data-sources table, Geopolitics layer, marked proposed (rev 70).

**Why / decisions**
- **Keep manufactured goods, apart (owner):** chips, magnets, arms and explosives stay in the data. D2 and D3 come from the earlier project, but the owner keeps them as economic inputs. Option 2 keeps their commodity meaning clean.
- **SIPRI Arms Transfers Database, what was found:**
  - Covers major conventional weapons from 1950 to 2025; updated once a year (latest 9 March 2026), and each update replaces all earlier data.
  - Values are trend-indicator values (TIV): a volume measure of military capability built from unit production costs, not prices or sales. SIPRI advises using them for trends, shares and volume comparisons.
  - Excludes small arms and light weapons (except portable guided missiles), artillery under 100 mm, ammunition, trucks, components and services. Comtrade chapter 93 covers much of that, so the two complement each other.
  - **Access:** the app's "Download as CSV" buttons post a JSON filter to public routes on `atbackend.sipri.org/api/p/trades/`: `import-export-csv/` for TIV tables and `trade-register-csv/` for deal-level registers. No login is needed; the routes are undocumented. SIPRI also takes bulk-access requests.
  - **Terms:** free for non-commercial use with citation; reproducing more than 10% of a data set needs permission; commercial use needs a license.
  - **Research:** Pamp et al. (2018, *JPR*) find arms imports raise the odds of civil-war onset, using instruments. A 2026 working paper (Balestra and Caruso) finds delivery spikes precede onset in Sub-Saharan Africa. Other studies are mixed, and none found is an out-of-sample forecast.
  - **Fit for the forecast:** annual and lumpy, available with a lag of about two and a half months after the year ends. It would enter as a lagged annual feature, like V-Dem.

**What failed**
- **SIPRI pages in the fetch tool:** both sipri.org pages timed out twice, and armstransfers.sipri.org is a JavaScript app with no readable text. Reading the app's script from R (`httr`) worked; that is how the export routes were found.

**Open threads**
- **Live database:** bronze and silver pick up D-032 and the retired codes at the next `ingest_comtrade.R` and `compute_silver_comtrade.R` run (the build steps after the downloads finish), followed by the models if scores are needed.
- **SIPRI (D-033):** the owner decides after the design-doc review; open questions are the commercial-use status, deliveries versus orders, and smoothing.
- **Manufactured features:** arms-import surges and chip-supplier dependence wait for the design-doc review.
- **Extension download:** day 1 finished at 22:27 UTC on its 478-call budget: 478 country-years (303 ok, 175 no data; 40 countries), 2015–2026 only.
  - Left: about 1,944 country-years (1,598 for 2015–2026 plus 346 for 2013–2014). Source `run_comtrade_update.R` once per UTC day until done, around November 28; day 2 can start after 00:00 UTC on November 24.
  - Its build steps then run incrementally and pick up the new extension CSVs.
- **Still to do (D-029):** the USGS and Kimberley price checks.
- **Forecast plan:**
  - The owner reviews the design doc first; no modeling before that.
  - Then the UCDP Candidate and ViEWS refresh routines and the country-month panel.
  - V-Dem is deferred (D-026).
  - Owner to ask the ViEWS team for pre-2021 forecasts and 2016–2021 backcasts.
- **Remediation:**
  - Phase 1: the `.env` key rename (owner); the 3-month-smoothing script after the Phase 3 decision. GitHub may keep old commits reachable by ID for a while; GitHub Support can purge them. `fix/comtrade-download` is merged and can be deleted.
  - Phase 3 (the silver fixes) not started; it includes the 3-month smoothing decision.
  - The other phases will be re-planned (D-030).
- **Dashboard copy** (`shiny/data/georisk.duckdb`) still has the WGI table and the old tiers until it is next copied from the pipeline database.
- **Narratives:** 2 of 835 stored narratives mention governance in passing; they change at the next narratives run.
- **Dashboard redesign:** later, when the owner asks.
- **Commit:** these changes (LOG, DECISIONS, CLAUDE.md, the two R scripts) are in `725ba33`; the two CSVs are in `data/` and gitignored.

**Notes for picking this up**
- **Silver needs the new bronze first:** `compute_silver_comtrade.R` reads `bronze.cmd_meta.manufactured`, which exists only after `ingest_comtrade.R` has run with this change. The pipeline order already does that.
- **`R/compute_silver_comtrade_3monrollsum.R` doesn't parse** (a stray `==` at line 950 since the initial commit). Nothing sources it.

### Repo cleanup: stale files archived, WGI removed, legacy branding removed (committed 2026-11-23 as d886405, after the history rewrite; D-001, D-009, D-024, D-026, D-031)

**Task:** Phase 1 hygiene. Move files that nothing uses out of the tracked tree, remove WGI from the pipeline, remove the legacy branding from the working tree, and drop the scratch code from `run_pipeline.R`.

**What changed**
- **Archived to `archive/2026-11-23_repo_cleanup/`** (gitignored; repo paths kept; D-031): 20 tracked files plus `data/raw_wgi/`, 21 files in all. Git shows the 20 as deletions.

  | Files | Why |
  |---|---|
  | `R/compute_narratives.R` (old), `R/compute_narratives_New.R` | The pipeline ran `compute_narratives-4-14.R`; 748 and 44 lines differ from it |
  | `shiny/old/` (3), `shiny/old_server.R`, `old_1server.R`, `old_ui.R` | Old app copies; the app loads only `global.R`, `ui.R`, `server.R`, `www/style.css` |
  | 4 CSS files in `shiny/www/` (two legacy branding), root `style.css` | Not loaded by the app |
  | `shiny/check.csv` (5.5 MB), `shiny/files.zip`, `R/brms.pdf` | Scratch output; the brms manual |
  | `shiny/wireframe_v2.txt`, `wireframe_v5.txt`, the legacy logo | Owner's call; the logo is replaced by a wordmark |
  | `R/ingest_wgi.R`, `data/raw_wgi/` (the 2025 Excel file) | WGI removed (D-026) |

- **Renamed** `R/compute_narratives-4-14.R` to `R/compute_narratives.R`, the name the README already used; `run_pipeline.R` sources it.
- **WGI removed (D-026):**
  - `compute_context_layer.R`: the WGI block, join and summary lines are gone; blocks renumbered 1–5. `gold.context_indicators` loses `regulatory_quality`, `control_of_corruption`, `governance_score`, `governance_available` and `governance_weak`.
  - `compute_tiers.R`: the flag boost counts reserves, external debt and debt service only.
  - `compute_narratives.R`: the WGI line in the context panel and the weak-governance flag are gone.
  - The `ingest_worldbank.R` header note, the `run_pipeline.R` toggle, and the README and indicator-guide WGI passages are gone.
  - **Live database** (backup first: `data/old/georisk_before_wgi_removal_2026-11-23.duckdb`, 157 MB): reran `compute_context_layer.R`, `compute_tiers.R` and `compute_changes.R`, and dropped `bronze.wb_wgi_raw`. No WGI table or column is left.

  | Tier effect (3,623 country-years) | Count |
  |---|---|
  | Drop one tier (weak governance was their only flag) | 198 |
  | Unchanged | 2,486 |
  | Too few dimensions for a tier, before and after | 939 |
  | Drops per year, 2020–2024 (of 173 scored) | 11, 13, 15, 13, 15 |
  | Drops in 2025 | 0 |

  A scratch run beforehand gave the same counts. D1 and D2 monthly score sums are identical before and after, so `compute_changes.R` rewrote the posterior tables without changing them.
- **Legacy branding (D-001, D-024):**
  - The topbar logo is a "Pressure Points" text wordmark (`.topbar-wordmark`: Oswald 600, the existing primary color).
  - The "About" panel, the indicator guide's title and overview, and the stylesheet header say Pressure Points.
  - The legacy-named CSS color tokens are `--brand-*` (73 uses), the main-area class is `app-main`, and the utility classes are `text-brand-*` and `bg-brand-*`. Colors are unchanged.
  - Deleted two unused legacy-named helpers in `global.R` (a palette vector, an echarts grid wrapper) and the commented key line in `config.R`.
  - A search for the old name across tracked and untracked files, outside `data/`, `docs/` and the archives, finds nothing.
- **`run_pipeline.R`:** the scratch code after the narratives step (old lines 130–209) is deleted (owner). It included the "enters 2025" → "enters 2026" rewrite written back to `gold.narratives`, a reference to an undefined `check`, and CSV dumps.
- **Checks:** every edited script parses; tests 50, expectations 223, 0 failures. The app was not launched.
- **Committed by the owner** as `960cfa1` on `fix/comtrade-download`: everything since `20aa706`.
- **History rewrite, steps 1–5 of D-001** (owner's go-ahead):
  1. `main` fast-forwarded locally to `960cfa1` (`git fetch . fix/comtrade-download:main`); nothing pushed.
  2. `git-filter-repo` installed with `pip --user` (version a40bce548d2c); run it as `python -m git_filter_repo`.
  3. Full mirror backup of the original history: `..\geopolitical-risk-backup.git` (all four refs; deleted after the push, owner's request).
  4. Fresh clone `..\geopolitical-risk-rewrite`, rewritten with `--invert-paths` for the 14 archived branded paths (the old app copies, wireframes, logo, four CSS files, root `style.css`, plus `check.csv` and `files.zip`, which holds an old app copy) and 14 `--replace-text` rules for the six kept files. The rule files are in the session scratchpad (`rewrite_paths.txt`, `rewrite_rules.txt`).
  5. Verified: no hit for the old name in any file, path, patch or message of any commit; the tip tree is identical to `960cfa1` (`ff0120c`); authors, dates and messages unchanged; `.git` went from 4.4 MB to 2.2 MB.

  | Commit | Original | Rewritten |
  |---|---|---|
  | Initial commit | `4a5f9f2` | `d1db234` |
  | small edit | `c89ef81` | `664848e` |
  | getting at it again | `20aa706` | `c189bd0` |
  | making moves… (today's work) | `960cfa1` | `d886405` |

  The old commits' `ui.R` now carries the wordmark, but their stylesheet has no rule for it. That only matters when checking out an old commit.
- **History rewrite, step 6** (owner: "do it yourself"):
  - GitHub had only `main`, at `20aa706`. Pushed from the rewritten clone with `--force-with-lease=main:<full 20aa706 id>`; GitHub `main` is now `d886405`.
  - Re-synced this repo: stashed the LOG and DECISIONS edits, fetched, `reset --hard origin/main` on `fix/comtrade-download`, `main` set to `origin/main`, stash popped cleanly. The tree is identical before and after (`ff0120c`), so no files changed.
  - Expired the reflog and ran `gc --prune=now`: the old commits are gone from this repo (`960cfa1` and `20aa706` no longer resolve), and no reachable commit contains the old name. The backup mirror still has the originals.
- **Docs:** D-031 added; D-009 superseded; D-001, D-024 and D-026 statuses updated; log titles and decision statuses marked committed. CLAUDE.md: the plain project name, the `--brand-*` tokens, the archive rule, `archive/` among the places to check before bringing code back, and the narratives layout line. The close-up-shop skill now only keeps the session record out of `docs/` and `archive/`.

**Why / decisions**
- **Archive, not delete (D-031, owner):** retired files go to the root `archive/` in a dated subfolder. This replaces D-009, which proposed deleting them. The owner lifted the earlier "leave `archive/` untouched" rule for this.
- **WGI removed surgically:** only the WGI parts went. The context layer, tiers and narratives otherwise work as before.
- **Held back:** `R/compute_silver_comtrade_3monrollsum.R` is unused, but it is the only implementation of the Morgan–Reinhardt 3-month price smoothing (`MR_SMOOTH_WIN = 3`). It goes after the Phase 3 smoothing decision.
- **The old database name stays** in the 49 `R/archive/` files changed by this morning's rename (owner's choice).
- **Narratives not regenerated:** that costs API calls, and only 2 of 835 mention governance.

**What failed**
- **Legacy names in the notes:** the first LOG and DECISIONS wording of the branding pass quoted the old token and helper names. Reworded; describe them as "legacy-named" instead.
- **Editing a script while Rscript runs it:** day 1 ended with `could not find function "ssage"`. `run_comtrade_update.R` was edited at 19:39 UTC (adding 2013–2014) while the 18:46 run was going, and Rscript reads its script as it goes, so it picked up a shifted line. It struck after the download stopped at its budget, so nothing was lost; the file itself is fine. Don't edit a script that a background Rscript is running.

**Open threads**
- **Extension download:** day 1 finished at 22:27 UTC on its 478-call budget: 478 country-years (303 ok, 175 no data; 40 countries), years 2015–2026 only, because the run started before 2013–2014 were added.
  - Left: 1,598 country-years for 2015–2026 plus 346 for 2013–2014, about 1,944, so four more full days and a short fifth. Source `run_comtrade_update.R` once per UTC day until done, around November 28.
  - Its build steps then run incrementally and pick up the new extension CSVs.
- **Still to do (D-029):** the USGS and Kimberley price checks.
- **Forecast plan:**
  - The owner reviews the design doc first; no modeling before that.
  - Then the UCDP Candidate and ViEWS refresh routines and the country-month panel.
  - V-Dem is deferred (D-026).
  - Owner to ask the ViEWS team for pre-2021 forecasts and 2016–2021 backcasts.
- **Remediation:**
  - Phase 1, nearly done. Still to do:
    - **After the rewrite:** GitHub may keep the old commits reachable by ID for a while; GitHub Support can purge them if that matters. The backup mirror and the push clone were deleted at the owner's request after the push was verified, so the original history no longer exists locally. `fix/comtrade-download` and `main` are the same commit; the branch can be deleted.
    - **`.env`:** the owner renames or removes the old-branded Comtrade key name.
    - The 3-month-smoothing script, after the Phase 3 decision.
  - Phase 3 (the silver fixes) not started; it includes the 3-month smoothing decision.
  - The other phases will be re-planned (D-030).
- **Dashboard copy** (`shiny/data/georisk.duckdb`) still has the WGI table and columns and the old tiers until it is next copied from the pipeline database. The app doesn't read the WGI columns.
- **Narratives:** 2 of 835 stored narratives (ETH overview, HTI D1) mention governance in passing, from WGI-era prompts. They change at the next narratives run.
- **Dashboard redesign:** later, when the owner asks.
- **Commit:** the LOG and DECISIONS updates made after the owner's commit are uncommitted; the code is all in `d886405` on GitHub `main`.

**Notes for picking this up**
- **`run_pipeline.R` still sources `compute_narratives.R` uncommented,** so sourcing it calls the LLM APIs. The other steps are commented toggles.
- **Git line endings:** with `* text=auto`, git warns that several LF working files will become CRLF on checkout. That's harmless; the repo stores LF.
- **Two CSS tokens are used but never defined** (`--border-light`, `--text-muted`), already so at `20aa706`.

### Build-chain rework, extension codes, full rebuild (committed 2026-11-23; D-021, D-022, D-025 to D-030)

**Task:** carry out the approved build-chain plan:
- the MUV deflator;
- the Pink Sheet fixes;
- every downloaded commodity, priced in tiers;
- safer writes.

Then start the extension-code download and rebuild everything.

**What changed**
- **Decisions recorded:**
  - D-021: thresholds are a soft gate.
  - D-022: approved, development origins 2016-01 to 2021-11.
  - D-025: MUV deflator.
  - D-026: V-Dem instead of WGI, deferred.
  - D-027: start year 2015, plus the extension codes, downloaded from 2013 as burn-in.
  - D-028: ViEWS mirror baseline, proposed and then withdrawn.
  - D-029: coverage and pricing.
  - D-030: remediation scope.
- **Code file** (`data/all-commodity-codes.csv`): 174 → 229 codes, 55 of them in the new `ext` set. New columns: `code_set`, `parent_code`, `conflict_mineral` (19 codes), `broad_heading` (14) and `note` (25 honest descriptions). The old file is kept as `_2026-11-23_backup.csv`.
- **Price crosswalk:** 227 active codes, every downloaded code except plywood: 109 Pink Sheet, 10 IMF via FRED, 83 Comtrade unit values, 25 exposure only. New columns: `price_fallback`, `parent_code`, `broad_heading`, `conflict_mineral`. 3103 is relabeled phosphatic fertilizers and priced with TSP. A backup is kept.
- **Downloader:**
  - `with_code_set()` and `run_comtrade_ext_download()` keep the extension codes in their own folders and manifest;
  - one daily budget covers every manifest;
  - `chunk_size_for()` splits a big reporter's request ahead of time, from its earlier downloads.
- **Build** (`R/ingest_comtrade_build.R`, rewritten):
  - reads both CSV folders, every column as text;
  - parent codes become remainders;
  - mirroring is decided per flow;
  - CIF/FOB ratios are recomputed on every build;
  - a drop-out guard removes partitions whose country-year no longer has data;
  - staged partition swaps;
  - a `mirror_pending.txt` marker so an interrupted build finishes its mirrors;
  - yearly batches;
  - the estimated-quantity flags are kept;
  - values stay nominal.
- **Price step** (`R/ingest_price_series.R`, rewritten), with new helpers in `R/deflator.R`, `R/pink_sheet.R` (including `download_pink_sheet()`) and `R/price_helpers.R`:
  - MUV deflation;
  - the Pink Sheet precision splice and staleness check;
  - FRED with a local cache (`data/raw_fred`) and the right unit for each series;
  - the unit-value tier;
  - fallbacks for discontinued series;
  - coffee priced by exporter;
  - per-country enrichment into a staging folder, swapped in only after the row and partition counts match.
  - `bronze.us_cpi_monthly` is dropped; `bronze.muv_monthly` and `bronze.comtrade_unit_values` are new.
- **Bronze and silver:** both read the parquet by column name and leave broad headings out. Silver reads 2013–2014 as burn-in (`BURN_IN_START_YR`).
- **Config:**
  - `START_YR` and `TS_START_YR` are 2015, `BURN_IN_START_YR` is 2013;
  - new entries `COMTRADE_EXT_*`, `PINK_SHEET_ANNUAL_XLSX`, `FRED_CACHE_DIR`.
- **Pink Sheet:** the current monthly file (through 2026M10) and the annual file are downloaded. The old monthly file is kept as `CMO-Historical-Data-Monthly_2026-03-10.xlsx`.
- **Other changes:**
  - The dashboard's copy is renamed `shiny/data/georisk.duckdb`.
  - The design doc is updated: name, data-source status, a "Data integration" section, the soft gate, D-022, V-Dem deferred.
  - American spelling is a standing rule (CLAUDE.md, memory); 8 fixes.
- **Not logged before, from 2026-11-21:** the Pressure Points name (D-024), and the close-up-shop skill adapted to this repo.
- **Tests:** 223 expectations, 0 failures (157 this morning).

**Full rebuild** (`FORCE_UPDATE = TRUE`, no API calls, 22.8 min; the build alone took 10.6)

| Check | Before (this morning's backup) | After |
|---|---|---|
| Parquet rows / partitions / codes | 19,660,961 / 2,689 / 108 | 33,698,179 / 2,939 / 226 |
| Constant / nominal, Sep–Nov 2025 | October 3.5% high (no CPI) | Flat 0.9914; provisional from July 2025 |
| MUV Dec→Jan change vs other months | n/a | 0.33% vs 0.30% average |
| 2026 rows priced (codes with a price tier) | Mar–Sep 2–3% | 99–100% every month |
| Coffee, DEU imports, June 2024 | All at the average | From BRA 5.476 (arabica), VNM 4.504 (robusta), FRA 4.990 (average) |
| World sugar 2015M01 | 0.338188708 | 0.3381887 (9,339 cells kept at full precision) |

- **Mirrors:** 3,961,155 rows in 1,248 partitions.
- **Remainders:** 1,617 negative remainders set to zero. US 2024 chapter-72 imports are $24.1bn after removing 7201–7205 ($7.8bn).
- **Price fallbacks:** barley from FRED from 2020-09; sorghum (2020-09) and shrimp (2023-11) from unit values. The owner confirmed all three after the rebuild.

**Why / decisions**
- **MUV over US CPI (D-025):** the owner found it easier to justify.
  - Monthly values come from log-linear interpolation between mid-year points, so there's no January step.
  - Months after mid-2025 hold the last level and are flagged provisional, rather than using World Bank forecasts.
- **Precision splice:** from 2026 the Pink Sheet rounds to one or two decimals (rounding noise up to about 1.6% for sugar). The archived value is used only where the new value is exactly the old one rounded. Any other difference counts as a revision.
- **Barley:** continued with FRED barley; the owner confirmed this after the rebuild. Over 2010–2020 its level ratio is 0.98 and the levels correlate at 0.97, though monthly changes correlate at only 0.47.
- **Extension codes:** a separate code set costs about 2,450 calls for 2013–2026. Adding the codes to the core set would mean re-downloading everything, about 5,900+ calls.
- **Broad headings are exposure only:** chapter 72 alone carried $431bn of 2023 imports and would swamp every share.
- **`critical_mineral` stays 0 in `bronze.cmd_meta`,** as before: mineral flows are tracked through USGS.
- **283523 retired (owner, after the rebuild):**
  - It is trisodium phosphate (HS 1992–2002), not triple superphosphate fertilizer. HS2007 merged it into 283529 (other phosphates).
  - Only HS2002 filers still report it: 7 reporters over 2010–2018 (PHL the most), at most $0.3M a year self-reported, none after 2018.
  - It had been in the fertilizer basket, priced with the Pink Sheet TSP series, a different product. Triple superphosphate is covered by 3103.
  - The crosswalk now marks it `in_data` FALSE and unpriced. It stays in the core download list, like plywood, so the download calls don't change.
- **Backup deleted** (owner): `data/backup_pre_build_2026-11-23/` (1.4 GB) is gone. The 3103 label in the code file now matches the crosswalk (it still read DAP).

**What failed**
- **curl to FRED:** from Git Bash it timed out (HTTP 000 after 60 s), while R's `httr` reached FRED instantly. Use R for FRED.
- **Shrimp from FRED:** rejected as a substitute. Level ratio 0.63, levels correlate at 0.69, monthly changes at 0.03: a different product.
- **sed:** `sed -i` in Git Bash strips CR from CRLF files, and `grep -c $'\r$'` miscounts. Use `perl -pi` or the Edit tool, and count line endings with `tr -cd '\r'`.
- **Inline R:** `Rscript -e` with pipes or quotes, and `Rscript /dev/stdin`, fail in this shell. Write a scratch script instead.
- **CIF/FOB comparison:** the March ratio cache was overwritten by the rebuild without a copy, so old and new ratios can't be compared. The new overall median is 1.139.
- **ViEWS mirror (D-028):** proposed, then withdrawn by the owner.
- **Database rename reached the gitignored archives:** `grep -rl ... R/ | xargs sed -i` also rewrote 49 files in `R/archive/` and `R/models/archive/` (72 occurrences of the old database file name, and CRLF stripped to LF). Never committed, so git can't restore them; found 2026-11-23 evening. Exclude archive folders from bulk edits.

**Open threads**
- **Extension download:** running. At 21:33 UTC it was at 298 of about 2,420 country-years (204 ok, 94 no data; 25 countries). Today's run stops at its 478-call budget.
  - Source `run_comtrade_update.R` once per UTC day until done, around November 28. It now includes 2013–2014.
  - Its build steps then run incrementally and pick up the new extension CSVs.
- **Still to do (D-029):** the USGS and Kimberley price checks.
- **Forecast plan:**
  - The owner reviews the design doc first; no modeling before that.
  - Then the UCDP Candidate and ViEWS refresh routines and the country-month panel.
  - V-Dem is deferred (D-026).
  - Owner to ask the ViEWS team for pre-2021 forecasts and 2016–2021 backcasts.
- **Remediation, not started:**
  - Phase 1: branding removal, history rewrite, retiring the WGI-using scoring code.
  - Phase 3: the silver fixes.
  - The other phases will be re-planned (D-030).
- **Dashboard redesign:** later, when the owner asks.
- **Commit:** the owner commits at the end of the day. Everything since `20aa706` is uncommitted.

**Notes for picking this up**
- **The price step must follow every build:** it computes `constant_value_2024`, which bronze and silver read.
- **After a successful run** there's no `comtrade_parquet_staging`, `comtrade_parquet_prev` or `_trash_comtrade_parquet` folder. After a failed check the staging folder is kept for inspection, and the parquet is unchanged.
- **FRED outage:** the cached copy in `data/raw_fred` is used, with a `[CHECK]` warning.
- **Months from July 2025** carry `deflator_provisional = TRUE` until the World Bank publishes MUV for 2026.
- **283523 rows** (136, 2010–2018) stay in the parquet until those partitions are rebuilt. Bronze and silver join only active crosswalk codes, so they drop them at the next `ingest_comtrade.R` run; no forced rebuild is needed.

### Comtrade update, Day 3 and the build; build-chain review; database renamed (committed 2026-11-23; D-023)

**Task:** finish the downloads, run the build (parquet → prices → bronze → silver), review the build-chain scripts, and rename the database.

**What changed**
- **Downloads finished:** the last 5 World totals for 2024 (2 calls). Nothing is left to download.
- **Backup first:** the DuckDB and the parquet were copied to `data/backup_pre_build_2026-11-23/` (1.4 GB).
- **Build:**
  - 242 changed CSVs rebuilt; mirrors recomputed for 2017–2019 and 2024–2026 (1,035,557 rows in 497 partitions).
  - Timing: build 1.2 min; prices and bronze about 2 min; silver done by 17:12 UTC.
  - The price step's row-count check held.

| Check | Before | After |
|---|---|---|
| Parquet rows / partitions | 19,660,961 / 2,689 | 21,692,476 / 2,939 |
| 2017 countries with own data / any data | 63 / 96 | 121 / 173 |
| 2025 import value from mirrors, Nov / Dec | 0.43 / 0.51 | 0.19 / 0.19 |

- **Database renamed:**
  - `data/econrisk_2015.duckdb` copied to `data/georisk.duckdb` (byte-identical) and made `DB_PATH`.
  - `run_pipeline.R` now uses `DB_PATH` instead of a hard-coded path.
  - Docs and script headers updated.
  - The old file and the dashboard's copy (`shiny/data/econrisk_2015.duckdb`) were left in place.

**Review findings** (build, price and bronze scripts; nothing fixed yet, waiting on the owner)
- **October 2025 has no US CPI.** 109,623 self-reported rows fall back to nominal values: about +3.5% against September (103.54) and November (103.33).
- **Coffee import prices are routed by the importer, not the exporter.** In 2024, 38,458 import rows ($49.1bn) get the average of the two varieties.
- **The CIF/FOB ratio cache dates from 2026-03-16.** It is only refreshed under `FORCE_UPDATE`.
- **The Pink Sheet file runs only through 2026M02.** 2026 rows are 93% priced in Jan–Feb but 2–3% in Mar–Sep.
- **Robustness:**
  - The price step and mirror step rewrite partitions in place, with no staging folder.
  - `ingest_comtrade.R` reads the parquet without `union_by_name`.
  - Mirroring coverage is decided per country-month, not per flow (306 months, 2 of them since 2024).
- **Checked and fine:**
  - readr type guessing (no values lost in 4 large files);
  - the direction of the CIF/FOB adjustment;
  - incremental pick-up of changed CSVs.

**Why / decisions**
- The owner questioned deflating everything with US CPI. Recommended instead:
  - nominal USD for shares, weights and prices;
  - the goods' own prices to turn values into volumes;
  - import bill ÷ export earnings or ÷ GDP for burden;
  - the World Bank MUV index for real USD levels, if needed.
- This is a methodology change: not yet a decision; to become D-025 once the owner chooses.

**Open threads**
- Owner approvals:
  - the build-chain fixes;
  - the deflator approach (D-025);
  - whether to rename the dashboard's database copy;
  - D-022 backtest windows.
- Owner actions:
  - download the current Pink Sheet file;
  - remove the legacy-branded key line in `.env`;
  - delete `data/econrisk_2015.duckdb` and the backup folder when satisfied.
- After the fixes: a full rebuild (`FORCE_UPDATE = TRUE`, no API calls).
- Paused: the forecast build (Candidate → final revision model, backtest harness, ViEWS baseline) and remediation Phases 1–6.
- Uncommitted: everything since `20aa706`, on `fix/comtrade-download`.

---

## 2026-11-21

### Comtrade update, Day 2 (`run_comtrade_update.R`, committed 2026-11-23; D-023)

**The run** started at 00:05 UTC on 2026-11-22 (19:05 local on 2026-11-21) and finished at 01:49 UTC. It used the full budget of 480 calls, with no errors.

| Step | Result | Calls |
|---|---|---|
| World totals 2014, retry | The 20 that failed with HTTP 500 on Day 1 (CIV to GBR) all came through. World totals for 2010–2023 and 2026 are now complete. | 2 |
| 2025 refresh | All 173 refreshed: 92 ok, 81 no_data. | 294 |
| 2024 re-checks | 88 re-checked. | 176 |
| World totals 2024 | 4 of 5 batches done (80 country-years). Batch 5 (5 reporters, UKR to ZWE) is waiting for budget. | 8 |

**2025: March download vs. now** (self-reported months)
- **Reporters:** 77 → 92.
- **With all 12 months:** 15 → 85.
- **Short:** the 7 reporters still short have 1 to 11 months.
- **Dropped out:** none of the March reporters.

**2024 re-checks**
- **Newly reported:** 5 of the 81 no-data countries now have data: BHR, GHA, KHM, OMN, YEM. 2024 is now 97 ok, 76 no_data.
- **The 7 short ones:** AGO, COL, KWT and MAR now have all 12 months. CPV still has 4, and KAZ and MWI still have 2.

**Left:** World totals for the 5 reporters in 2024 batch 5 (2 calls), then the build (Steps 8–11). Nothing ran on 2026-11-22 UTC.

### Comtrade update, Day 1 (`run_comtrade_update.R`, committed 2026-11-23; D-023)

**The run** used the full budget of 480 calls, ended at 06:00 UTC with exit code 0, and made no 414s or quota stops.

| Step | Result | Calls |
|---|---|---|
| 1. Rest of 2026 | 46 done: 18 with data, 28 with none. 2026 is now 78 ok, 95 no_data. Latest month among the 18: 3 to 9; none yet has 12. | 92 |
| 2. 2017 backfill | 77 done: 58 with data (54 with all 12 months), 19 with none (e.g. IRN, IRQ). 2017 is now 121 ok, 52 no_data: all 173 countries are settled. | 154 |
| 3. Repairs | THA 2018: 33,534 rows, 12 months. BIH 2019: 11,056 rows, 12 months. Both chunks are present now. | 4 |
| PHL World check | Match: 1,557 World rows from the main download and 1,557 from World-only, 0 unmatched, largest value difference 0. | 2 |
| 4. World totals 2010–2023, 2026 | 1,582 of 1,602 written to `data/comtrade_world/`. One batch failed with HTTP 500 (2014, 20 reporters CIV to GBR, logged as `error`). | 175 |
| 5. 2025 refresh | 26 of 173 done (AFG to BWA): 14 with data, 12 with none. CAF was cut off at the budget and logged as `interrupted`. | 53 |
| 6. 2024 | Not started: the budget was spent. | 0 |

**What the 2025 refresh changed.** Self-reported months in the March parquet compared with the new files:
- Of the 14 with data, 13 now have all 12 months. In March only 4 of them did (AUS, BIH, BRA, BTN).
- Examples: ARG 9 → 12, AZE 9 → 12, BGR 9 → 12, BEL 11 → 12.
- AGO and BDI are new reporters: no 2025 data in March, now 12 and 11 months.
- Row counts are not comparable between the CSV and the parquet, because the build collapses rows. AUS 2023, which is unchanged, has 23,220 CSV rows and 15,454 parquet rows.

**Left:** 347 country-years, about 482 calls (294 + 176 + 10 + 2). That is just over one day's budget of 480, so the last World totals batch for 2024 runs on Day 3.
- the rest of 2025: 146 to refresh plus CAF;
- the 2024 re-checks: 88;
- World totals: 92 for 2024, and the 20 failed in 2014.

The build waits until nothing is left. **Next:** source the script again after 00:00 UTC.

---

## 2026-11-20

### Comtrade: why the 2026 run stalled, refresh plan, World totals (committed 2026-11-23; D-023)

**The stall**
- The owner's run logged PER at 21:31 UTC, then nothing. The daily quota was spent (the owner had made an earlier run that day).
- comtradr retries any 403/429 that carries `Retry-After` and sleeps for that many seconds, which can be hours. The R session (VS Code terminal) was still alive and asleep at 00:07 UTC, with no open connection.
- No World files exist: that session had loaded the script before Step 1b.

**Checks on the existing files** (parquet, self-reported rows)
- **Download dates:** all 2010–2025 files date from 3–10 March 2026.
- **Missing chunks:** THA 2018 and BIH 2019 have no rows from commodity chunk 2; both countries do in their other years. LSO 2010/2017, SDN 2010 and TGO 2010 are sparse but have both chunks.
- **Reporters and missing months:**

  | Year | Reporters | Short of 12 months |
  |---|---|---|
  | 2020 | 117 | 4 |
  | 2021 | 112 | 0 |
  | 2022 | 114 | 4 |
  | 2023 | 107 | 0 |
  | 2024 | 92 | 7 (AGO, COL, CPV, KAZ, KWT, MAR, MWI) |
  | 2025 | 77 | 62 |

- **World-only URLs** (built offline):

  | Request | URL length (characters) |
  |---|---|
  | Today's request: 1 reporter, 87 codes, all partners | 895 |
  | World only: 20 reporters, 87 codes | 1,006 |
  | World only: 20 reporters, 174 codes | 1,651 (too close to the limit) |

- **Historical codes:** comtradr adds them to some reporters, e.g. DEU = 280 and 276, USA = 842 and 841.
- **2026 files:** `reporter_iso` matches the file name in all 60.

**Changes**
- `R/ingest_comtrade_download.R`:
  - `comtrade_request()` builds and processes requests with comtradr's own functions, but performs them itself (`perform_comtrade`). Waits up to 60 s are retried; a spent quota stops the run at once and keeps the gateway's "replenished in" message.
  - It now accepts several reporters and `partner = "World"`.
  - New `run_comtrade_world_download()`, `plan_world_downloads()`, `download_world_batch()`, and `check_world_totals()` (a one-off check, 2 calls).
  - New `refresh_before` argument for one-off repairs.
  - The daily budget now counts both manifests.
  - The run block moved to the new step script.
- `config.R`: added `COMTRADE_WORLD_MANIFEST`.
- New `run_comtrade_update.R`, the step-by-step update:
  1. the rest of 2026
  2. the 2017 backfill
  3. THA and BIH repairs
  4. the PHL check, then World totals for 2010–2023 and 2026
  5. the 2025 refresh
  6. the 2024 re-checks, then World totals for 2024
  7. a list of what's left
  8. Steps 8–11, the build (parquet, then prices, then bronze, then silver), run only once nothing is left.
- **Tests:** 157 expectations, all passing (110 before). New tests cover the URL check, the retry rule, a quota stop through the downloader, World batches, the check, `refresh_before`, and the shared budget.

**Preview** (`PREVIEW_ONLY = TRUE`, with a dummy key; nothing called, nothing written)

| Step | Country-years | Calls |
|---|---|---|
| 2026 rest | 46 | ~92 |
| 2017 backfill | 77 | ~154 |
| THA 2018, BIH 2019 | 2 | 4 |
| World totals 2010–2023, 2026 | 1,604, in 89 batches | ~178 |
| 2025 refresh | 173 | ~346 |
| 2024 re-checks | 88 | ~176 |
| World totals 2024 | 92 | ~10 |

That's about 960 calls. Day 1 is about 428, and 2025 starts with what's left of that day.

**Next:** the owner stops the sleeping session; then Day 1 runs through `run_comtrade_update.R`.

### Forecast build started: outcome data in, download hardening (committed 2026-11-23)

**Direction**
- **Decisions:** outcome = UCDP organized violence, all three types; full fatality distributions; horizons 1–36 months; country-month (D-018 to D-021). ACLED is out (license).
- **Design doc** updated: https://claude.ai/artifact/NENMJC2hgoaRMhU16RCQP1

**Comtrade download, first production run (by the owner)**
- 127 country-years for 2026 (60 with data, 67 no data), 254 calls, all HTTP 200.
- No 414s, no splits. The partner filter was verified: no World, self or aggregate-area rows.

**Download script follow-ups (D-014)**
- World totals now go to `data/comtrade_world/`.
- The call budget is per UTC day and shared across runs, counted from the manifest.
- A country-year cut off mid-way is logged as `interrupted`, with its calls, and resumed on the next run.

**Test fix**
- The owner's run block now downloads on `source()`, so tests load script definitions only.
- That fixed a hang: tests had been sending real API calls with a fake key and hitting rate-limit waits.

**UCDP ingest: new `R/ingest_ucdp.R`**
- **Access:** public file downloads. The UCDP API now requires a token.
- **GED 26.1:** 417,968 events, 1989–2025.
- **Candidate:** 69 monthly releases (2021-01 to 2026-09), 124,277 events, plus the revised 2026 year-to-date file (16,633 events).
- **Release structure:** each monthly release holds that month's events (~98%) plus late additions. The year-to-date file adds 1,936 events and drops 807 compared with the monthly releases combined.
- **Output:** `silver.ucdp_country_month`, 236,466 rows (174 countries × 453 months × 3 types).
- **Sanity checks:**
  - 2022 state-based deaths: ETH 163k, UKR 99k.
  - No jump at the switch from GED to Candidate (Dec 2025 → Jan 2026).
  - Any state-based violence occurs in 17.4% of country-months; 25+ deaths in 9.1%.

**ViEWS ingest: new `R/ingest_views.R`**
- **Archive:** 63 runs from December 2021 to September 2026; 58 preferred after removing re-runs. Output: `bronze.views_cm_sb`, 433,188 rows.
- **Coverage:** forecasts for state-based violence only (D-022).
- **`main_dich` = P(25+ deaths).**
  - Its average (0.092–0.105) matches the observed share of 25+ months (0.091–0.104).
  - Scored as P(25+), its Brier score is 0.018–0.034; scored as P(any violence), it is about 0.06–0.09.
  - fatalities003 over-predicts (0.131 against 0.110).
- **Ranking:** Spearman rank correlation of `pred_mean` with realized deaths is 0.63–0.66.

**Tests:** 110 expectations, all passing, in about 9 seconds.

**Next**
1. Candidate → final revision model.
2. Backtest harness with the history-only baseline.
3. ViEWS-anchored baseline, then Gate 2.
4. Shock and latent features.

### Comtrade reporting limitations (read-only checks of `data/comtrade_csv` and the parquet)

These checks led to decisions D-012 – D-017, added to the plan as Step 1b and new items in Phases 2–4.

**How mirroring is decided**
- The empty "no data" CSVs never drove mirroring. The build mirrors any country-month that has no self-reported rows, and skips the empty files.
- Cross-check for 2010–2025:

  | CSV folder | Parquet | Country-years |
  |---|---|---|
  | "no data" file | mirrored only | 976 |
  | "no data" file | nothing at all | 2 |
  | data file | self-reported only | 1,570 |
  | data file | self-reported plus mirrored months | 143 (62 in 2025) |
  | never downloaded | nothing at all | 77 (all 2017) |

- So the 2017 gap is entirely empty, which is why silver shows zeros for 2017.

**Reporting lags**
- At the 2026-03-03 download, the last month available in 2025 was December for only 16 of 173 reporters; 96 had no 2025 data at all.
- China has no self-reported 2025 data.

**Non-reporters**
- No monthly data at all for 2019–2025: IRN, VEN, SYR, LBY, SDN, AFG, ETH, BGD, IRQ.
- Reporting stopped: RUS from 2022, YEM from 2020, KEN from 2024.

**Valuation (2024 imports)**
- CAN and ZAF report FOB only; DEU and IND CIF only; USA, AUS and BRA report both.

**Quantities (2024)**
- Share of quantities that are Comtrade estimates: EGY 82%, USA 26%.
- Share of quantities missing or zero: NGA 22%.

**HS editions**
- HS2017 was adopted mostly in 2017–18 (H5: 50 reporters in 2017, 105 in 2018).
- HS2022 was adopted mostly in 2022 (H6: 95 reporters).

**China January/February**
- Comtrade has separate months in 2022–2024, so there is no merge artifact.

### Comtrade download fix (plan Step 1)

**Status:** done and tested; nothing committed. Changes sit on local branch `fix/comtrade-download`.

**Cause of the HTTP 414 error**
- Each request listed all ~172 partner countries. The `partnerCode` parameter alone was 1,102 characters, making a URL of about 1,990–2,000 characters.
- That URL is the same for 2025 and 2026, and the same under R 4.4.3 (comtradr 1.0.3.9000) and R 4.6.0 (comtradr 1.0.5).
- It worked for the 2025 download in March 2026, so Comtrade has since lowered its limit.
- Probes with an invalid key returned 401 at every length, so the limit is enforced only after authentication.
- With `partner = "everything"` the URL is 887 characters (1,532 for all 174 codes in one call).

**Other defects found in the downloader**
- **Resume rule:** "under 8 KB" was treated as unfinished. But 978 of 2,694 files are Comtrade's valid "no data" answer (`count / 0 / 0`), and every rerun requested them again. This likely drained the quota and left 2017 incomplete: 96 of 173 countries, only 63 of them with data.
- **Broken files:** a failed first chunk left a header-less file; a failed second chunk left a partial file that was never retried.
- **No refresh:** the 2024–25 files date from 2026-03-03. Ukraine 2025 stops at September; India and Egypt stop at October.
- **Unused row cap:** the cap constant was never checked. The largest chunk so far is 67,705 rows (Netherlands 2023).

**Changes made**
- `R/ingest_comtrade_download.R`, rewritten per D-003: `run_comtrade_download()`, manifest, adaptive splitting, all-or-nothing file writes, refresh policy, call budget. The owner's 2026 setting is kept as the documented first run.
- `R/ingest_comtrade_build.R`, per D-004:
  - Files are selected by header rather than size.
  - A CSV newer than its partition is reprocessed.
  - Mirrors are rebuilt from self-reported rows for each touched year.
  - Emptied partitions are removed.
  - `union_by_name` is used when reading the parquet.
  - A `FORCE_UPDATE` default is added.
- `R/compute_silver_comtrade.R` reads `COMTRADE_PARQUET` from `config.R` (D-005). Both copies were checked to be identical: 28 columns, 19,660,961 rows.
- `config.R` gains `COMTRADE_MANIFEST`. The README step 0a instructions are updated.
- New offline tests in `tests/testthat/`, using a stubbed API and a synthetic parquet. All 63 expectations pass.

**Dry run against the real CSV folder** (no calls, nothing written)
- The manifest bootstrap finds 1,713 `ok` and 978 `no_data` files.
- To download: 2017 → 77 country-years (not attempted); 2025 → 173 (refresh); 2026 → 173 (not attempted).
- 2024 with `retry_no_data = TRUE` → 81.
- The three empty 2026 marker files from the failed attempt had already been removed.

**Next — the owner runs these (needs the API key):**
1. `run_comtrade_download(2026, countries = "AFG")`: smoke test, 2 calls.
2. All of 2026 (~346 calls).
3. 2017 backfill (~154 calls).
4. 2025 refresh (~346 calls, next day).
5. `ingest_comtrade_build.R` → `ingest_price_series.R` → `ingest_comtrade.R` → `compute_silver_comtrade.R`.

### Repo review (read-only)

Evidence comes from queries against a scratch copy of `shiny/data/econrisk_2015.duckdb`.

**January steps in the monthly "Price Volatility & Anomaly Signals" chart**
- The chart plots model fitted values (`gold.d2_monthly_indicator_ts.fit_mean`, in standardized units under a "CV" label), not data.
- The D2 monthly model is `y ~ 1 + (1|country) + (1|year) + (1|month)`, so its fits move only through global year and month effects.
- Silver data are smooth across January: Ukraine's food basket volatility goes 0.0476 → 0.0479 (Dec-23 → Jan-24) and 0.0771 → 0.0783 (Dec-24 → Jan-25).
- Over the same period the model fit steps 0.262 → 0.062 → −0.033.

**All five Bayesian models (D1, D2a, D3a, D2m, D3m)**
- **No latent variable:** theta is the equal-weight mean of each indicator's fitted values.
- **Purely additive:** fitted values are country + global time; the variance left after removing those effects is about 1e-17.
- **Frozen rankings:** the Spearman rank correlation between consecutive periods is 1.00000.
- **Artifact change signals:** "substantial" one-month changes fire for 84% of country-months in January and 0% in other months.
- **Wrong intervals:** the composite interval is the average of indicator quantiles, and columns named q05/q95 hold the 2.5%/97.5% quantiles.
- **Data handling:** carried-forward values are fitted as observed data; WEO projections (2026–2030) are fitted as data; the score is rescaled on every run.
- **Example:** Ukraine's D1 score is lower in 2022 (0.821) than in 2020 (0.930).

**Silver monthly layer**
- Unreported months are zero-filled. 2017 is missing for 78 of 173 countries, producing −100% drawdowns and inflated volatility through 2019.
- Supplier HHI and import unit prices are annual values repeated across 12 months, so they step every January.
- The basket price z-score adds raw prices in different units.
- `ROWS` windows are used on sparse rows.
- Expanding baselines cause z-scores to drift upward over time.
- Morgan–Reinhardt basket volatility: weights aren't renormalized, flat price series create jumps, and the documented smoothing isn't implemented.
- The energy basket has no HS 2710 (refined products).
- **End-of-series mirror bias:** the average import mirror share rises from 0.56 to 0.91 across 2025. Fully mirrored months average z = −1.22 / −1.59 in Nov/Dec, vs +0.83 / +0.45 when self-reported. Ukraine's Nov/Dec-2025 "shortfall" is mostly this artifact.

**Downstream**
- D4 inherits the January steps, and its intervals come from averaged quantiles.
- `compute_changes.R` lags by row, not by date.
- The Ukraine D2 narrative says "substantial increase from 0.273". 0.273 is the income-group mean; the data show a 0.254 *decrease* from 0.603. The prompt passed only "substantial", with no direction or value.
- Score cards use D2 annual while narratives quote D2 monthly.

**Hygiene**
- `run_pipeline.R` contains ad-hoc code and is not runnable end to end.
- There are three narrative scripts.
- There are stale Shiny/CSS copies.
- No tests existed.

**Plan approved:** Step 1 (download fix), then Phases 0–6:
- **0** — scaffolding
- **1** — legacy branding removal and hygiene
- **2** — charts show data
- **3** — silver fixes
- **4** — latent models v2
- **5** — downstream
- **6** — docs
