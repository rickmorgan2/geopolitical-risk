# run_pipeline.R
# ------------------------------------------------------------------------------
# Bronze -> silver, end to end. Run from the repo root:
#
#   Rscript run_pipeline.R
#   # or open the .Rproj and source("run_pipeline.R")
#
# Steps (each can be switched off by setting the flag to FALSE before sourcing):
#   RUN_SOURCES   country frame and the non-Comtrade sources: WDI, IMF WEO, WTO,
#                 GDP, Census population, USGS, UCDP, ViEWS (network: APIs and
#                 public downloads; CENSUS_API_KEY in .env)
#   RUN_PRICES    Pink Sheet, IMF and unit-value prices, MUV deflator, and the
#                 enrichment of the Comtrade parquet (ingest_price_series.R)
#   RUN_COMTRADE  Comtrade bronze tables (ingest_comtrade.R)
#   RUN_SILVER    silver: Comtrade, USGS, macro ratios
#
# The Comtrade download and parquet build run separately, in
# run_comtrade_update.R. A failed step is reported and the run carries on; the
# summary at the end lists every step's outcome.
#
# PIPELINE_DB <- "<path>" before sourcing writes to that database instead of
# DB_PATH (e.g. a copy, to check a run before it reaches the live file). The
# price step still enriches the shared parquet in COMTRADE_PARQUET.
# ------------------------------------------------------------------------------

library(DBI)
library(duckdb)
library(dplyr)
library(readr)

options(error = NULL)   # clear any stale error handler (e.g. recover from .Rprofile)

if (!exists("RUN_SOURCES"))  RUN_SOURCES  <- TRUE
if (!exists("RUN_PRICES"))   RUN_PRICES   <- TRUE
if (!exists("RUN_COMTRADE")) RUN_COMTRADE <- TRUE
if (!exists("RUN_SILVER"))   RUN_SILVER   <- TRUE

if (file.exists(".env")) readRenviron(".env")   # API keys; never printed
source("config.R")
if (exists("PIPELINE_DB")) DB_PATH <- PIPELINE_DB
message("  [pipeline] database: ", DB_PATH)

dir.create(dirname(DB_PATH), showWarnings = FALSE, recursive = TRUE)
con <- dbConnect(duckdb(), DB_PATH)

pipeline_log <- list()
run_step <- function(name, file) {
  message(sprintf("\n===== %s (%s) =====", name, file))
  t0 <- Sys.time()
  ok <- tryCatch({ source(file); TRUE },
                 error = function(e) { message("  FAILED: ", conditionMessage(e)); FALSE })
  pipeline_log[[name]] <<- tibble(step = name, file = file, ok = ok,
                                  minutes = round(as.numeric(difftime(Sys.time(), t0, units = "mins")), 1))
  invisible(ok)
}

tryCatch({

  # -- Country frame -------------------------------------------------------------
  # The 174 countries every table is filtered to; iso3c is the key throughout.
  COUNTRY_FRAME <- read_csv(COUNTRY_FRAME_CSV, col_types = cols(.default = "c"),
                            show_col_types = FALSE) |>
    distinct(iso3c, .keep_all = TRUE)   # the frame lists Serbia twice
  write_bronze(COUNTRY_FRAME, "country_frame", con)

  # -- Non-Comtrade sources ---------------------------------------------------------
  if (RUN_SOURCES) {
    run_step("World Bank WDI",     "R/ingest_worldbank.R")
    run_step("IMF WEO",            "R/ingest_imf.R")
    run_step("WTO tariffs",        "R/ingest_wto.R")
    run_step("GDP",                "R/ingest_gdp.R")
    run_step("Population",         "R/ingest_population.R")
    run_step("USGS minerals",      "R/ingest_usgs.R")
    run_step("UCDP",               "R/ingest_ucdp.R")
    run_step("ViEWS",              "R/ingest_views.R")
  }

  # -- Comtrade bronze ------------------------------------------------------------
  if (RUN_PRICES)   run_step("Prices and deflator", "R/ingest_price_series.R")
  if (RUN_COMTRADE) run_step("Comtrade bronze",     "R/ingest_comtrade.R")

  # -- Silver ---------------------------------------------------------------------
  if (RUN_SILVER) {
    run_step("Comtrade silver",    "R/compute_silver_comtrade.R")
    run_step("USGS silver",        "R/compute_silver_usgs.R")
    run_step("Macro silver",       "R/transform_silver.R")
  }

}, finally = {
  dbDisconnect(con, shutdown = TRUE)
})

summary_tbl <- bind_rows(pipeline_log)
message("\n===== Pipeline summary =====")
print(as.data.frame(summary_tbl), row.names = FALSE)
if (nrow(summary_tbl) > 0 && !all(summary_tbl$ok))
  stop("Pipeline finished with failed steps: ", paste(summary_tbl$step[!summary_tbl$ok], collapse = ", "))
message("Pipeline run complete: ", format(Sys.time()))
