# ingest_imf.R
#
# Bronze-layer ingestion from the IMF World Economic Outlook DataMapper API.
#
# -- WEO DataMapper ------------------------------------------------------------
#   Annual series with five-year projections (not available in WDI):
#     - Current account % GDP              (BCA_NGDPD)
#     - General government gross debt % GDP (GGXWDG_NGDP)
#     - Fiscal balance % GDP               (GGXCNL_NGDP)
#     - CPI inflation % change             (PCPIPCH)
#     - Real GDP growth %                  (NGDP_RPCH)
#   Read from MACRO_START_YR. Projection years are kept and flagged:
#   is_projection is TRUE from the year of the pull on. The last years before
#   that can still be IMF estimates; the DataMapper does not mark them.
#
#   Monthly CPI: the IMF SDMX CPI endpoint returned no data when tried, so there
#   is no monthly CPI table. Annual CPI is also in bronze.wb_wdi_raw (WDI).
#
# -- Output --------------------------------------------------------------------
#   bronze.imf_weo_annual   iso3c, imf_country_code, indicator_code,
#                           indicator_label, year, value, is_projection
#
# Expects: `con` and config.R values (MACRO_START_YR).

library(httr2)
library(dplyr)
library(purrr)
library(DBI)

if (!exists("con")) stop("No DB connection. Run via run_pipeline.R")
if (!exists("MACRO_START_YR")) MACRO_START_YR <- 2010L

WEO_BASE <- "https://www.imf.org/external/datamapper/api/v1"

WEO_INDICATORS <- c(
  BCA_NGDPD    = "current_account_pct_gdp",
  GGXWDG_NGDP  = "govt_gross_debt_pct_gdp",
  GGXCNL_NGDP  = "fiscal_balance_pct_gdp",
  PCPIPCH      = "inflation_cpi_pct",
  NGDP_RPCH    = "gdp_growth_pct"
)

# -- Fetch ---------------------------------------------------------------------

message("--- IMF WEO DataMapper: annual series ---")

fetch_weo <- function(indicator_code) {
  message(sprintf("  pulling WEO: %s (%s)", indicator_code, WEO_INDICATORS[indicator_code]))

  raw <- request(sprintf("%s/%s", WEO_BASE, indicator_code)) |>
    req_timeout(60) |>
    req_retry(max_tries = 3, backoff = \(i) i * 5) |>
    req_perform() |>
    resp_body_json(simplifyVector = TRUE)

  values <- raw[["values"]][[indicator_code]]

  map(names(values), \(country_code) {
    series <- values[[country_code]]
    tibble(
      imf_country_code = country_code,
      indicator_code   = indicator_code,
      indicator_label  = WEO_INDICATORS[indicator_code],
      time_period_raw  = names(series),
      year             = as.integer(names(series)),
      value            = as.double(unlist(series))
    )
  }) |>
    list_rbind() |>
    filter(!is.na(value), year >= MACRO_START_YR)
}

weo_annual <- names(WEO_INDICATORS) |>
  map(fetch_weo) |>
  list_rbind()

# -- Reconcile WEO codes to iso3c ----------------------------------------------
# WEO uses ISO3 alpha codes for most countries. Exceptions map here
# (NA = not a sovereign state in the frame). Aggregates (EMU, G20 ...) drop out.
WEO_EXCEPTIONS <- c(
  "UVK" = "XKX",          # Kosovo: WEO uses UVK
  "WBG" = NA_character_   # West Bank and Gaza: not in the frame
)

if (!exists("COUNTRY_FRAME")) {
  COUNTRY_FRAME <- dbReadTable(con, DBI::Id(schema = "bronze", table = "country_frame"))
}
iso3c_lookup <- setNames(COUNTRY_FRAME$iso3c, COUNTRY_FRAME$iso3c)

weo_reconciled <- weo_annual |>
  mutate(iso3c = coalesce(iso3c_lookup[imf_country_code], WEO_EXCEPTIONS[imf_country_code]))

unresolved_weo <- weo_reconciled |> filter(is.na(iso3c)) |> distinct(imf_country_code) |> pull()
if (length(unresolved_weo) > 0)
  message(sprintf("  [IMF WEO] %d code(s) unresolved (aggregates/territories, dropped): %s",
                  length(unresolved_weo), paste(sort(unresolved_weo), collapse = ", ")))

pull_year <- as.integer(format(Sys.Date(), "%Y"))
weo_annual <- weo_reconciled |>
  filter(!is.na(iso3c)) |>
  mutate(is_projection = year >= pull_year) |>
  relocate(iso3c, .before = imf_country_code)

write_bronze(weo_annual, "imf_weo_annual", con)
drop_tables(con, "bronze", "imf_ifs_monthly")   # empty placeholder, no longer written

message("--- IMF ingest complete ---")
message(sprintf("  WEO annual: %d rows (%d indicators, %d countries, %d-%d; projections from %d)",
                nrow(weo_annual), n_distinct(weo_annual$indicator_code),
                n_distinct(weo_annual$iso3c), min(weo_annual$year), max(weo_annual$year), pull_year))
