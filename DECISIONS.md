# Decisions

One entry per decision.

| Status | Meaning |
|---|---|
| **Accepted** | Agreed with the owner |
| **Proposed** | Recommended, awaiting confirmation |
| **Open** | To be settled later |
| **Superseded** | Replaced by a later decision |

Newest entries at the bottom. Reference them by ID (e.g. D-003) in code comments, LOG.md, and commit messages.

---

## D-001 — Remove legacy organization branding
- **Date:** 2026-11-20
- **Status:** Accepted. Done 2026-11-23 apart from the `.env` key name. History rewritten in a fresh clone, verified, and force-pushed to GitHub `main` (`d886405`) on the owner's go-ahead; this repo re-synced. The backup mirror of the original history was deleted afterward at the owner's request. Tracked files done and committed 2026-11-23: a "Pressure Points" text wordmark replaces the logo; the logo and legacy CSS files are archived (D-031); UI text, the indicator guide and the CSS header are renamed; the legacy-named CSS tokens are `--brand-*` and its classes are `app-main`, `text-brand-*` and `bg-brand-*`; two unused legacy-named helpers in `global.R` and the commented key line in `config.R` are deleted. Still to do: renaming the old key in `.env` (owner).
- **Context:** The repo and dashboard carry a former organization's name and logo.
- **Decision:**
  - Remove every reference from tracked files: UI text, logo, CSS token and class names, unused helpers, docs.
  - Rewrite git history so past commits are clean too.
  - The gitignored `docs/` and `archive/` folders stay untouched.
  - New files and commit messages say "legacy branding" and never repeat the name.
- **Consequences:**
  - The history rewrite needs a force-push to GitHub. Anyone with a clone must re-clone.
  - A mirror backup is taken first.
  - The force-push happens only after the owner's explicit go-ahead.

## D-002 — Dashboard name
- **Date:** 2026-11-20
- **Status:** Superseded by D-024.
- **Decision:** "Undercurrent — Country Economic Risk Monitor", as a text wordmark with no logo image. Alternates considered: Tremor, Strata, Fault Line.
- **Consequences:** The current color palette stays, under neutral `--brand-*` token names.

## D-003 — Comtrade download design
- **Date:** 2026-11-20
- **Status:** Accepted. Implemented in `R/ingest_comtrade_download.R`, committed 2026-11-23. Daily cap raised to 495 on 2026-11-24 (owner), committed in `7798563`.
- **Context:**
  - Requests listed all ~172 partners explicitly, making URLs about 2,000 characters.
  - Comtrade began rejecting these with HTTP 414. The same URL had worked in March 2026.
  - The 8 KB resume rule re-requested 978 valid "no data" answers on every run.
  - Partial or header-less files could be left behind.
  - Recent years were never refreshed.
- **Decision:**
  - Request `partner = "everything"` (about 890 characters), then keep the historical partner set in R (country frame minus the reporter).
  - Halve the commodity chunk on HTTP 414 or at the 100k-row cap.
  - Write each country-year in one piece (temp file + rename) once every call succeeds.
  - Record outcomes in `data/comtrade_download_manifest.csv`.
  - Skip closed years once `ok` or `no_data`. Refresh the current and previous year after 30 days.
  - Stop cleanly at a daily cap of 480 calls (495 from 2026-11-24), or on HTTP 401/403/429.
- **Consequences:**
  - The entry point is `run_comtrade_download(years, ...)`.
  - The old `download_comtrade_data()` now only points to the new function.

## D-004 — Mirrored flows are rebuilt from self-reported data
- **Date:** 2026-11-20
- **Status:** Accepted. Implemented in `R/ingest_comtrade_build.R`, committed 2026-11-23.
- **Context:**
  - The build processed only missing partitions, so refreshed CSVs were ignored.
  - It mirrored only country-months with no rows at all, so old mirrors were never updated.
- **Decision:**
  - Reprocess any CSV newer than its parquet partition.
  - Judge what is "missing" from self-reported rows only.
  - Recompute all mirrored rows for every year a build touches.
  - Delete partitions left empty.
- **Consequences:** After a backfill or refresh, partner-filled data improve automatically.

## D-005 — One parquet path
- **Date:** 2026-11-20
- **Status:** Accepted. Implemented, committed 2026-11-23.
- **Decision:** `compute_silver_comtrade.R` reads `COMTRADE_PARQUET` from `config.R` (`data/comtrade_parquet`) instead of a hard-coded sibling-project path.
- **Context:** On 2026-11-20 the two copies were identical (28 columns, 19,660,961 rows), so outputs don't change. Without this, new downloads would never reach the silver layer.

## D-006 — Bayesian model engines
- **Date:** 2026-11-20
- **Status:** Accepted for the engine choice. Model details are Proposed (plan Phase 4).
- **Context:**
  - The current models estimate no latent variable.
  - Fitted values are additive country + global-time effects.
  - As a result, country rankings never change and monthly series step every January.
- **Decision:**
  - **Annual models (D1, D2, D3):** brms non-linear one-factor measurement models (indicator loadings, Student-t errors) with a country-year latent term.
  - **Monthly models (D2, D3):** custom Stan via cmdstanr, using a dynamic factor model with a per-country AR(1) latent state and a smooth global path.
- **Consequences:** Stays within the latent-variable paradigm, and makes it real.

## D-007 — The dashboard plots data, models supply scores
- **Date:** 2026-11-20
- **Status:** Proposed.
- **Decision:** Chart observed silver indicators. Use model output only for scores and latent estimates, with credible bands.

## D-008 — New models run side by side
- **Date:** 2026-11-20
- **Status:** Proposed.
- **Decision:** Write v2 outputs to `gold.*_v2` tables until validated. The dashboard switches when the owner accepts them.

## D-009 — Stale files are deleted, not archived
- **Date:** 2026-11-20
- **Status:** Superseded by D-031 (owner, 2026-11-23): retired files are archived, not deleted.
- **Decision:** Delete old Shiny copies, unused CSS, superseded scripts and scratch outputs from tracked files. They remain recoverable from the pre-rewrite backup mirror.

## D-010 — WEO projections stay out of model fitting
- **Date:** 2026-11-20
- **Status:** Proposed.
- **Decision:** Fit macro models on actual years only. Projections can feed a separate outlook view.

## D-011 — Risk-score scale
- **Date:** 2026-11-20
- **Status:** Superseded by D-018. Headline outputs are now fatality forecast distributions; latent scores are intermediate inputs.
- **Recommendation:** Compute risk = Φ(θ) per posterior draw on the model's identified scale, with no renormalization on each run.

## D-012 — Measurement error reflects data quality
- **Date:** 2026-11-20
- **Status:** Accepted. Planned for Phase 4.
- **Context:**
  - The most recent months, and every month of non-reporting countries, rest on mirror data.
  - Mirror data understate totals. Fully mirrored country-months average z = −1.22 / −1.59 (Nov/Dec 2025), against +0.83 / +0.45 when self-reported.
- **Decision:** In the v2 measurement models, each cell's error scale grows with its mirror share and provisional status:

      sigma[c,t,k] = sigma_k * exp(gamma_m * mirror_share + gamma_p * provisional)

  `gamma_m` and `gamma_p` are estimated and constrained to be ≥ 0. Annual brms models get the same through a `sigma` formula, for D2 and D3.
- **Consequences:**
  - Incomplete months barely move the latent state.
  - Mirror-only countries get wider, honest credible intervals.

## D-013 — Provisional months
- **Date:** 2026-11-20
- **Status:** Accepted. Simple version in Phase 2, full flag in Phase 3.
- **Decision:**
  - A country-month is *provisional* when any of these holds:
    - it is mostly mirrored;
    - it falls within the reporting-lag window;
    - its partner coverage is low.
  - The flag clears when self-reported data arrive.
  - The dashboard marks or holds back provisional months.
  - Until the full flag exists, months with an import mirror share above 0.5 are shaded.
- **Context:** At the 2026-03-03 download, only 16 of 173 reporters had December 2025, and 96 had no 2025 data at all.

## D-014 — Keep Comtrade World totals and measure partner coverage
- **Date:** 2026-11-20
- **Status:** Accepted. World totals are kept by every download and were fetched for all earlier files (D-023). The partner-coverage measure is planned for Phase 3.
- **Decision:**
  - Save the World rows that `partner = "everything"` already returns to `data/comtrade_world/`, before the partner filter.
  - Build `bronze.comtrade_partner_coverage`: kept partners ÷ World, per country, month, flow and commodity group.
- **Context:** The partner filter drops "Areas, nes", bunkers, free zones and Taiwan ("Other Asia, nes"), so totals and HHIs are understated by an unknown amount.
- **Consequences:**
  - No extra API calls.
  - Downloads made before this change would have to be repeated to recover their World rows.

## D-015 — Unit values ignore Comtrade-estimated quantities
- **Date:** 2026-11-20
- **Status:** Accepted. Applied 2026-11-23 to the Comtrade unit-value prices (D-029); the rest is planned for Phase 3.
- **Decision:**
  - Carry `is_qty_estimated` and `is_net_wgt_estimated` into the parquet; the build currently drops them.
  - Exclude estimated quantities from unit values: the basket-volatility fallback and the price enrichment's quantities.
- **Context:** In 2024, 82% of Egypt's quantities and 26% of the US's are Comtrade estimates; 22% of Nigeria's are missing.

## D-016 — Reporter-specific valuation in mirroring
- **Date:** 2026-11-20
- **Status:** Accepted. Planned for Phase 3.
- **Decision:**
  - When a mirrored flow comes from a partner that reports FOB values, use them directly.
  - Otherwise convert with a CIF/FOB ratio estimated by commodity *and year*. This replaces the single median ratio (default 1.10).
- **Context:**
  - 2024 imports: Canada and South Africa report FOB only; Germany and India CIF only.
  - Freight costs, and with them CIF/FOB ratios, spiked in 2021–22.

## D-017 — HS edition concordance for tracked codes
- **Date:** 2026-11-20
- **Status:** Accepted. Planned for Phase 3.
- **Decision:**
  - Check the 174 tracked codes against the HS2012 → HS2017 → HS2022 concordances.
  - Map or drop the codes that changed.
  - Test for January breaks at commodity level in the switch years.
- **Context:** Reporters switch HS editions in a January: HS2017 mostly in 2017–18, HS2022 mostly in 2022. Codes that changed can break at those Januaries, independently of the model artifacts in D-006.

## D-018 — Forecast target: UCDP organized violence
- **Date:** 2026-11-20
- **Status:** Accepted. Its headline role is superseded by D-034 (2026-11-23): the forecast is now the engine and the validation for the extra-risk estimate. Target, horizons and data stand.
- **Decision:** Forecast UCDP fatalities per country-month for all three violence types: state-based, non-state and one-sided.
  - Each forecast is a full predictive distribution. The probabilities of 1+, 25+ and 100+ deaths are derived from it.
  - Horizons run from 1 to 36 months.
  - Grid-level forecasts are out of scope for now.
- **Context:** ACLED's license rules it out. Unrest, coups, sovereign distress and food crises are deferred. Design doc: https://claude.ai/artifact/NENMJC2hgoaRMhU16RCQP1 (now `docs/design_doc.md`)
- **Consequences:**
  - Tiers and composite risk scores stop being headline outputs (see D-011).
  - Outcome data come from final UCDP GED plus the monthly UCDP Candidate releases.

## D-019 — ViEWS as input and benchmark
- **Date:** 2026-11-20
- **Status:** Accepted. Reconfirmed by the owner on 2026-11-25 ("use the ViEWS data"). ViEWS publishes no data license; the owner settles terms with the ViEWS team (D-037). On 2026-11-27: "use the ViEWS data as needed, fair use." Written terms still come before any sale (D-037).
- **Decision:**
  - ViEWS's forecast for the same violence type and horizon enters the model with an estimated weight. A history-only fallback covers months without it.
  - Each forecast records which ViEWS run fed it.
  - Success is measured against three nested models: (1) history only, (2) history plus ViEWS, (3) the full model. The go/no-go test is (3) beating (2).

## D-020 — Forecast model family
- **Date:** 2026-11-20
- **Status:** Accepted for the design; details may change during the build.
- **Decision:**
  - **Model:** Bayesian hurdle negative-binomial models in brms, one per violence type and horizon block (1–3, 4–6, 7–12, 13–24, 25–36 months). The horizon enters as a smooth term within each block, giving 15 models.
  - **Predictors:**
    - conflict history (decayed time since violence, recent fatalities, neighbors, trading partners);
    - ViEWS;
    - shock × exposure × buffer channels;
    - V-Dem conditions.
  - **Estimation:**
    - Latent inputs enter with measurement error (`me()`).
    - Regularized horseshoe priors on the interactions.
    - Candidate counts are modeled as noisy measurements of final GED counts.
- **Alternative kept open:** a dynamic latent-state count model in Stan, once the channels with signal are known.

## D-021 — Forecast validation protocol
- **Date:** 2026-11-20
- **Status:** Accepted (owner, 2026-11-23), thresholds included. They are a soft gate: every backtest reports them, but the build is completed whether or not our model beats ViEWS.
- **Decision:**
  - **Backtest design:**
    - Rolling monthly origins over the period where archived ViEWS runs exist.
    - Information sets rebuilt from archived Candidate releases and ViEWS runs.
    - Each input lagged by its usual publication delay.
    - 2023–2025 held out.
  - **Scores:**
    - CRPS and log score;
    - interval score and coverage;
    - Brier score and precision-recall for 25+ deaths;
    - onsets reported separately.
  - **Proposed go/no-go:**
    - CRPS skill above zero over history plus ViEWS at horizons 1–12, for at least two of the three types;
    - 80% intervals covering 75–85% of outcomes.

## D-022 — ViEWS coverage and backtest windows
- **Date:** 2026-11-20
- **Status:** Accepted (owner, 2026-11-23), with the development window moved for the 2015 start (D-027): development origins 2016-01 to 2021-11, ViEWS-anchored 2021-12 to 2024-06, final test from 2024-07.
- **Context:** The ViEWS API archive was checked on 2026-11-20.
  - **Runs:** 63 runs (58 distinct forecast windows), fatalities001 → 002 → 003, from December 2021 to September 2026.
  - **Coverage:** forecasts exist for **state-based violence only**. The ns and os endpoints return no values.
  - **`main_dich`:** checked to be P(25+ state-based deaths). Its mean is 0.092–0.131 against an observed 0.091–0.110. fatalities003 over-predicts.
- **Decision:**
  - ViEWS's state-based forecast enters the models for all three violence types. For ns and os, "history plus ViEWS" uses that cross-type forecast.
  - **Development origins:** 2012-01 to 2021-11, comparing history-only with the full model. Outcome history comes from final GED lagged one month, because Candidate vintages start in 2021.
  - **ViEWS-anchored development:** origins 2021-12 to 2024-06.
  - **Final test:** origins from 2024-07 on are held out. This replaces "hold out 2023–2025" in D-021.

## D-023 — Comtrade refresh scope and World totals
- **Date:** 2026-11-20 (approved by the owner the same day)
- **Status:** Accepted. It extends D-003, D-014 and D-015.
- **Context:**
  - The 2026 run stopped after PER when the daily quota ran out. comtradr waits out any `Retry-After` header, so the R session slept for hours with nothing logged.
  - World totals (D-014) only started being saved after that run, so none of the existing files have them.
  - Checks on 2026-11-20:
    - All 2010–2025 files date from 3–10 March 2026.
    - THA 2018 and BIH 2019 have no rows from the second commodity chunk; both countries do in their other years. This is the old script's partial-file defect.
    - 2024 had 92 reporters (107–117 in earlier years), and 7 of them were short of 12 months.
    - 2025 had 77 reporters, 62 of them short of 12 months.
- **Decision:**
  - **No full re-download.** It would cost ~5,900 calls (~13 days); the closed years are one consistent March 2026 snapshot.
  - **World totals for existing files:** partner = World only, 20 reporters × 87 codes per call (URL ~1,006 characters; at most 41,760 rows). About 12 calls per year; only country-years with self-reported data are asked.
  - **Re-downloads:**
    - the rest of 2026 and the 2017 backfill;
    - THA 2018 and BIH 2019 (repairs);
    - all of 2025;
    - 2024 for the 81 no-data countries and the 7 short ones.
  - **One-off repairs** use `refresh_before`: re-download what was last fetched before a date, once.
  - **Quota handling:** requests are performed by our own step, built on comtradr's request-building and response-processing functions. Rate-limit waits up to 60 s are retried; a spent quota stops the run at once, logged as `interrupted`.
  - **Check first:** before the World-only downloads, a World-only call for PHL 2026 must match the World rows kept by the main download.
  - **Sequence:** `run_comtrade_update.R`, about 960 calls over 2–3 days.
- **Consequences:**
  - The World totals of closed years come from a November 2026 snapshot, while their partner data come from March 2026. For closed years the difference should be small.
  - `comtrade_request()` relies on comtradr's internal functions. A test fails if a comtradr update changes them.

## D-024 — Dashboard name: Pressure Points
- **Date:** 2026-11-21
- **Status:** Accepted for now; the owner may revisit it. Supersedes D-002. Applied 2026-11-23 to the app (text wordmark, About panel), the indicator guide and the stylesheet; committed 2026-11-23. Domain deferred by the owner on 2026-11-27 ("punting on a domain right now"). Domains were checked on 2026-11-25 (LOG).
- **Context:**
  - The owner dropped "Undercurrent".
  - Since D-018, the headline output is a forecast of organized violence. Economic shocks, exposure and governance buffers (D-020) are its inputs, so "Country Economic Risk Monitor" no longer describes the tool.
- **Decision:** "Pressure Points — Economic Shocks and Conflict Forecasts", as a text wordmark with no logo image. Alternates considered: Tensile, Fault Lines, Stress Test, Breaking Point, Flashpoint.
- **Consequences:**
  - As under D-002, the current color palette stays, under neutral `--brand-*` token names.
  - Phase 1 uses this name in the app header and the About panel.
  - Trademarks and domains have not been checked.

## D-025 — Deflate trade values with the World Bank MUV index
- **Date:** 2026-11-23
- **Status:** Accepted (owner). Implemented 2026-11-23 in `R/deflator.R` and `R/ingest_price_series.R`, committed 2026-11-23; the full rebuild that day removed the October 2025 spike.
- **Context:**
  - Trade values were deflated with US CPI from the IMF. US consumer prices are a poor deflator for international goods trade.
  - October 2025 has no US CPI value, so 109,623 self-reported rows fell back to nominal dollars: about +3.5% against September (103.54) and November (103.33).
- **Decision:**
  - Deflate with the World Bank Manufactures Unit Value index (MUV). It is the unit value, in US dollars, of manufactures exported by 15 major economies, and the deflator the World Bank uses for constant-dollar commodity prices.
  - **Source:** sheet "Annual Indices (Real)", column "Deflator MUV Index" (2010 = 100), in `CMO-Historical-Data-Annual.xlsx`. It is annual, 1960–2025, as of the September 2026 update.
  - **Used for:** `constant_value_2024` (rebased so that 2024 = 100) and `global_value_wb_real`.
- **Consequences:**
  - The build no longer fetches IMF CPI.
  - MUV is annual, so monthly values need interpolation, and months after the latest annual value are provisional. The plan sets out how.

## D-026 — Governance from V-Dem, not WGI
- **Date:** 2026-11-23
- **Status:** Accepted (owner). V-Dem ingest and variable choice are deferred to a later phase, after the economic build is settled (owner, 2026-11-23). WGI was removed from the pipeline on 2026-11-23 (owner): `ingest_wgi.R` and `data/raw_wgi/` are archived; WGI is out of the context layer, the tier flag boost, the narrative prompts and the docs; `bronze.wb_wgi_raw` is dropped and the gold context, tier and change tables were rebuilt without it. Committed 2026-11-23.
- **Decision:**
  - The forecast's governance and political inputs come from V-Dem, not the World Bank Worldwide Governance Indicators (WGI).
  - V-Dem is ingested as country-year data, with its posterior uncertainty, and lagged by its March release date.
- **Consequences:**
  - No new code uses WGI.
  - `R/ingest_wgi.R` and the older scoring scripts that read it (`compute_context_layer.R`, `compute_narratives.R`, `ingest_worldbank.R`) stay as they are until that code is retired under its own plan. Nothing is removed without the owner's approval.

## D-027 — Project start year 2015, and an extension code set
- **Date:** 2026-11-23
- **Status:** Accepted (owner). Amended 2026-11-23: the extension codes are also downloaded for 2013-2014 (346 calls), used only as burn-in for rolling windows. Downloader support is implemented; the extension download started 2026-11-23. Extension download complete 2026-11-27: 2,422 of 2,422 country-years (1,553 with data, 869 with none) in 2,423 calls over five days. Built into the parquet the same day; 53 of the 55 codes are present (3002 and 3004 retired).
- **Decision:**
  - **2015 is the start year for the whole project:** the first year of every output and of model fitting. In `config.R`, `START_YR`, `TS_START_YR` and `M_TS_START_YR` are all 2015.
  - **Burn-in:** rolling windows need two years of earlier data. Silver will read 2013–2014 for that and write nothing before 2015 (build-chain work).
  - **Extension code set:** 55 new HS codes, downloaded for 2015 on. They are `code_set = "ext"` in `data/all-commodity-codes.csv` and go to their own folders and manifest (`COMTRADE_EXT_*` in `config.R`). The original 174 codes are `core`.
  - **The 55 codes cover:**
    - energy (2710, LPG, electricity, nuclear fuel);
    - fertilizers (ammonia, sulfur, 3102, 3104, 3105, phosphoric acid);
    - food staples (millet, maize meal, pulses, cassava, potatoes, milk powder, fish, vegetable oils, oilseeds, live cattle, sheep and goats, vanilla);
    - gum arabic;
    - wood (downloaded but inactive while wood stays excluded);
    - critical minerals (lithium carbonate, rare-earth metals, high-purity silicon, minor metals, molybdenum, artificial graphite);
    - gems and gold ores, jewelry;
    - semiconductors and magnets;
    - pharmaceuticals and vaccines;
    - arms, armored vehicles, drones and explosives.
  - **New columns in the code file:** `parent_code` (for the build's remainder rule), `conflict_mineral`, `broad_heading` and `note` (honest descriptions where the old label named only part of a heading).
  - **The downloader:**
    - `run_comtrade_ext_download(years)` handles the extension codes;
    - one daily budget covers every manifest;
    - a country whose earlier download in a code set would overflow the 100k-row cap is split ahead of time.
- **Consequences:**
  - **Cost:** about 2,100 calls (2,076 country-years, more where big reporters need splitting), about five days.
  - **The build:** it must read both CSV folders (build-chain work).
  - **D-022:** its development origins (2012-01 on) no longer fit. Origins should start around 2016-01, once a year of 2015 features exists. It needs revising before approval.
  - **Burn-in for the extension codes:** they have none before 2015, so their rolling measures start in 2017 unless 2013–2014 are downloaded too (346 calls).

## D-028 — A ViEWS mirror baseline for the forecast comparison
- **Date:** 2026-11-23
- **Status:** Superseded: withdrawn by the owner on 2026-11-23. The original plan stands (D-019, D-021): ViEWS is an input and the benchmark. The owner will discuss adding our indicators to ViEWS's own models with the ViEWS team.
- **Context:**
  - The owner wants to compare our forecasts with ViEWS's while holding the model family fixed.
  - ViEWS's country-month models are open source (`views-platform/views-models`, MIT): Darts-based "stepshifter" models (random forest, LightGBM, XGBoost, hurdle) that take inputs from ViEWS's `viewser` querysets. Stepshifter documents point and binary predictions.
- **Decision:**
  - The comparison adds a ViEWS mirror:
    - their model code and configuration, run on their inputs;
    - first checked against their published forecasts for the same origins (a replication gate);
    - then the same models with our indicators added.
  - **The nested set becomes:** history only; history plus ViEWS; ViEWS mirror; ViEWS mirror plus our indicators; our Bayesian model.
  - **What the gap shows:** the gap between the two mirrors measures what our indicators add; the gap to our model measures what the model adds.
- **Consequences:**
  - **Runtime:** a pinned-commit Python sidecar writes its forecasts to DuckDB.
  - **Inputs:** `viewser` access, their queryset definitions and, ideally, archived inputs come from the ViEWS team (the owner will ask).
  - **Scoring:** CRPS needs predictive distributions. If the mirror gives point predictions only, they get an error distribution from calibration-period residuals, and the plan says so.

## D-029 — Commodity coverage and pricing in the build
- **Date:** 2026-11-23
- **Status:** Accepted (owner). Implemented 2026-11-23 in the crosswalk, `R/ingest_comtrade_build.R` and `R/ingest_price_series.R`, committed 2026-11-23. The owner confirmed the fallbacks after the rebuild: barley from FRED, sorghum and shrimp from Comtrade unit values. The USGS and Kimberley checks are still to do.
- **Decision:**
  - **Coverage:** every downloaded code is switched on except plywood (4408, 4412), which stays excluded. That brings in the 64 codes the build used to drop and the 55 extension codes, including charcoal, logs and sawnwood.
  - **No double counting:** a code whose children are also downloaded becomes a remainder (parent minus children), using `parent_code` in the code file.
  - **Broad headings** (`broad_heading` = 1: chapters 47 and 72 and chemical headings such as 2834 and 2804) count for exposure only. They are kept out of trade totals, shares and price baskets.
  - **Price tiers:**
    1. World Bank Pink Sheet;
    2. IMF primary commodity prices via FRED;
    3. Comtrade world unit values (the median across reporters, estimated quantities excluded where flagged).
    USGS annual prices and Kimberley Process values are checks, not inputs.
  - **Cobalt and lithium** are priced from Comtrade unit values.
  - **Fertilizers:** 3103 is relabeled phosphatic fertilizers (superphosphates) and priced with TSP. DAP is covered by 3105. 283523, labeled TSP, is trisodium phosphate (merged into 283529 in HS2007) and is retired: `in_data` FALSE, kept in the download list like plywood.
  - **Health codes retired (owner, 2026-11-23):** 3002 (by value mostly biologic drugs, not just vaccines) and 3004 (medicaments) are `in_data` FALSE and stay in the download list. Human vaccines alone would be 300220 (HS2012–2017) and 300241 (HS2022).

## D-030 — Remediation scope after the change of direction
- **Date:** 2026-11-23
- **Status:** Accepted (owner).
- **Decision:**
  - **Kept as planned:**
    - Phase 1: legacy branding removal and history rewrite, plus repo hygiene. It now also covers retiring the older scoring code that reads WGI (D-026).
    - Phase 3: the silver monthly fixes.
  - **To be re-planned as the forecast project takes shape:** Phases 2 (dashboard), 4 (latent models), 5 (downstream) and 6 (docs).
- **Context:** the headline output is now a conflict forecast (D-018). The dashboard will be redesigned later, keeping its design elements and figures.

## D-031 — Retired files go to the root archive, not the bin
- **Date:** 2026-11-23
- **Status:** Accepted (owner). Supersedes D-009. First batch moved 2026-11-23, committed 2026-11-23.
- **Decision:**
  - Files retired from the repo are moved into the gitignored root `archive/`, in a dated subfolder that keeps their repo paths (for example `archive/2026-11-23_repo_cleanup/shiny/old/ui.R`). They are not deleted.
  - The owner commits the removal from the tracked tree.
- **Consequences:**
  - A local copy survives even for files the Phase 1 history rewrite will purge from git.
  - D-001 still applies: the archive is not scrubbed of legacy branding.

## D-032 — Manufactured goods kept apart from commodity totals
- **Date:** 2026-11-23
- **Status:** Accepted (owner). Implemented 2026-11-23 in the crosswalk, `R/ingest_comtrade.R` and `R/compute_silver_comtrade.R`; committed in 725ba33. In the live database since the bronze and silver run of 2026-11-27.
- **Context:**
  - The extension set (D-027) added chips, magnets, arms and explosives. None has a price, but they counted in the tracked-trade totals behind D2's group shares, D3's export independence and the bronze exposure table.
  - In 2023 data for 23 reporters, including them moved China's D3 export independence from 0.31 to 0.83 and Burkina Faso's food import share from 92% to 69%.
  - D2 and D3 come from the earlier project, but the owner keeps them: they still make sense as economic inputs.
- **Decision:**
  - A `manufactured` column (1 or 0) in `data/comtrade_price_crosswalk.csv` and `data/all-commodity-codes.csv` marks 8541, 8542, 850511, 93, 8710, 8806, 3602 and 3603 (and the retired 3002 and 3004).
  - The commodity views in bronze and silver leave manufactured codes out, so commodity totals, shares, concentration measures and price baskets use commodities only.
  - Manufactured goods stay in the data and get their own table, `bronze.comtrade_manufactured_trade`: annual value, mirror share, months reported, partner count, partner HHI and top partner, by country, year, flow and group (Semiconductors, Magnets, Arms, Explosives).
  - Jewelry (7113) stays a commodity: it is mostly gold.
- **Consequences:**
  - Commodity totals fall where manufactured trade is large (Australia's 2023 tracked imports: $69.8bn to $56.4bn, with the health codes retired too), and food and energy shares rise accordingly.
  - Forecast features built from manufactured trade (arms import surges, chip-supplier dependence) wait for the design-doc review.

## D-033 — SIPRI arms transfers as a candidate forecast input
- **Date:** 2026-11-23
- **Status:** Rejected 2026-11-25 (owner). The product is to be sold, and SIPRI's terms allow non-commercial use only. Comtrade arms trade (chapter 93, 8710) stays in `bronze.comtrade_manufactured_trade` (D-032).
- **Context:** Comtrade chapter 93 and 8710 cover small arms, ammunition and armored vehicles but are under-reported, and several reporters withhold them. SIPRI's Arms Transfers Database covers major conventional weapons from 1950 to 2025 (updated 9 March 2026), measured in trend-indicator values (TIV), a volume measure rather than a price.
- **Proposal:**
  - Ingest SIPRI TIV by recipient-year (and supplier), lagged to the March release, as an annual input alongside Comtrade arms trade. The two complement each other: SIPRI excludes small arms, ammunition and trucks, which Comtrade covers.
  - Download through the public CSV exports behind armstransfers.sipri.org, or ask SIPRI for bulk access. Keep the raw files in `data/` (gitignored); publish only derived features, with citation.
- **Open questions:** whether the project counts as non-commercial under SIPRI's terms; whether to use deliveries or orders; whether to smooth single-year TIV, which is lumpy.

## D-034 — Headline output: extra conflict risk from external shocks
- **Date:** 2026-11-23
- **Status:** Accepted (owner). Supersedes D-018's headline role; D-018's target, horizons and data stand. Design doc revised the same day. No modeling until the owner has reviewed it. The exposure window was refined by D-036 (2026-11-25).
- **Context:** a forecast alone mostly reflects conflict history, where ViEWS is already strong. What this project's commodity data can add is how much external shocks raise each country's risk: the Morgan–Reinhardt thesis.
- **Decision:**
  - The headline output is the extra risk of organized violence from external economic shocks, per country-month, with a credible interval. It is split by channel (food, fuel, fertilizer, export prices) and comes with scenario stress tests.
  - The forecast stays, as the engine and the validation. Extra risk = predicted risk minus predicted risk with shocks at normal levels, computed for each posterior draw.
  - Model: a structured Bayesian model with a baseline part (conflict history, structural inputs, ViEWS as in D-019) and a shock part (world price changes times exposure weights fixed in advance, moderated by buffers). D2 and D3 measure exposure; D1 measures buffers (D-020).
  - Validation adds to D-021 and D-022: forecast skill with and without the shock terms, placebo tests, simulation recovery, known episodes, and checks without the commodities a country is big enough to price itself.
- **Consequences:**
  - ViEWS stays an input and the benchmark (D-019). The D-021 soft gate applies to the forecast engine.
  - Interpretable model parts are preferred over black-box ensembles.
  - If shock effects prove small or unidentifiable, the forecast remains a product in its own right.

## D-035 — Network contagion through trade: supplier disruptions and partner demand
- **Date:** 2026-11-25
- **Status:** Proposed. The owner asked for this write-up; adoption waits for the design-doc review, like all modeling. The supply route comes first. The demand route follows once the base model passes validation.
- **Context:**
  - The owner asked how a price shock to one country's export commodity reaches its trading partners.
  - D-034's shock part covers world price moves only.
  - The old D4 score averaged partners' risk by trade weight. Its weights were annual, and its intervals didn't come from posterior draws (review finding C1).
- **Proposal:**
  - **Supply route.** A supplier-specific shock δ(s,j), such as one exporter's wheat being disrupted, raises the effective price for each importer c in proportion to its sourcing share m(c,j,s): Δp(c,k) = Σⱼ w(c,k,j) · [Δln p(j) + Σₛ m(c,j,s) · δ(s,j)]. With no supplier shock it reduces to D-034's formula.
    - A large supplier's disruption also moves the world price. Either the user sets both moves, or a rule scales the world move by the supplier's share of world exports.
    - Data: the bilateral Comtrade files, already in hand.
  - **Demand route.** Partner p's revenue shock is S(p) = Σⱼ e(p,j) · Δln p(j). Country c's exposure is C(c) = Σₚ a(c,p) · S(p), where a(c,p) is c's exports to p relative to c's GDP. The shock part gains γ(h) · C(c), estimated with the rest of the model.
    - Identification is shift-share: world prices hit each partner through export weights fixed in advance.
    - Data gap: total bilateral trade, either from Comtrade's all-goods total (about 2,400 calls) or from the IMF Direction of Trade Statistics.
  - **In the app:** an exporter's page gets a "disrupt supply" control for its top three exports. Both terms are computed per draw in the browser.
- **Validation:**
  - Each term must show positive out-of-sample CRPS skill over the model without it, and pass a placebo test that reshuffles trade partners.
  - The baseline includes neighbors' violence, so trade contagion isn't credited with spillovers through refugees, arms or fighting.
- **Consequences:**
  - Once validated, this replaces the old D4 network score.
  - The release adds sourcing shares, and later the partner matrix: a few hundred KB.

## D-036 — Data timing: real-time lags and a lagged exposure window
- **Date:** 2026-11-25
- **Status:** Accepted (owner). Written into the design doc's Modeling approach section ("Data timing and lags"). It refines D-034's "exposure fixed in advance".
- **Context:** Comtrade data arrive months to more than a year late. At the March 2026 download, 16 of 173 reporters had December 2025 and 96 had no 2025 data. A model that needs current-month trade can't be released monthly, and backtests that use later data overstate skill.
- **Decision:**
  - Trade enters only through exposure and basket weights, never as a current-month input.
  - The weights are a three-year average of trade shares, ending two years before the forecast month. They're predetermined, which the shift-share argument needs.
  - Every other input enters with its real-time delay:
    - world prices (Pink Sheet, IMF): about one month;
    - UCDP outcome history: one month (D-021);
    - ViEWS: the run published before the forecast origin;
    - buffers: the last actual year, with no projections (D-010).
  - Each backtest origin uses only data published by then.
- **Consequences:**
  - The app's top-three import and export lists come from the same lagged weights, so they change at most once a year.
  - Partner-reported recent months still feed the data-quality markers (D-013).

## D-037 — A free public tool for now; commercial licensing after beta
- **Date:** 2026-11-25
- **Status:** Accepted (owner).
- **Context:**
  - The owner first planned to sell the product, then decided it is a public good until it is running and out of beta.
  - Ownership: the owner owns all prior work this project was built from.
  - The licensing review checked each source's terms on 2026-11-25 (LOG.md, same date):
    - **UN Comtrade:** transformed data is free of its copyright, for profit or not. Unchanged records stay restricted.
    - **UCDP:** CC BY 4.0.
    - **ViEWS:** publishes no data license.
    - **IMF (WEO, commodity prices):** commercial reuse needs permission (copyright@imf.org).
    - **FRED:** its terms bar commercial use and caching.
    - **World Bank:** WDI is CC BY 4.0. The Pink Sheet states no license, and many of its series come from proprietary vendors.
    - **SIPRI:** non-commercial only.
- **Decision:**
  - Build and release Pressure Points as a free, self-hosted public tool. It does not use Shiny on shinyapps.io.
  - Review commercial licensing and get permissions after beta, before any sale.
  - SIPRI is dropped (D-033).
  - ViEWS and UCDP stay; the owner knows both teams and will share the work with them first.
- **Consequences:**
  - **Credit every source** on the site.
  - **Keep release files to derived values:** estimates, draws, weights and indices, never Comtrade records or vendor prices. A later sale then needs permissions, not a rebuild.
  - **Before any sale:**
    - IMF permission;
    - Pink Sheet terms confirmed with the World Bank;
    - written terms from ViEWS;
    - the seven IMF commodity series fetched from the IMF directly instead of FRED.

## D-038 — Crimea is part of Ukraine on every map
- **Date:** 2026-11-25
- **Status:** Accepted (owner).
- **Context:** Natural Earth's de facto country layer, which world-atlas packages, puts Crimea inside Russia's outline at the 110m and 50m scales. The old Shiny dashboard's echarts world map already places Simferopol, Sevastopol and Kerch in Ukraine (checked 2026-11-25).
- **Decision:**
  - Every map the project uses or ships shows Crimea as part of Ukraine. It is the only disputed territory that gets special handling; other areas keep the boundary file's default.
  - A test checks points in Simferopol, Sevastopol and Kerch.
- **Consequences:**
  - When world-atlas is used, the Crimea polygon is moved from Russia's geometry into Ukraine's and the line between them dissolved.
  - The archived prototype has the code and its tests: `archive/scenario/app/src/lib/geo/world.ts` and `world.spec.ts`.

## D-039 — Scenario-tool prototype archived; the dashboard to be rethought
- **Date:** 2026-11-25
- **Status:** Accepted (owner). The dashboard design is open again. On 2026-11-27 the owner kept the scenario tool as a pending project: "Keep the scenario-tool as a pending project. I don't know yet if I want to go that route." The design doc keeps the option open at low cost ("Keeping the scenario tool possible").
- **Context:**
  - On 2026-11-25 the owner and Claude planned a scenario tool (plan doc: https://claude.ai/artifact/CJ8s1pgKbdsKqeWdvhgyV4).
  - Claude built a working prototype on a simulated release. It was a SvelteKit app, with a TypeScript scenario engine tested against an R reference, a map, country and compare pages, and a Methods page.
  - Choices made along the way:
    - Users move world prices by channel, or by commodity for a country's top three imports and exports.
    - A supply-disruption control (D-035).
    - Adjustable buffers.
    - The browser computes each scenario from a release of posterior draws.
    - No accounts or downloads, English only, monthly releases.
    - A light-gray theme.
  - After seeing it, the owner said: "I think we need to go back a few steps and think about this dashboard."
- **Decision:**
  - Move the prototype to `archive/scenario/` and stop building it. Moved: `app/`, plus `R/export_release_mock.R` and `R/scenario_reference.R`. Two `config.R` paths and a `.gitignore` exception were removed with it.
  - Rethink the dashboard before building again.
- **Consequences:**
  - **Under review, not standing:** the plan doc is marked on hold and kept as a record. The design choices above are under review.
  - **Still standing:** D-037 and D-038, the light-gray style, and the user list.
  - **Design doc sections to revisit:** "What users get" and "Requirements from the scenario tool" were written for the scenario tool.
  - **Restoring the prototype:** `archive/scenario/README.md` explains how.

## D-040 — This repo is the bronze → silver data pipeline
- **Date:** 2026-11-30
- **Status:** Accepted (owner). Carried out 2026-11-30, committed in 6f9ae8a.
- **Context:** The owner split the project across teams. On 2026-11-30: the Shiny app "is for the design team"; "focus on the data pipeline, not the modeling. The modeling will be left for the modeling team"; "your goal is to create an efficient bronze to silver data pipeline." And: "Ignore what you think the modeling team needs."
- **Decision:**
  - The repo covers ingest, bronze and silver only. The owner moved the app to `archive/shiny/`.
  - The model and gold-layer scripts moved to `archive/2026-11-30_pipeline_cleanup/` with their repo paths (D-031): `R/models/` (with its `archive/` and brms `cache/`), `compute_context_layer.R`, `compute_tiers.R`, `compute_changes.R`, `compute_narratives.R`. Also retired there: `compute_silver_comtrade_3monrollsum.R` (unused; the only copy of the Morgan–Reinhardt 3-month smoothing), `view_table.R` and the old `R/archive/` folder.
  - `config.R` lost the Bayes, tier and narrative settings; `run_pipeline.R` runs bronze → silver end to end.
  - The model-shaped silver tables were retired (owner's choice: keep the measures under neutral names): `d2_import_hhi_*` and `d3_export_fragility_*` (reshapes of group-table columns) are dropped; the anomaly z-scores moved from `monthly_disruption_d2/d3` to `silver.comtrade_anomalies_monthly`. `silver.bilateral_category_shares` (no writer) and `bronze.comtrade_d4_bilateral` (renamed `comtrade_bilateral_imports`) are dropped too.
  - The bronze Comtrade tables keep their annual versions and gain monthly twins, a code-month base table and a partner-concentration table; silver reads bronze only.
  - A unit-value index covers every subcategory with weights in kilograms (owner: "We need to include a unit-value index for all kilogram subcategories"). Comtrade's estimated quantities count (owner's choice).
    - **Method changed from the approved plan, on evidence (2026-11-30).** The plan's month-to-month chained index drifted on real data: across 2,066 import baskets its 2024 level sat a median 0.52 log points from an annual-average benchmark, 45% off by more than a factor of 2 (Ukraine cereals: 18.8 in 2020, 307 in 2024). It was replaced by the annual-overlap method (`R/unit_value_index.R`): months are compared with each code's previous-year level and the index is linked once a year through those levels. Against the matching annual chained index the median gap is 0.052 (2019) and 0.064 (2024). Not yet reviewed by the owner.
    - **Kilograms from net weight.** Before 2017 most monthly reports carry no quantity (50–76% of self-reported rows in 2010–2016) but do carry net weight; the kilogram measure is net weight where reported, else a quantity in kilograms. With it, 96% of basket-months have a price (75% before).
- **Consequences:**
  - The gold tables in `data/georisk.duckdb` stay but nothing in this repo writes them.
  - D-018 to D-022, D-034 to D-036 and D-039 describe the modeling and app projects; they stay as the record, but no work on them happens here.
  - CLAUDE.md and README describe the pipeline only; the indicator guide drops the model dimensions (D1–D4).

## D-041 — Track each country's own top five imports and exports, monthly and bilateral
- **Date:** 2026-11-30
- **Status:** Accepted (owner's design choices). Plan approved 2026-11-30 with the recommended defaults: window 2022–2024; chapter 99 never ranks, gold and electricity do; the profile download runs before the next main refresh; partners' reports fill partial years. Collection script written (`R/ingest_comtrade_profiles.R`, `run_comtrade_profiles.R`); Step 1 complete 2026-11-30 (99 calls, 0 errors). Ranking changed from the mean to the median year on 2026-11-30 (owner, "use the median"; `PROFILE_RANK_STAT`); profile `2022-2024_median_2026-11-30` built and approved by the owner the same day (`PROFILE_APPROVED_ID` in `config.R`). Monthly download (Step 3) started 2026-11-30, about 2,514 calls over six days. Not yet committed.
- **Test calls (2026-11-30, owner-approved):**
  - All reporters against Bangladesh, annual 2023, `cmdCode=AG4`: the API accepts the all-HS4 aggregate (comtradr's code list lacks it; the request is built with comtradr and the code swapped in). 34,455 rows, 160 reporters, 1,196 headings, 18 s; URL 1,651 characters. From partners' reports, Bangladesh's top five exports (all garments: 6109, 6203, 6110, 6204, 6104) are 56.5% of its exports; its top five imports (2710, 2711, 5201, 7204, 5205) are 22.9% of its imports.
  - Germany, monthly 2024, every partner, 10 large headings (8703, 3004, 8708, 3002, 8411, 2711, 2709, 8542, 8471, 8517): 23,473 rows, 221 partners, 16 s, well under the 100,000-row cap.
  - Netherlands (owner asked for it; API calls authorized freely), three calls:
    - Own annual reports 2022–2024, all HS4, one call: 7,358 rows. Top ten exports (2710, 8486, 8517, 9018, 3004, 8471, 2709, 9021, 2707, 3002) are 29.7% of exports; top ten imports (2709, 2710, 8517, 2711, 8471, 8703, 9018, 3004, 9021, 3002) are 32.6% of imports. The two lists share 8 headings, so 12 codes in all.
    - All reporters against the Netherlands, 2023, all HS4: **hit the 100,000-row cap** (139 reporters returned). Partner-side profile calls for big trading partners must be split (by flow, then by reporter group) and checked for the cap. On the truncated data, 7 of the top ten exports and 8 of the top ten imports agree with the Netherlands' own lists.
    - Monthly 2024, every partner, its 12 profile codes plus the all-goods total: 31,549 rows, 238 partners, 22 s. One call per country-year holds even for the largest re-export hub.
- **Context:**
  - The 224 tracked codes are chosen by commodity, not by country, so they miss many countries' largest trade (Bangladesh's garments, for example). The bronze top-5 tables rank only within those codes.
  - Many countries don't report monthly data to Comtrade: 52 to 81 a year in 2019–2025 (core manifest), and 51 have no monthly self-reports at all in 2022–2025, including IRN, IRQ, VEN, LBY, DZA, ARE, RUS, ETH, BGD, LKA and NPL. Some of the recent gap is reporting lag.
- **Decision (owner, 2026-11-30):**
  - Identify each country's **top ten imports and top ten exports** over all goods at **four-digit HS** (HS4). (Top five at first; changed to ten by the owner on 2026-11-30 after Bangladesh's top five imports came to only 22.9% of its imports.)
  - The profile is **fixed and reviewed yearly**, set from several years so one odd year doesn't decide it.
  - **Rank on the median year** of the window, with a heading absent in a year counting 0 for it (owner, 2026-11-30, after a review of one-year spikes). With the 2022–2024 window a heading needs real trade in at least two of the three years to place. Against the mean, the median replaces 259 of 3,460 entries in 194 of 346 country-flows; Nigeria's imports, for example, lose 8710 (armored vehicles: $9.2 billion in 2023 against $56 million and $2 million in the other years) and 8481 (valves, falling from $976 million to $306 million; its median is below 8704's and 8711's). Shares and coverage are still reported on mean values.
  - **Keep the bilateral detail: every partner** ("I think that it is important to keep the bilateral nature of these data").
  - Countries that don't report get their figures from their partners' reports (mirror data), as the parquet build already does for the 224 codes; annual self-reports, IMF Direction of Trade Statistics and JODI-Oil serve as checks where they apply.
- **Consequences:**
  - A new download set and build path, sized in the plan.
  - Mirror data carry known biases: CIF/FOB valuation (D-016), shipping lags, partners' reporting lags (provisional recent months, D-013), re-export hubs, trade between non-reporters, and relabeled sanctioned trade (oil).

## D-042 — HHIs only for top-ten products, food and fertilizer
- **Date:** 2026-11-30
- **Status:** Accepted (owner). Removal carried out 2026-11-30, committed in 6f9ae8a; the top-ten HHIs come with the profile data (D-041), not yet built.
- **Context:** The pipeline computed HHIs for every category and subcategory, cereals, energy, the Pink Sheet goods, manufactured groups, and commodity concentration in every group. The owner: "I think that we should only calculate hhi values based on a countries top 10 exports and imports, food, and fertilizer."
- **Decision (owner's choices, 2026-11-30):**
  - **Top-ten products (D-041):** partner HHI per product (suppliers of each top-ten import, buyers of each top-ten export), plus one HHI of how concentrated the country's trade is across its top ten.
  - **Food and fertilizer:** supplier HHI on imports only.
  - **All other HHIs removed now:** `bronze.comtrade_cereal_hhi` and `_monthly`, `bronze.comtrade_export_hhi` and `_monthly` (dropped); the partner-concentration table keeps food and fertilizer imports only; `commodity_hhi` leaves every silver group table; partner HHIs leave the export group tables; `partner_hhi` leaves the manufactured-goods tables.
- **Consequences:**
  - Silver import group tables keep `supplier_hhi`, `supplier_hhi_delta3`, `n_suppliers` and `top_supplier_share`, filled for food and fertilizer only.
  - Shares that are not HHIs stay (`top_commodity_share`, `top3_commodity_share`, top partner shares).
