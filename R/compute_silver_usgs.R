# compute_silver_usgs.R
#
# Silver-layer: critical mineral production profile from USGS MCS.
#
# Structural supply concentration from mine production (bronze.usgs_production)
# and reserves (bronze.usgs_reserves). Annual, about 28 minerals, from the
# years the MCS editions in the pipeline cover.
#
# -- What this measures -------------------------------------------------------
#   production_share  A country's share of world production for each mineral
#                     in a given year (world = sum over countries in the frame).
#   global_hhi        Herfindahl-Hirschman index (0-1) of production shares for
#                     each mineral-year: high = globally concentrated supply.
#   reserve_share     A country's share of world reserves (latest edition).
#   rp_ratio          Reserves / production: years of supply at current
#                     extraction rates.
#
#   Direction is ambiguous: a dominant producer (DRC in cobalt) holds leverage
#   as much as it carries exposure, so these are context, not risk scores.
#
# -- Output -------------------------------------------------------------------
#   silver.critical_mineral_profile   country-mineral-year production context
#   silver.critical_mineral_global    mineral-year global supply concentration
#
# Expects: `con` and config.R (shared writers).

library(DBI)
library(dplyr)
library(purrr)

if (!exists("con")) stop("No DB connection. Run via run_pipeline.R")

message("--- USGS silver: building critical mineral profiles ---")

production <- dbGetQuery(con, "
  SELECT iso3c AS country_code, usgs_commodity, year, production
  FROM bronze.usgs_production
  WHERE production IS NOT NULL AND production > 0
") |> as_tibble()

reserves <- dbGetQuery(con, "
  SELECT iso3c AS country_code, usgs_commodity, mcs_edition, reserves
  FROM bronze.usgs_reserves
  WHERE reserves IS NOT NULL AND reserves > 0
") |> as_tibble()

country_names <- dbGetQuery(
  con, "SELECT iso3c AS country_code, country_name FROM bronze.country_frame"
)

if (nrow(production) == 0)
  stop("bronze.usgs_production is empty -- run ingest_usgs.R first")

# -- Global supply concentration (mineral-year) --------------------------------

global_supply <- production |>
  group_by(usgs_commodity, year) |>
  summarise(
    world_production   = sum(production, na.rm = TRUE),
    n_producers        = n_distinct(country_code),
    global_hhi         = sum((production / sum(production))^2),
    top_producer_share = max(production / sum(production)),
    .groups = "drop"
  ) |>
  arrange(usgs_commodity, year)

# -- Country-mineral production profile (country-mineral-year) -----------------

country_profile <- production |>
  left_join(global_supply |> select(usgs_commodity, year, world_production),
            by = c("usgs_commodity", "year")) |>
  mutate(production_share = production / world_production) |>
  arrange(country_code, usgs_commodity, year) |>
  group_by(country_code, usgs_commodity) |>
  mutate(production_yoy = if_else(lag(year) == year - 1L, production / lag(production) - 1, NA_real_)) |>
  ungroup()

# Reserves: latest edition per country-mineral (a snapshot, not a time series)
reserves_latest <- reserves |>
  group_by(country_code, usgs_commodity) |>
  slice_max(mcs_edition, n = 1, with_ties = FALSE) |>
  ungroup() |>
  select(country_code, usgs_commodity, reserves, mcs_edition)

world_reserves <- reserves_latest |>
  group_by(usgs_commodity) |>
  summarise(world_reserves = sum(reserves, na.rm = TRUE), .groups = "drop")

reserves_profile <- reserves_latest |>
  left_join(world_reserves, by = "usgs_commodity") |>
  mutate(reserve_share = reserves / world_reserves) |>
  select(country_code, usgs_commodity, reserves, reserve_share, mcs_edition)

critical_mineral_profile <- country_profile |>
  left_join(reserves_profile, by = c("country_code", "usgs_commodity")) |>
  mutate(rp_ratio = if_else(production > 0, reserves / production, NA_real_)) |>
  left_join(country_names, by = "country_code") |>
  left_join(global_supply |> select(usgs_commodity, year, global_hhi, n_producers,
                                    top_producer_share),
            by = c("usgs_commodity", "year")) |>
  select(country_code, country_name, usgs_commodity, year,
         production, production_share, production_yoy,
         reserves, reserve_share, rp_ratio, mcs_edition,
         global_hhi, n_producers, top_producer_share) |>
  arrange(usgs_commodity, desc(production_share), year)

write_silver(critical_mineral_profile, "critical_mineral_profile", con)
write_silver(global_supply,            "critical_mineral_global",  con)

# -- Summary ------------------------------------------------------------------

message("--- USGS silver complete ---")
message(sprintf("  critical_mineral_profile: %d rows | %d countries | %d minerals | years %d-%d",
                nrow(critical_mineral_profile),
                n_distinct(critical_mineral_profile$country_code),
                n_distinct(critical_mineral_profile$usgs_commodity),
                min(critical_mineral_profile$year, na.rm = TRUE),
                max(critical_mineral_profile$year, na.rm = TRUE)))

recent_yr <- max(global_supply$year, na.rm = TRUE)
concentrated <- global_supply |>
  filter(year == recent_yr, global_hhi > 0.25) |>
  arrange(desc(global_hhi)) |>
  select(usgs_commodity, global_hhi, n_producers, top_producer_share) |>
  mutate(across(where(is.numeric), \(x) round(x, 3)))
message(sprintf("  Highly concentrated minerals (global HHI > 0.25) in %d:", recent_yr))
print(concentrated)
