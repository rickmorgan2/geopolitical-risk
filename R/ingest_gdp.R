# ingest_gdp.R
# ------------------------------------------------------------------------------
# Bronze-layer ingestion of GDP data from local CSV files.
#
# -- Source --------------------------------------------------------------------
#   CSV files in GDP_RAW_DIR (data/gdp_raw/), keyed by Gleditsch-Ward code and
#   holding WDI series. The same series also arrive through ingest_worldbank.R;
#   this table keeps the local copy.
#   Key: gwcode -> joined to bronze.country_frame for iso3c
#
# -- Columns -------------------------------------------------------------------
#   gdp_const_usd             NY.GDP.MKTP.KD    constant USD
#   gdp_growth_pct            NY.GDP.MKTP.KD.ZG growth %
#   gdp_per_capita_const_usd  NY.GDP.PCAP.KD    per capita constant USD
#   gdp_per_capita_growth_pct NY.GDP.PCAP.KD.ZG per capita growth %
#
# -- Output --------------------------------------------------------------------
#   bronze.gdp_annual   iso3c, year, gdp_const_usd, gdp_growth_pct,
#                       gdp_per_capita_const_usd, gdp_per_capita_growth_pct
#
# Expects: `con` and config.R values (GDP_RAW_DIR, MACRO_START_YR).
# ------------------------------------------------------------------------------

library(DBI)
library(dplyr)
library(readr)
library(purrr)

if (!exists("con")) stop("No DB connection. Run via run_pipeline.R")
if (!exists("GDP_RAW_DIR"))    GDP_RAW_DIR    <- "data/gdp_raw"
if (!exists("MACRO_START_YR")) MACRO_START_YR <- 2010L

message("--- GDP: loading from ", GDP_RAW_DIR, " ---")

gdp_files <- list.files(GDP_RAW_DIR, pattern = "\\.csv$", full.names = TRUE, recursive = TRUE)
if (length(gdp_files) == 0) stop("No CSV files found in GDP_RAW_DIR: ", GDP_RAW_DIR)

country_frame <- dbGetQuery(con, "SELECT gwcode, iso3c FROM bronze.country_frame") |>
  as_tibble() |>
  mutate(gwcode = as.integer(gwcode)) |>
  distinct(gwcode, .keep_all = TRUE)

gdp_raw <- read_csv(gdp_files, col_types = cols(.default = "d"), show_col_types = FALSE) |>
  mutate(gwcode = as.integer(gwcode), year = as.integer(year)) |>
  filter(year >= MACRO_START_YR)

gdp_annual <- gdp_raw |>
  inner_join(country_frame, by = "gwcode") |>
  transmute(
    iso3c,
    year,
    gdp_const_usd             = NY.GDP.MKTP.KD,
    gdp_growth_pct            = NY.GDP.MKTP.KD.ZG,
    gdp_per_capita_const_usd  = NY.GDP.PCAP.KD,
    gdp_per_capita_growth_pct = NY.GDP.PCAP.KD.ZG
  ) |>
  arrange(iso3c, year)

write_bronze(gdp_annual, "gdp_annual", con)

message("--- GDP ingest complete ---")
