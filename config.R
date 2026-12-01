# config.R
# ------------------------------------------------------------------------------
# Paths and parameters for the bronze -> silver data pipeline: the single source
# of truth. Sourced first by run_pipeline.R and run_comtrade_update.R; every
# script inherits these values. Also loads the shared writers in
# R/pipeline_helpers.R.
#
# API keys are read from environment variables, never stored here. They live in
# .env (gitignored), loaded by the run scripts with readRenviron(".env"):
#   COMTRADE_API_KEY   UN Comtrade downloads
#   CENSUS_API_KEY     US Census IDB population
# ------------------------------------------------------------------------------

# -- Paths ---------------------------------------------------------------------

DB_PATH               <- "data/georisk.duckdb"
COMTRADE_CSV_DIR      <- "data/comtrade_csv"         # intermediate CSVs from download step
COMTRADE_PARQUET      <- "data/comtrade_parquet"     # hive-partitioned final parquet
COMTRADE_SUMMARY_DIR  <- "data/comtrade_summaries"   # CIF/FOB ratio cache
COMTRADE_MANIFEST     <- "data/comtrade_download_manifest.csv"  # per country-year download status
COMTRADE_WORLD_DIR    <- "data/comtrade_world"       # reporters' World totals (partner coverage, D-014)
COMTRADE_WORLD_MANIFEST <- "data/comtrade_world_manifest.csv"  # World-only fetch status (D-023)
COMTRADE_EXT_CSV_DIR  <- "data/comtrade_csv_ext"     # extension code set, 2013 on (D-027)
COMTRADE_EXT_MANIFEST <- "data/comtrade_ext_manifest.csv"  # extension download status
COMTRADE_EXT_WORLD_DIR <- "data/comtrade_world_ext"  # World totals for the extension codes
COMMODITY_CODES_CSV   <- "data/all-commodity-codes.csv"
CROSSWALK_CSV         <- "data/comtrade_price_crosswalk.csv"
COMTRADE_QTY_CODES_CSV <- "data/comtrade_qty_codes.csv"
PINK_SHEET_XLSX       <- "data/raw_pink_sheet_price/CMO-Historical-Data-Monthly.xlsx"
PINK_SHEET_ANNUAL_XLSX <- "data/raw_pink_sheet_price/CMO-Historical-Data-Annual.xlsx"  # MUV deflator (D-025)
FRED_CACHE_DIR        <- "data/raw_fred"             # cached IMF price series from FRED
COUNTRY_FRAME_CSV     <- "country_code_frame.csv"
GDP_RAW_DIR           <- "data/gdp_raw"              # GDP CSVs keyed by Gleditsch-Ward code
WTO_RAW_DIR           <- "data/raw_wto"              # cached WTO Tariff Profiles ZIPs
USGS_RAW_DIR          <- "data/raw_usgs"             # cached USGS Mineral Commodity Summaries CSVs
UCDP_RAW_DIR          <- "data/raw_ucdp"             # UCDP GED + Candidate downloads (D-018)
UCDP_GED_VERSION      <- "26.1"                      # final GED release; covers 1989 through 2025
UCDP_CANDIDATE_FIRST_YEAR <- 2021L                   # monthly Candidate releases kept from this year
VIEWS_RAW_DIR         <- "data/raw_views"            # cached ViEWS API responses (D-019)

# -- Data window ---------------------------------------------------------------
# 2015 is the start year of every Comtrade output (D-027). Rolling windows need
# burn-in: they read 2013-2014, and only bronze.comtrade_code_monthly (the base
# table silver builds from) keeps those years. The annual macro and population
# sources are read from 2010 so that lags and growth rates exist by 2015.
START_YR            <- 2015L
TS_START_YR         <- 2015L
M_TS_START_YR       <- 2015L    # monthly series start
BURN_IN_START_YR    <- 2013L    # rolling windows read from here
MACRO_START_YR      <- 2010L    # WDI, WEO, GDP and population are read from here
USGS_MCS_EDITIONS   <- 2022:as.integer(format(Sys.Date(), "%Y"))  # editions not yet published are skipped

# -- Comtrade quality thresholds -----------------------------------------------

CMD_MIN_USD         <- 1e5     # US$: a commodity is active once a month reaches this; YoY needs a 12m base this big
YOY_CAP             <- 500     # YoY % change winsorized at this value (pp)

# -- Unit-value index ----------------------------------------------------------
# Index of unit values (US$ per kilogram) by subcategory and group, annual-
# overlap method (R/unit_value_index.R): each month, a code's unit value is
# compared with its median monthly unit value in the previous year (which needs
# at least UV_MIN_BASE_MONTHS months). A unit value more than a factor of
# exp(UV_MAX_DLN) away from that base is treated as a recording error.
UV_MAX_DLN          <- log(5)
UV_MIN_BASE_MONTHS  <- 3L
UV_INDEX_BASE_YR    <- 2015L   # index = 100 on average in this year

# -- Top-ten profiles (D-041) --------------------------------------------------
# Each country's top ten imports and exports (HS4, all goods), fixed for a
# window of years and reviewed yearly, then tracked monthly with every partner.
# R/ingest_comtrade_profiles.R; run with run_comtrade_profiles.R.
PROFILE_ANNUAL_DIR      <- "data/comtrade_profile_annual"   # self/ and mirror/ annual all-HS4 files
PROFILE_ANNUAL_MANIFEST <- "data/comtrade_profile_annual_manifest.csv"         # own reports
PROFILE_ANNUAL_MIRROR_MANIFEST <- "data/comtrade_profile_annual_mirror_manifest.csv"  # partners' reports
PROFILES_CSV            <- "data/comtrade_profiles.csv"     # the top-ten list, for review
PROFILE_CSV_DIR         <- "data/comtrade_profile_csv"      # monthly, own reports
PROFILE_MANIFEST        <- "data/comtrade_profile_manifest.csv"
PROFILE_MIRROR_DIR      <- "data/comtrade_profile_mirror"   # monthly, partners' reports
PROFILE_MIRROR_MANIFEST <- "data/comtrade_profile_mirror_manifest.csv"
PROFILE_WINDOW          <- 2022:2024    # years the top ten are ranked on
PROFILE_TOP_N           <- 10L
PROFILE_RANK_STAT       <- "median"     # rank on the median year, so a one-year spike can't
                                        # place a heading (owner, 2026-11-30); "mean" also works
PROFILE_EXCLUDE_RE      <- "^99"        # chapter 99 (confidential, not elsewhere specified) never ranks
PROFILE_YEARS           <- BURN_IN_START_YR:as.integer(format(Sys.Date(), "%Y"))  # monthly series
PROFILE_APPROVED_ID     <- "2022-2024_median_2026-11-30"  # owner approved 2026-11-30; the monthly
                                          # download runs only for the profile_id in PROFILES_CSV that matches

# -- API keys ------------------------------------------------------------------

COMTRADE_API_KEY    <- Sys.getenv("COMTRADE_API_KEY")

# -- Shared writers --------------------------------------------------------------

source("R/pipeline_helpers.R")

message(sprintf("  [config] START_YR=%d | burn-in from %d | macro from %d",
                START_YR, BURN_IN_START_YR, MACRO_START_YR))
