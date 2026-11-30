# ingest_comtrade.R
#
# Bronze-layer aggregation from the Comtrade bilateral parquet built by
# ingest_comtrade_build.R and enriched by ingest_price_series.R. Does NOT
# download or re-process raw data.
#
# -- Source parquet ------------------------------------------------------------
#   Path: COMTRADE_PARQUET (config.R), hive-partitioned iso3c={ISO3C}/yr={YEAR}/
#   Coverage: the country frame, 224 active HS codes (core and extension sets,
#             D-027, D-029), monthly
#   Values: constant_value_2024 (deflated with the World Bank MUV index to 2024
#           US$, D-025); mirrored gaps filled
#   Broad headings (broad_heading = 1) count for exposure only and are left out
#   of every table here (D-029). Manufactured goods (manufactured = 1: chips,
#   magnets, arms, explosives) are kept out of the commodity tables and get
#   their own tables (D-032).
#
# -- Output tables -------------------------------------------------------------
#   Every table starts in START_YR except comtrade_code_monthly, which keeps
#   BURN_IN_START_YR on as burn-in for rolling windows in silver.
#
#   Base
#     comtrade_code_monthly            country, month, flow, HS code: value (2024 US$
#                                      and nominal), kilograms, quantity and unit,
#                                      mirror share, partners. Silver builds from it.
#     comtrade_partner_concentration_monthly
#                                      country, month: supplier HHI (0-1), suppliers, top
#                                      supplier, over the trailing 12 months, for food and
#                                      fertilizer imports. These are the only HHIs on the
#                                      tracked codes (D-042); the top-ten product HHIs
#                                      come with the profile data (D-041).
#     cmd_meta                         the active codes and their flags (crosswalk)
#
#   Annual, with a monthly twin (<table>_monthly)
#     comtrade_food_net_trade          food subcategory exports, imports, net trade
#     comtrade_food_price_volatility   food import unit-value index: level and volatility
#     comtrade_top5_commodities        five largest commodities by value
#     comtrade_commodity_exposure      energy and food shares of tracked trade
#     comtrade_bilateral_imports       imports of priced, food and energy goods by partner
#     comtrade_manufactured_trade      manufactured groups: value, mirror share, partners
#   Monthly only
#     comtrade_mirror_share            share of value from partner reports
#
#   Monthly twins: sums and shares are per calendar month; rankings and the
#   supplier HHIs use the trailing 12 calendar months ending that month, so the
#   December value equals the calendar year's. n_months_12m counts the months
#   in the window with data. Each country-flow stops at its last month with
#   data. The latest year is partial; annual rows for it cover fewer months.
#
# Expects: `con` and config.R (paths, START_YR, BURN_IN_START_YR, shared writers)

library(DBI)
library(dplyr)
library(purrr)
library(glue)

if (!exists("con")) stop("No DB connection. Run via run_pipeline.R")
source("R/unit_value_index.R")

WORLD_CODES <- "('WLD', '_X', 'W00')"   # partner aggregates, never a trading partner

# -- Setup ---------------------------------------------------------------------

message("--- Comtrade bronze: setup ---")

if (!file.exists(COMTRADE_PARQUET)) stop("Comtrade parquet not found: ", COMTRADE_PARQUET)
parquet_root <- gsub("\\\\", "/", normalizePath(COMTRADE_PARQUET))
glob <- paste0(parquet_root, "/**/*.parquet")

if (!exists("COUNTRY_FRAME"))
  COUNTRY_FRAME <- dbReadTable(con, DBI::Id(schema = "bronze", table = "country_frame"))
dbWriteTable(con, "country_spine_tmp", data.frame(iso3c = unique(COUNTRY_FRAME$iso3c)),
             overwrite = TRUE, temporary = TRUE)

flag01 <- function(x) as.integer(coalesce(na_if(x, ""), "0"))
cmd_meta <- read.csv(CROSSWALK_CSV, colClasses = "character") |>
  filter(in_data == "TRUE") |>                          # plywood stays excluded (D-029)
  mutate(
    cmd_code         = ifelse(nchar(cmd_code) %% 2 == 1, paste0("0", cmd_code), cmd_code),
    pink_sheet       = flag01(pink_sheet),
    broad_heading    = flag01(broad_heading),
    conflict_mineral = flag01(conflict_mineral),
    critical_mineral = flag01(critical_mineral),
    manufactured     = flag01(manufactured)             # D-032
  ) |>
  select(cmd_code, commodity_name, pink_sheet, category, subcategory, price_source,
         price_name, in_data, parent_code, broad_heading, conflict_mineral, manufactured,
         critical_mineral)
dbWriteTable(con, "cmd_meta_tmp", cmd_meta, overwrite = TRUE, temporary = TRUE)
write_bronze(cmd_meta, "cmd_meta", con)

# Commodity rows (no broad headings, no manufactured goods), with a month index
# mi = year * 12 + month - 1. Columns are matched by name: partitions written at
# different times may order them differently.
dbExecute(con, glue("
  CREATE OR REPLACE TEMP VIEW ct_raw AS
  SELECT p.*, p.yr * 12 + p.mon - 1 AS mi, m.pink_sheet
  FROM read_parquet('{glob}', hive_partitioning = TRUE, union_by_name = TRUE) p
  JOIN country_spine_tmp s USING (iso3c)
  JOIN cmd_meta_tmp m ON p.cmd_code = m.cmd_code AND m.broad_heading = 0 AND m.manufactured = 0
  WHERE p.yr >= {BURN_IN_START_YR} AND p.constant_value_2024 > 0
"))
dbExecute(con, glue("
  CREATE OR REPLACE TEMP VIEW ct_manu AS
  SELECT p.*, p.yr * 12 + p.mon - 1 AS mi, m.subcategory AS manu_group
  FROM read_parquet('{glob}', hive_partitioning = TRUE, union_by_name = TRUE) p
  JOIN country_spine_tmp s USING (iso3c)
  JOIN cmd_meta_tmp m ON p.cmd_code = m.cmd_code AND m.broad_heading = 0 AND m.manufactured = 1
  WHERE p.yr >= {START_YR} AND p.constant_value_2024 > 0
"))

# -- Base: code-month table --------------------------------------------------------
# kg is the net weight where the row reports one, otherwise the quantity when it
# is in kilograms (unit code 8); value_kg is the value of the rows that have kg.
# Before 2017 most monthly reports carry no quantity but do carry net weight
# (79-89% of self-reported rows); where both exist for kilogram codes they agree
# (median quantity / net weight = 1). qty and qty_unit_code hold the code's main
# quantity (the unit with the most value).

message("--- Comtrade bronze: code-month base table ---")

write_bronze_sql(con, "comtrade_code_monthly", "
  WITH r AS (
    SELECT *, CASE WHEN net_wgt_comtrade > 0 THEN net_wgt_comtrade
                   WHEN qty_unit_code = 8 AND qty_comtrade > 0 THEN qty_comtrade END AS row_kg
    FROM ct_raw
  ),
  u AS (
    SELECT iso3c, yr, mon, mi, flow_desc, cmd_code, qty_unit_code,
           SUM(constant_value_2024)                                          AS v,
           SUM(primary_value)                                                AS vn,
           SUM(CASE WHEN mirrored THEN constant_value_2024 ELSE 0 END)       AS vm,
           SUM(CASE WHEN qty_comtrade > 0 THEN qty_comtrade END)             AS q,
           SUM(CASE WHEN qty_comtrade > 0 THEN constant_value_2024 END)      AS vq,
           SUM(row_kg)                                                       AS kg,
           SUM(CASE WHEN row_kg IS NOT NULL THEN constant_value_2024 END)    AS vkg
    FROM r GROUP BY ALL
  ),
  codes AS (
    SELECT iso3c, yr, mon, mi, flow_desc, cmd_code,
           SUM(v)                                                AS value_usd,
           SUM(vn)                                               AS value_usd_nominal,
           SUM(vm) / SUM(v)                                      AS mirror_share,
           SUM(kg)                                               AS kg,
           SUM(vkg)                                              AS value_kg,
           ARG_MAX(qty_unit_code, COALESCE(vq, 0))               AS qty_unit_code,
           ARG_MAX(q, COALESCE(vq, 0))                           AS qty
    FROM u GROUP BY ALL
  ),
  partners AS (
    SELECT iso3c, mi, flow_desc, cmd_code, COUNT(DISTINCT partner_iso3c) AS n_partners
    FROM ct_raw WHERE partner_iso3c NOT IN ('WLD', '_X', 'W00') GROUP BY ALL
  )
  SELECT c.iso3c, c.yr, c.mon, c.mi, c.flow_desc, c.cmd_code,
         m.commodity_name, m.category, m.subcategory, m.pink_sheet,
         c.value_usd, c.value_usd_nominal, c.kg, c.value_kg, c.qty, c.qty_unit_code,
         c.mirror_share, COALESCE(p.n_partners, 0) AS n_partners
  FROM codes c
  JOIN cmd_meta_tmp m USING (cmd_code)
  LEFT JOIN partners p USING (iso3c, mi, flow_desc, cmd_code)
  ORDER BY c.iso3c, c.mi, c.flow_desc, c.cmd_code
")

# Last month with data for each country and flow: monthly tables stop there
dbExecute(con, glue("
  CREATE OR REPLACE TEMP TABLE last_month AS
  SELECT iso3c, flow_desc, MAX(mi) AS last_mi
  FROM bronze.comtrade_code_monthly GROUP BY ALL
"))
# Months with data per country and flow (for n_months_12m)
dbExecute(con, glue("
  CREATE OR REPLACE TEMP TABLE data_months AS
  SELECT DISTINCT iso3c, flow_desc, mi FROM bronze.comtrade_code_monthly
"))

cm <- "(SELECT * FROM bronze.comtrade_code_monthly WHERE yr >= {START_YR})"
cm <- glue(cm)

# -- A. Food -------------------------------------------------------------------

message("--- Comtrade bronze: food ---")

food_sql <- function(by_month) {
  k <- if (by_month) "iso3c, yr, mon" else "iso3c, yr"
  glue("
    SELECT {k}, subcategory AS food_subcategory,
      SUM(CASE WHEN flow_desc = 'Export' THEN value_usd ELSE 0 END) AS export_value_usd,
      SUM(CASE WHEN flow_desc = 'Import' THEN value_usd ELSE 0 END) AS import_value_usd,
      SUM(CASE WHEN flow_desc = 'Export' THEN value_usd ELSE -value_usd END) AS net_trade_usd,
      COUNT(DISTINCT commodity_name) AS n_commodities
    FROM {cm} WHERE category = 'Food'
    GROUP BY {k}, subcategory
    ORDER BY {k}, subcategory")
}
write_bronze_sql(con, "comtrade_food_net_trade",         food_sql(FALSE))
write_bronze_sql(con, "comtrade_food_net_trade_monthly", food_sql(TRUE))

# Food import unit-value index by subcategory (R/unit_value_index.R)
dbExecute(con, "
  CREATE OR REPLACE TEMP VIEW uv_food_in AS
  SELECT iso3c, subcategory, cmd_code, mi, value_usd, value_kg, kg
  FROM bronze.comtrade_code_monthly
  WHERE flow_desc = 'Import' AND category = 'Food'
")
food_uv <- compute_uv_index(con, "uv_food_in", c("iso3c", "subcategory"))
dbWriteTable(con, "food_uv_tmp", food_uv, overwrite = TRUE, temporary = TRUE)

# Annual: months with a priced change; at least 6 in the year
write_bronze_sql(con, "comtrade_food_price_volatility", glue("
  SELECT iso3c, year AS yr, subcategory,
         AVG(uv_index)                                  AS avg_uv_index,
         STDDEV_SAMP(uv_index)                          AS sd_uv_index,
         STDDEV_SAMP(uv_index) / AVG(uv_index)          AS price_cv,
         STDDEV_SAMP(uv_dln)                            AS dln_sd,
         COUNT(*)                                       AS n_months_observed
  FROM food_uv_tmp
  WHERE year >= {START_YR} AND n_codes_priced > 0
  GROUP BY ALL HAVING COUNT(*) >= 6
  ORDER BY iso3c, yr, subcategory"))

write_bronze_sql(con, "comtrade_food_price_volatility_monthly", glue("
  WITH w AS (
    SELECT *,
      STDDEV_SAMP(CASE WHEN n_codes_priced > 0 THEN uv_index END) OVER w12 /
        AVG(CASE WHEN n_codes_priced > 0 THEN uv_index END) OVER w12 AS cv_raw,
      COUNT(CASE WHEN n_codes_priced > 0 THEN 1 END) OVER w12      AS n_months_12m
    FROM food_uv_tmp
    WINDOW w12 AS (PARTITION BY iso3c, subcategory ORDER BY mi RANGE BETWEEN 11 PRECEDING AND CURRENT ROW)
  )
  SELECT iso3c, year AS yr, month AS mon, subcategory, uv_index, uv_dln,
         CASE WHEN n_months_12m >= 6 THEN cv_raw END AS price_cv_12m,
         uv_vol_12m, n_codes_priced, value_coverage, n_months_12m
  FROM w WHERE year >= {START_YR}
  ORDER BY iso3c, yr, mon, subcategory"))

# -- B. Rankings and exposure -------------------------------------------------------

message("--- Comtrade bronze: rankings and exposure ---")

write_bronze_sql(con, "comtrade_top5_commodities", glue("
  WITH flows AS (
    SELECT iso3c, yr, flow_desc, commodity_name, category, subcategory,
           SUM(value_usd) AS trade_value_usd
    FROM {cm} GROUP BY ALL
  ),
  ranked AS (
    SELECT *, ROW_NUMBER() OVER (PARTITION BY iso3c, yr, flow_desc
                                 ORDER BY trade_value_usd DESC, commodity_name) AS rank
    FROM flows
  )
  SELECT * FROM ranked WHERE rank <= 5 ORDER BY iso3c, yr, flow_desc, rank"))

exposure_sql <- function(by_month) {
  k <- if (by_month) "iso3c, yr, mon, flow_desc" else "iso3c, yr, flow_desc"
  glue("
    WITH by_cmd AS (
      SELECT {k}, commodity_name, category, SUM(value_usd) AS v FROM {cm} GROUP BY ALL
    ),
    totals AS (
      SELECT {k},
        SUM(v)                                                AS total_value_usd,
        SUM(CASE WHEN category = 'Energy' THEN v ELSE 0 END)  AS energy_value,
        SUM(CASE WHEN category = 'Food'   THEN v ELSE 0 END)  AS food_value,
        COUNT(DISTINCT commodity_name)                        AS n_commodities,
        ARG_MAX(commodity_name, v)                            AS top_commodity_name,
        MAX(v)                                                AS top_v
      FROM by_cmd GROUP BY ALL
    )
    SELECT {k}, total_value_usd, energy_value, food_value, n_commodities,
           energy_value / NULLIF(total_value_usd, 0) AS energy_share,
           food_value   / NULLIF(total_value_usd, 0) AS food_share,
           top_commodity_name,
           top_v / NULLIF(total_value_usd, 0)        AS top_commodity_share
    FROM totals ORDER BY {k}")
}
write_bronze_sql(con, "comtrade_commodity_exposure",         exposure_sql(FALSE))
write_bronze_sql(con, "comtrade_commodity_exposure_monthly", exposure_sql(TRUE))

# -- C. Mirror share -----------------------------------------------------------

message("--- Comtrade bronze: mirror share ---")

write_bronze_sql(con, "comtrade_mirror_share", glue("
  SELECT iso3c AS country_code, yr AS year, mon AS month, flow_desc,
         SUM(value_usd)                                  AS total_value_usd,
         SUM(value_usd * mirror_share)                   AS mirrored_value_usd,
         SUM(value_usd * mirror_share) / SUM(value_usd)  AS mirror_share
  FROM {cm} GROUP BY ALL ORDER BY country_code, year, month, flow_desc"))

# -- D. Bilateral imports (priced, food and energy goods) -----------------------

message("--- Comtrade bronze: bilateral imports ---")

bilateral_sql <- function(by_month) {
  k <- if (by_month) "iso3c AS country_code, yr AS year, mon AS month" else "iso3c AS country_code, yr AS year"
  g <- if (by_month) "iso3c, yr, mon" else "iso3c, yr"
  glue("
    SELECT {k}, partner_iso3c AS partner_code, SUM(constant_value_2024) AS import_usd
    FROM ct_raw
    WHERE yr >= {START_YR} AND flow_desc = 'Import'
      AND partner_iso3c IS NOT NULL AND partner_iso3c NOT IN {WORLD_CODES}
      AND (pink_sheet = 1 OR category IN ('Food', 'Energy'))
    GROUP BY {g}, partner_iso3c
    ORDER BY 1, 2, {if (by_month) '3, 4' else '3'}")
}
write_bronze_sql(con, "comtrade_bilateral_imports",         bilateral_sql(FALSE))
write_bronze_sql(con, "comtrade_bilateral_imports_monthly", bilateral_sql(TRUE))

# -- E. Manufactured goods (D-032), annual -------------------------------------

message("--- Comtrade bronze: manufactured goods ---")

write_bronze_sql(con, "comtrade_manufactured_trade", "
  WITH totals AS (
    SELECT iso3c, yr, flow_desc, manu_group,
      SUM(constant_value_2024) AS value_usd,
      SUM(primary_value)       AS value_usd_nominal,
      SUM(CASE WHEN mirrored THEN constant_value_2024 ELSE 0 END) / SUM(constant_value_2024) AS mirror_share,
      COUNT(DISTINCT mon)      AS n_months
    FROM ct_manu GROUP BY ALL
  ),
  by_partner AS (
    SELECT iso3c, yr, flow_desc, manu_group, partner_iso3c, SUM(constant_value_2024) AS v
    FROM ct_manu WHERE partner_iso3c IS NOT NULL AND partner_iso3c NOT IN ('WLD', '_X', 'W00')
    GROUP BY ALL
  ),
  conc AS (
    SELECT iso3c, yr, flow_desc, manu_group,
      COUNT(*)                          AS n_partners,
      ARG_MAX(partner_iso3c, v)         AS top_partner,
      MAX(v) / SUM(v)                   AS top_partner_share
    FROM by_partner GROUP BY ALL
  )
  SELECT t.iso3c, t.yr, t.flow_desc, t.manu_group,
         t.value_usd, t.value_usd_nominal, t.mirror_share, t.n_months,
         c.n_partners, c.top_partner, c.top_partner_share
  FROM totals t LEFT JOIN conc c USING (iso3c, yr, flow_desc, manu_group)
  ORDER BY t.iso3c, t.yr, t.flow_desc, t.manu_group")

# -- F. Trailing 12-month tables, one country at a time --------------------------
# A row's value counts in the 12 months t = mi .. mi + 11. Summing those copies
# by month t gives each partner's (or commodity's) trailing 12-month total,
# including months in which it did not trade. Supplier HHIs are computed for
# food and fertilizer imports only (D-042).

message("--- Comtrade bronze: trailing 12-month tables ---")

countries <- dbGetQuery(con, "SELECT DISTINCT iso3c FROM last_month ORDER BY 1")$iso3c
start_mi  <- START_YR * 12L

partner_12m <- function(iso) {
  part_glob <- paste0(parquet_root, "/iso3c=", iso, "/**/*.parquet")
  dbGetQuery(con, glue("
    WITH rows AS (
      SELECT p.yr * 12 + p.mon - 1 AS mi, m.category AS grp, p.partner_iso3c, p.constant_value_2024 AS v
      FROM read_parquet('{part_glob}', hive_partitioning = TRUE, union_by_name = TRUE) p
      JOIN cmd_meta_tmp m ON p.cmd_code = m.cmd_code AND m.broad_heading = 0 AND m.manufactured = 0
      WHERE p.yr >= {START_YR - 1} AND p.constant_value_2024 > 0 AND p.flow_desc = 'Import'
        AND m.category IN ('Food', 'Fertilizers')
        AND p.partner_iso3c IS NOT NULL AND p.partner_iso3c NOT IN {WORLD_CODES}
    ),
    pm AS (SELECT mi, grp, partner_iso3c, SUM(v) AS v FROM rows GROUP BY ALL),
    ex AS (SELECT pm.mi + r.k AS t, grp, partner_iso3c, v
           FROM pm CROSS JOIN (SELECT range AS k FROM range(12)) r),
    p12 AS (SELECT t, grp, partner_iso3c, SUM(v) AS v FROM ex GROUP BY ALL),
    agg AS (
      SELECT t, grp,
             SUM(v) AS total, COUNT(*) AS n_partners, SUM(v * v) AS sq,
             ARG_MAX(partner_iso3c, v) AS top_partner, MAX(v) AS top_v
      FROM p12 GROUP BY ALL
    )
    SELECT '{iso}' AS iso3c, a.t AS mi, 'Import' AS flow_desc, a.grp,
           a.total AS value_usd_12m, a.n_partners, a.sq / (a.total * a.total) AS partner_hhi,
           a.top_partner, a.top_v / a.total AS top_partner_share
    FROM agg a JOIN last_month l ON l.iso3c = '{iso}' AND l.flow_desc = 'Import'
    WHERE a.t >= {start_mi} AND a.t <= l.last_mi"))
}

commodity_12m <- function(iso) {
  dbGetQuery(con, glue("
    WITH c AS (
      SELECT mi, flow_desc, commodity_name, category, subcategory, SUM(value_usd) AS v
      FROM bronze.comtrade_code_monthly
      WHERE iso3c = '{iso}' AND yr >= {START_YR - 1}
      GROUP BY ALL
    ),
    ex AS (SELECT c.mi + r.k AS t, c.mi AS src_mi, flow_desc, commodity_name, category, subcategory, v
           FROM c CROSS JOIN (SELECT range AS k FROM range(12)) r),
    c12 AS (
      SELECT t, flow_desc, commodity_name, ANY_VALUE(category) AS category,
             ANY_VALUE(subcategory) AS subcategory,
             SUM(v) AS v12,
             SUM(CASE WHEN src_mi = t THEN v ELSE 0 END) AS v_month
      FROM ex GROUP BY t, flow_desc, commodity_name
    )
    SELECT '{iso}' AS iso3c, c12.* FROM c12
    JOIN last_month l ON l.iso3c = '{iso}' AND l.flow_desc = c12.flow_desc
    WHERE c12.t >= {start_mi} AND c12.t <= l.last_mi"))
}

pc_list <- list(); c12_list <- list()
for (i in seq_along(countries)) {
  iso <- countries[i]
  if (dir.exists(file.path(COMTRADE_PARQUET, paste0("iso3c=", iso))))
    pc_list[[iso]] <- partner_12m(iso)
  c12_list[[iso]] <- commodity_12m(iso)
  if (i %% 25 == 0) message(sprintf("  %d / %d countries", i, length(countries)))
}
dbWriteTable(con, "partner_12m_tmp", bind_rows(pc_list), overwrite = TRUE, temporary = TRUE)
dbWriteTable(con, "commodity_12m_tmp", bind_rows(c12_list), overwrite = TRUE, temporary = TRUE)
rm(pc_list, c12_list)

# Months with data in each window, per country and flow
dbExecute(con, glue("
  CREATE OR REPLACE TEMP TABLE window_months AS
  SELECT l.iso3c, l.flow_desc, g.t AS mi,
         (SELECT COUNT(*) FROM data_months d
          WHERE d.iso3c = l.iso3c AND d.flow_desc = l.flow_desc
            AND d.mi BETWEEN g.t - 11 AND g.t) AS n_months_12m
  FROM last_month l
  CROSS JOIN (SELECT range AS t FROM range({start_mi}, (SELECT MAX(last_mi) + 1 FROM last_month))) g
  WHERE g.t <= l.last_mi
"))

write_bronze_sql(con, "comtrade_partner_concentration_monthly", "
  SELECT p.iso3c, CAST(FLOOR(p.mi / 12) AS INTEGER) AS yr, CAST(p.mi % 12 + 1 AS INTEGER) AS mon,
         p.flow_desc, p.grp, p.value_usd_12m, p.n_partners, p.partner_hhi,
         p.top_partner, p.top_partner_share, w.n_months_12m
  FROM partner_12m_tmp p
  LEFT JOIN window_months w USING (iso3c, flow_desc, mi)
  ORDER BY p.iso3c, p.mi, p.grp")

write_bronze_sql(con, "comtrade_top5_commodities_monthly", "
  WITH ranked AS (
    SELECT *, ROW_NUMBER() OVER (PARTITION BY iso3c, t, flow_desc
                                 ORDER BY v12 DESC, commodity_name) AS rank
    FROM commodity_12m_tmp WHERE v12 > 0
  )
  SELECT r.iso3c, CAST(FLOOR(r.t / 12) AS INTEGER) AS yr, CAST(r.t % 12 + 1 AS INTEGER) AS mon,
         r.flow_desc, r.rank, r.commodity_name, r.category, r.subcategory,
         r.v12 AS trade_value_usd_12m, r.v_month AS trade_value_usd, w.n_months_12m
  FROM ranked r LEFT JOIN window_months w ON w.iso3c = r.iso3c AND w.flow_desc = r.flow_desc AND w.mi = r.t
  WHERE r.rank <= 5
  ORDER BY r.iso3c, r.t, r.flow_desc, r.rank")

write_bronze_sql(con, "comtrade_manufactured_trade_monthly", glue("
  WITH m AS (
    SELECT iso3c, mi, flow_desc, manu_group,
      SUM(constant_value_2024) AS value_usd,
      SUM(primary_value)       AS value_usd_nominal,
      SUM(CASE WHEN mirrored THEN constant_value_2024 ELSE 0 END) / SUM(constant_value_2024) AS mirror_share,
      COUNT(DISTINCT CASE WHEN partner_iso3c NOT IN {WORLD_CODES} THEN partner_iso3c END) AS n_partners
    FROM ct_manu GROUP BY ALL
  )
  SELECT m.iso3c, CAST(FLOOR(m.mi / 12) AS INTEGER) AS yr, CAST(m.mi % 12 + 1 AS INTEGER) AS mon,
         m.flow_desc, m.manu_group, m.value_usd, m.value_usd_nominal, m.mirror_share, m.n_partners
  FROM m
  ORDER BY m.iso3c, m.mi, m.flow_desc, m.manu_group"))

# -- Cleanup -------------------------------------------------------------------

drop_tables(con, "bronze", c("comtrade_d4_bilateral",                         # renamed comtrade_bilateral_imports
                             "comtrade_cereal_hhi", "comtrade_cereal_hhi_monthly", # HHIs limited (D-042)
                             "comtrade_export_hhi", "comtrade_export_hhi_monthly"))
for (v in c("ct_raw", "ct_manu", "uv_food_in")) dbExecute(con, sprintf("DROP VIEW IF EXISTS %s", v))
for (t in c("cmd_meta_tmp", "country_spine_tmp", "last_month", "data_months", "window_months",
            "food_uv_tmp", "partner_12m_tmp", "commodity_12m_tmp"))
  dbExecute(con, sprintf("DROP TABLE IF EXISTS %s", t))

message("--- Comtrade bronze ingest complete ---")
