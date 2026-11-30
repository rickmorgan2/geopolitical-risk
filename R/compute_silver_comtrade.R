# compute_silver_comtrade.R
#
# Silver-layer trade indicators, built from bronze tables only (no parquet):
#   bronze.comtrade_code_monthly                 values, kilograms, by code and month
#   bronze.comtrade_partner_concentration_monthly  trailing 12-month supplier HHIs
#                                                   (food and fertilizer imports)
#   bronze.comtrade_mirror_share, bronze.price_lookup, bronze.cmd_meta
#
# -- Commodity groups ------------------------------------------------------------
#   pink_sheet   World Bank Pink Sheet commodities
#   food         Food category
#   energy       Energy category
#   cereal       Cereals subcategory (a subset of food)
#   fertilizer   Fertilizers category
#
# -- Output tables -------------------------------------------------------------
#   silver.comtrade_export_groups_monthly   country-month-group, exports
#   silver.comtrade_import_groups_monthly   country-month-group, imports
#   silver.comtrade_export_groups_ts        country-year-group (annual)
#   silver.comtrade_import_groups_ts        country-year-group (annual)
#   silver.comtrade_unit_value_index_monthly  country-month-flow-subcategory
#   silver.comtrade_anomalies_monthly       country-month-flow-group
#
# -- Seasonality ---------------------------------------------------------------
#   Volatility, VaR and shock metrics use year-over-year changes of 12-month
#   rolling sums, so each observation compares the same trailing window a year
#   apart and needs no seasonal adjustment:
#     r12[t] = sum of value_usd in months t-11 .. t
#     yoy[t] = (r12[t] / r12[t-12] - 1) * 100
#   The cv_unweighted and cv_weighted columns are rolling SDs of yoy
#   (percentage points), not SD / mean.
#
# -- Group columns -------------------------------------------------------------
#   value_usd              group trade value (monthly; annual = sum of months)
#   value_share            group share of the country's tracked trade
#   mirror_share           share of the country-month-flow value from partner reports
#   cv_unweighted          rolling SD of group-total YoY % changes
#   cv_weighted            value-weighted SD of per-commodity YoY % changes
#   cv_basket_wtd          Morgan-Reinhardt basket price volatility: SD of monthly
#                          log price changes over the 12 months t-13 .. t-1,
#                          weighted by lagged 24-month value shares, over the
#                          commodities that have a price (no 3-month smoothing)
#   cv_basket_coverage     share of the basket weight that has a price
#   cv_basket_wb_share     share of the basket weight priced from bronze.price_lookup
#                          (the rest from the country's own unit values)
#   n_active_commodities   commodities with a positive 12-month share
#   top_commodity_share    largest commodity's 12-month share (0-1)
#   top3_commodity_share   top three combined (0-1)
#   var_05, var_10, cvar_05, max_drawdown, current_drawdown, neg_return_freq
#   [import] supplier_hhi, supplier_hhi_delta3, n_suppliers, top_supplier_share
#            Trailing 12-month supplier HHI (0-1); _delta3 = change over 3
#            months. Food and fertilizer only: HHIs are limited to those and to
#            each country's top-ten products (D-042); NA for the other groups.
#   uv_index, uv_index_yoy_pct, uv_index_vol_12m, uv_index_coverage
#            The group's unit-value index (R/unit_value_index.R)
#   [monthly] shock: YoY below the trailing 24-month mean minus 2 SD
#   [annual]  shock_months_yr, shock_flag, trend_slope, trend_pct,
#             mirror_share_annual, months_in_year, snapshot_month
#   Annual rows take rolling metrics at the year's last month with data
#   (snapshot_month: 12 for complete years) and sum value_usd over its months.
#
# -- Anomalies (comtrade_anomalies_monthly) --------------------------------------
#   value_anomaly_z     group value vs the same calendar month in earlier years
#                       (mean / SD, at least BASELINE_MIN_N earlier years),
#                       winsorized at +/- Z_CAP. It measures value, not volume.
#   value_anomaly_z_r   the same with median / MAD, not winsorized
#   price_index         chained index of world prices (bronze.price_lookup) for
#                       the country's basket: each code's monthly log price
#                       change, weighted by its trade value over the 12 months
#                       before; 2015 average = 100; unit-free
#   price_anomaly_z, price_anomaly_z_r   the index level vs the same calendar
#                       month in earlier years, as above
#   The baselines grow from BURN_IN_START_YR, so a trend shifts the z-scores.
#
# Expects: `con` and config.R values; bronze Comtrade tables from ingest_comtrade.R

library(DBI)
library(dplyr)
library(tidyr)
library(purrr)
library(zoo)
library(glue)

if (!exists("con")) stop("No DB connection. Run via run_pipeline.R")
source("R/unit_value_index.R")

if (!exists("START_YR"))         START_YR         <- 2015L
if (!exists("TS_START_YR"))      TS_START_YR      <- START_YR
if (!exists("BURN_IN_START_YR")) BURN_IN_START_YR <- START_YR - 2L
if (!exists("CMD_MIN_USD"))      CMD_MIN_USD      <- 1e5
if (!exists("YOY_CAP"))          YOY_CAP          <- 500

ROLL_SUM_WINDOW <- 12L    # trailing months for rolling sum (r12)
WEIGHT_WINDOW   <- 24L    # lagged weight lookback for value share weights
MR_VOL_WIN      <- 12L    # M&R: SD window (t-13 to t-1, lagged 1 month)
YOY_WINDOW      <- 24L    # YoY observations for vol/VaR/shock statistics
VAR_WINDOW      <- 12L    # months for drawdown window (on r12 levels)
TREND_YEARS     <- 5L     # years: OLS slope
SHOCK_MIN_USD   <- 1e6    # min r12 (USD) before a month can be flagged as shock
BASELINE_MIN_N  <- 3L     # min prior same-month obs required for anomaly z-score
Z_CAP           <- 5      # mean/SD z-scores winsorized at +/- this value
MIN_VALUE_SHARE <- 0.001  # group value_share floor; concentration metrics nulled below this

# supplier: the group in bronze.comtrade_partner_concentration_monthly that holds
# its import supplier HHI (food and fertilizer only, D-042)
GROUPS <- list(
  pink_sheet = list(r = \(d) filter(d, pink_sheet == 1),
                    sql = "pink_sheet = 1", supplier = NA_character_),
  food       = list(r = \(d) filter(d, category == "Food"),
                    sql = "category = 'Food'", supplier = "Food"),
  energy     = list(r = \(d) filter(d, category == "Energy"),
                    sql = "category = 'Energy'", supplier = NA_character_),
  cereal     = list(r = \(d) filter(d, category == "Food", subcategory == "Cereals"),
                    sql = "category = 'Food' AND subcategory = 'Cereals'", supplier = NA_character_),
  fertilizer = list(r = \(d) filter(d, category == "Fertilizers"),
                    sql = "category = 'Fertilizers'", supplier = "Fertilizers")
)

# -- Helpers -------------------------------------------------------------------

# Lagged same-month robust z-score (median / normalized MAD).
# NA when fewer than min_n prior observations exist or MAD == 0.
add_robust_z <- function(df, value_col, out_col, keys, min_n = BASELINE_MIN_N) {
  df |>
    arrange(across(all_of(keys)), month, year) |>
    group_by(across(all_of(c(keys, "month")))) |>
    mutate(!!out_col := map_dbl(seq_along(.data[[value_col]]), \(i) {
      hist <- .data[[value_col]][seq_len(i - 1)]
      hist <- hist[!is.na(hist)]
      if (length(hist) < min_n) return(NA_real_)
      s <- mad(hist, constant = 1.4826)
      if (s == 0) return(NA_real_)
      (.data[[value_col]][i] - median(hist)) / s
    })) |>
    ungroup()
}

# Rolling SD of YoY changes; NA when fewer than `window` observations.
roll_vol_yoy <- function(yoy, window = YOY_WINDOW) {
  rollapply(yoy, width = window, FUN = function(v) sd(v, na.rm = TRUE),
            fill = NA, align = "right", partial = FALSE)
}

# Rolling empirical quantile of YoY changes (VaR)
roll_var_yoy <- function(yoy, window = YOY_WINDOW, prob) {
  rollapply(yoy, width = window, FUN = function(v) quantile(v, probs = prob, na.rm = TRUE),
            fill = NA, align = "right", partial = 8)
}

# Rolling CVaR: mean of YoY obs at or below the VaR threshold
roll_cvar_yoy <- function(yoy, window = YOY_WINDOW, prob) {
  rollapply(yoy, width = window,
            FUN = function(v) {
              thr <- quantile(v, probs = prob, na.rm = TRUE)
              mean(v[v <= thr], na.rm = TRUE)
            },
            fill = NA, align = "right", partial = 8)
}

# Shock: yoy[i] < mean(prior window) - 2 SD; never when r12 < SHOCK_MIN_USD
roll_shock_yoy <- function(r12, yoy, window = YOY_WINDOW, min_mean = SHOCK_MIN_USD) {
  n   <- length(yoy)
  out <- rep(FALSE, n)
  if (n <= window) return(out)
  for (i in (window + 1L):n) {
    if (is.na(r12[i]) || r12[i] < min_mean || is.na(yoy[i])) next
    base <- yoy[(i - window):(i - 1L)]
    bm   <- mean(base, na.rm = TRUE)
    bs   <- sd(base,   na.rm = TRUE)
    if (!is.na(bs) && bs > 0) out[i] <- yoy[i] < bm - 2 * bs
  }
  out
}

# -- Core computation --------------------------------------------------------------

# One flow and group: complete country-commodity-month grid from
# BURN_IN_START_YR to each country's last month with data (commodity gaps inside
# that span are zero trade: every country-month has data through mirroring),
# then the rolling metrics on YoY changes of 12-month sums.
compute_group_monthly <- function(monthly_grp, last_mi, wb_pv) {
  active <- monthly_grp |>
    filter(value_usd >= CMD_MIN_USD) |>
    distinct(country_code, commodity_name)
  if (nrow(active) == 0) return(tibble())

  months <- tibble(mi = seq(BURN_IN_START_YR * 12L, max(last_mi$last_mi))) |>
    mutate(year = mi %/% 12L, month = mi %% 12L + 1L)

  complete <- active |>
    inner_join(last_mi, by = "country_code") |>
    cross_join(months) |>
    filter(mi <= last_mi) |>
    select(-last_mi) |>
    left_join(monthly_grp, by = c("country_code", "commodity_name", "year", "month")) |>
    mutate(value_usd = replace_na(value_usd, 0)) |>
    arrange(country_code, commodity_name, mi)

  totals <- complete |>
    group_by(country_code, year, month, mi) |>
    summarise(total_usd = sum(value_usd), .groups = "drop") |>
    arrange(country_code, mi)

  r12_cmd <- complete |>
    group_by(country_code, commodity_name) |>
    mutate(r12_cmd = rollsum(value_usd, k = ROLL_SUM_WINDOW, fill = NA, align = "right")) |>
    ungroup()

  r12_totals <- totals |>
    group_by(country_code) |>
    mutate(
      r12     = rollsum(total_usd, k = ROLL_SUM_WINDOW, fill = NA, align = "right"),
      # a near-zero base gives huge finite YoY values: require CMD_MIN_USD
      yoy_pct = if_else(lag(r12, ROLL_SUM_WINDOW) >= CMD_MIN_USD,
                        (r12 / lag(r12, ROLL_SUM_WINDOW) - 1) * 100, NA_real_),
      yoy_pct = pmax(-YOY_CAP, pmin(YOY_CAP, yoy_pct))
    ) |>
    ungroup()

  vol_unw <- r12_totals |>
    group_by(country_code) |>
    mutate(cv_unweighted = roll_vol_yoy(yoy_pct)) |>
    ungroup()

  # Weights: 24-month trade value, lagged one month (no look-ahead)
  cv_wtd <- r12_cmd |>
    group_by(country_code, commodity_name) |>
    mutate(
      yoy_cmd  = if_else(lag(r12_cmd, ROLL_SUM_WINDOW) >= CMD_MIN_USD,
                         (r12_cmd / lag(r12_cmd, ROLL_SUM_WINDOW) - 1) * 100, NA_real_),
      yoy_cmd  = pmax(-YOY_CAP, pmin(YOY_CAP, yoy_cmd)),
      cmd_vol  = roll_vol_yoy(yoy_cmd),
      hist_sum = lag(rollsum(value_usd, k = WEIGHT_WINDOW, fill = NA, align = "right"), 1)
    ) |>
    ungroup() |>
    group_by(country_code, year, month) |>
    mutate(total_hist = sum(hist_sum, na.rm = TRUE),
           weight     = if_else(total_hist > 0, replace_na(hist_sum, 0) / total_hist, 0)) |>
    summarise(cv_weighted = sum(weight * if_else(is.finite(cmd_vol), cmd_vol, 0), na.rm = TRUE),
              .groups = "drop") |>
    mutate(cv_weighted = if_else(cv_weighted == 0, NA_real_, cv_weighted))

  # Morgan-Reinhardt basket price volatility. World prices (bronze.price_lookup)
  # first; the country's own unit value ($/kg) otherwise. Weights are rescaled
  # over the commodities that have a price volatility.
  cv_basket <- r12_cmd |>
    left_join(wb_pv, by = c("commodity_name", "year", "month")) |>
    mutate(unit_price_ct = if_else(!is.na(kg) & kg > 0 & !is.na(value_kg) & value_kg > 0,
                                   value_kg / kg, NA_real_)) |>
    group_by(country_code, commodity_name) |>
    mutate(
      ln_price_ct  = log(unit_price_ct),
      dlnp_ct      = pmax(-3, pmin(3, ln_price_ct - lag(ln_price_ct, 1L))),
      price_vol_ct = lag(rollapply(dlnp_ct, width = MR_VOL_WIN, FUN = function(v) sd(v, na.rm = TRUE),
                                   fill = NA, align = "right", partial = FALSE), 1L),
      price_vol    = coalesce(price_vol_wb, price_vol_ct),
      hist_sum     = lag(rollsum(value_usd, k = WEIGHT_WINDOW, fill = NA, align = "right"), 1)
    ) |>
    ungroup() |>
    group_by(country_code, year, month) |>
    mutate(total_hist = sum(hist_sum, na.rm = TRUE),
           weight     = if_else(total_hist > 0, replace_na(hist_sum, 0) / total_hist, 0),
           priced     = is.finite(price_vol)) |>
    summarise(
      cv_basket_coverage = sum(weight[priced]),
      cv_basket_wtd      = if_else(cv_basket_coverage > 0,
                                   sum(weight[priced] * price_vol[priced]) / cv_basket_coverage,
                                   NA_real_),
      cv_basket_wb_share = sum(weight[!is.na(price_vol_wb) & is.finite(price_vol_wb)]),
      .groups = "drop"
    ) |>
    mutate(cv_basket_coverage = if_else(is.na(cv_basket_wtd), NA_real_, cv_basket_coverage),
           cv_basket_wb_share = if_else(is.na(cv_basket_wtd), NA_real_, cv_basket_wb_share))

  # Commodity shares of the group's 12-month value (0-1); no HHI (D-042)
  cmd_hhi <- r12_cmd |>
    group_by(country_code, year, month) |>
    mutate(rolling_total = sum(r12_cmd, na.rm = TRUE),
           cmd_share     = if_else(rolling_total > 0, replace_na(r12_cmd, 0) / rolling_total, 0)) |>
    arrange(desc(cmd_share), .by_group = TRUE) |>
    summarise(
      n_active_commodities = as.integer(sum(cmd_share > 0)),
      top_commodity_share  = if_else(first(rolling_total) > 0, first(cmd_share), NA_real_),
      top3_commodity_share = if_else(first(rolling_total) > 0, sum(head(cmd_share, 3)), NA_real_),
      .groups = "drop"
    )

  risk <- vol_unw |>
    group_by(country_code) |>
    mutate(
      var_05           = roll_var_yoy(yoy_pct, prob = 0.05),
      var_10           = roll_var_yoy(yoy_pct, prob = 0.10),
      cvar_05          = roll_cvar_yoy(yoy_pct, prob = 0.05),
      rolling_peak     = rollmax(r12, k = VAR_WINDOW, fill = NA, align = "right"),
      current_drawdown = (r12 / rolling_peak - 1) * 100,
      max_drawdown     = rollapply(current_drawdown, width = VAR_WINDOW,
                                   FUN = function(x) if (all(is.na(x))) NA_real_ else min(x, na.rm = TRUE),
                                   fill = NA, align = "right", partial = 6),
      neg_return_freq  = rollapply(yoy_pct, width = YOY_WINDOW,
                                   FUN = function(x) mean(x < 0, na.rm = TRUE) * 100,
                                   fill = NA, align = "right", partial = 6),
      shock            = roll_shock_yoy(r12, yoy_pct)
    ) |>
    ungroup()

  vol_unw |>
    select(country_code, year, month, value_usd = total_usd, cv_unweighted) |>
    left_join(cv_wtd,    by = c("country_code", "year", "month")) |>
    left_join(cv_basket, by = c("country_code", "year", "month")) |>
    left_join(cmd_hhi,   by = c("country_code", "year", "month")) |>
    left_join(risk |> select(country_code, year, month, var_05, var_10, cvar_05,
                             max_drawdown, current_drawdown, neg_return_freq, shock),
              by = c("country_code", "year", "month"))
}

# Annual: value = sum of months; rolling metrics at the year's last month
monthly_to_annual <- function(monthly, snapshot_cols) {
  monthly |>
    group_by(country_code, year) |>
    arrange(month, .by_group = TRUE) |>
    summarise(
      value_usd      = sum(value_usd, na.rm = TRUE),
      months_in_year = n(),
      snapshot_month = last(month),
      across(any_of(snapshot_cols), last),
      .groups = "drop"
    ) |>
    filter(value_usd > 0)
}

# OLS slope of annual value over a trailing TREND_YEARS window (>= 3 years)
add_ols_trend <- function(annual) {
  fit <- function(x, y) {
    b <- coef(lm(y ~ x))[["x"]]
    c(slope = b, pct = b / abs(mean(y)) * 100)
  }
  annual |>
    arrange(country_code, year) |>
    group_by(country_code) |>
    mutate(
      trend = map(row_number(), \(i) {
        keep <- year >= year[i] - TREND_YEARS + 1L & year <= year[i] & !is.na(value_usd)
        if (sum(keep) < 3) c(slope = NA_real_, pct = NA_real_) else fit(year[keep], value_usd[keep])
      }),
      trend_slope = map_dbl(trend, "slope"),
      trend_pct   = map_dbl(trend, "pct")
    ) |>
    select(-trend) |>
    ungroup()
}

null_below_share <- function(df, cols) {
  df |> mutate(across(any_of(cols), \(x) if_else(value_share < MIN_VALUE_SHARE, NA_real_, as.double(x))))
}

# -- Inputs from bronze ------------------------------------------------------------

message("--- Comtrade silver: reading bronze ---")

monthly_all <- dbGetQuery(con, "
  SELECT iso3c AS country_code, yr AS year, mon AS month, flow_desc,
         commodity_name, category, subcategory, MAX(pink_sheet) AS pink_sheet,
         SUM(value_usd) AS value_usd, SUM(kg) AS kg, SUM(value_kg) AS value_kg
  FROM bronze.comtrade_code_monthly
  GROUP BY ALL
") |> as_tibble()
message(sprintf("  %s country-commodity-month records | %d countries",
                format(nrow(monthly_all), big.mark = ","), n_distinct(monthly_all$country_code)))

last_mi_all <- dbGetQuery(con, "
  SELECT iso3c AS country_code, flow_desc, MAX(mi) AS last_mi
  FROM bronze.comtrade_code_monthly GROUP BY ALL") |> as_tibble()

grand_monthly <- monthly_all |>
  group_by(country_code, year, month, flow_desc) |>
  summarise(grand_usd = sum(value_usd), .groups = "drop")
grand_annual <- grand_monthly |>
  group_by(country_code, year, flow_desc) |>
  summarise(grand_usd = sum(grand_usd), .groups = "drop")

mirror <- dbGetQuery(con, "
  SELECT country_code, year, month, flow_desc, mirror_share FROM bronze.comtrade_mirror_share
") |> as_tibble()

# World price volatility per commodity-month (Morgan-Reinhardt): SD of monthly
# log price changes over t-13 .. t-1
wb_price_vol <- dbGetQuery(con, "
  SELECT m.commodity_name, p.yr AS year, p.mon AS month, AVG(p.price_wb) AS price_wb
  FROM bronze.price_lookup p JOIN bronze.cmd_meta m USING (cmd_code)
  WHERE p.price_wb > 0
  GROUP BY ALL
") |>
  as_tibble() |>
  arrange(commodity_name, year, month) |>
  group_by(commodity_name) |>
  mutate(dlnp = pmax(-3, pmin(3, log(price_wb) - lag(log(price_wb)))),
         price_vol_wb = lag(rollapply(dlnp, width = MR_VOL_WIN, FUN = function(v) sd(v, na.rm = TRUE),
                                      fill = NA, align = "right", partial = FALSE), 1L)) |>
  ungroup() |>
  filter(!is.na(price_vol_wb)) |>
  select(commodity_name, year, month, price_vol_wb)

partner_conc <- dbGetQuery(con, "
  SELECT iso3c AS country_code, yr AS year, mon AS month, yr * 12 + mon - 1 AS mi,
         grp, partner_hhi, n_partners, top_partner_share
  FROM bronze.comtrade_partner_concentration_monthly
  WHERE flow_desc = 'Import'
") |> as_tibble()

# -- Group unit-value indexes --------------------------------------------------------

message("--- Comtrade silver: unit-value indexes ---")

dbExecute(con, paste(
  "CREATE OR REPLACE TEMP VIEW uv_group_in AS",
  paste(sprintf(
    "SELECT iso3c, flow_desc, '%s' AS commodity_group, cmd_code, mi, value_usd, value_kg, kg
     FROM bronze.comtrade_code_monthly WHERE %s", names(GROUPS), map_chr(GROUPS, "sql")),
    collapse = " UNION ALL ")))
uv_group <- compute_uv_index(con, "uv_group_in", c("iso3c", "flow_desc", "commodity_group")) |>
  transmute(country_code = iso3c, year, month, flow_desc, commodity_group,
            uv_index, uv_index_yoy_pct = uv_yoy_pct, uv_index_vol_12m = uv_vol_12m,
            uv_index_coverage = value_coverage)

dbExecute(con, "
  CREATE OR REPLACE TEMP VIEW uv_sub_in AS
  SELECT iso3c, flow_desc, category, subcategory, cmd_code, mi, value_usd, value_kg, kg
  FROM bronze.comtrade_code_monthly")
uv_sub <- compute_uv_index(con, "uv_sub_in", c("iso3c", "flow_desc", "category", "subcategory"))
# Keep baskets that hold kilogram-priced codes at all
uv_sub <- uv_sub |>
  group_by(iso3c, flow_desc, category, subcategory) |>
  filter(any(n_codes_priced > 0)) |>
  ungroup() |>
  filter(year >= TS_START_YR) |>
  transmute(country_code = iso3c, year, month, flow_desc, category, subcategory,
            uv_index, uv_dln, uv_yoy_pct, uv_vol_12m, n_codes_priced, value_coverage)
write_silver(uv_sub, "comtrade_unit_value_index_monthly", con)

# -- Group tables, both flows ---------------------------------------------------------

snapshot_cols <- c("cv_unweighted", "cv_weighted", "cv_basket_wtd", "cv_basket_coverage",
                   "cv_basket_wb_share", "n_active_commodities",
                   "top_commodity_share", "top3_commodity_share", "var_05", "var_10", "cvar_05",
                   "max_drawdown", "current_drawdown", "neg_return_freq",
                   "partner_hhi", "partner_hhi_delta3", "n_partners", "top_partner_share",
                   "uv_index", "uv_index_yoy_pct", "uv_index_vol_12m", "uv_index_coverage")
conc_cols <- c("n_active_commodities", "top_commodity_share", "top3_commodity_share",
               "partner_hhi", "partner_hhi_delta3", "n_partners", "top_partner_share")

build_flow <- function(flow) {
  message(sprintf("--- Comtrade silver: %s groups ---", tolower(flow)))
  flow_rows <- monthly_all |> filter(flow_desc == flow)
  last_mi   <- last_mi_all |> filter(flow_desc == flow) |> select(country_code, last_mi)
  mirror_f  <- mirror |> filter(flow_desc == flow) |> select(-flow_desc)
  grand_m   <- grand_monthly |> filter(flow_desc == flow) |> select(-flow_desc)
  grand_a   <- grand_annual |> filter(flow_desc == flow) |> select(-flow_desc)

  out_m <- list(); out_a <- list()
  for (grp in names(GROUPS)) {
    g <- GROUPS[[grp]]
    message(sprintf("  [%s]", grp))
    monthly <- compute_group_monthly(
      g$r(flow_rows) |> select(country_code, year, month, commodity_name, value_usd, kg, value_kg),
      last_mi, wb_price_vol)
    if (nrow(monthly) == 0) next

    # Supplier HHI: imports of food and fertilizer only (empty for the rest)
    if (flow == "Import") {
      pc <- partner_conc |>
        filter(grp == coalesce(g$supplier, "<none>")) |>
        arrange(country_code, mi)
      pc <- pc |>
        left_join(pc |> transmute(country_code, mi = mi + 3L, hhi_3 = partner_hhi),
                  by = c("country_code", "mi")) |>
        transmute(country_code, year, month, partner_hhi, partner_hhi_delta3 = partner_hhi - hhi_3,
                  n_partners, top_partner_share)
      monthly <- monthly |> left_join(pc, by = c("country_code", "year", "month"))
    }
    uv <- uv_group |> filter(flow_desc == flow, commodity_group == grp) |>
      select(-flow_desc, -commodity_group)

    monthly <- monthly |>
      left_join(uv,       by = c("country_code", "year", "month")) |>
      left_join(mirror_f, by = c("country_code", "year", "month")) |>
      left_join(grand_m,  by = c("country_code", "year", "month")) |>
      mutate(value_share = value_usd / grand_usd, commodity_group = grp) |>
      null_below_share(conc_cols) |>
      select(-grand_usd)

    annual <- monthly_to_annual(monthly, snapshot_cols) |>
      add_ols_trend() |>
      left_join(monthly |> group_by(country_code, year) |>
                  summarise(shock_months_yr = as.integer(sum(shock, na.rm = TRUE)),
                            shock_flag      = as.integer(any(shock, na.rm = TRUE)),
                            mirror_share_annual = mean(mirror_share, na.rm = TRUE),
                            .groups = "drop"),
                by = c("country_code", "year")) |>
      left_join(grand_a, by = c("country_code", "year")) |>
      mutate(value_share = value_usd / grand_usd, commodity_group = grp) |>
      null_below_share(conc_cols) |>
      select(-grand_usd)

    out_m[[grp]] <- monthly
    out_a[[grp]] <- annual
  }

  ren <- c(supplier_hhi = "partner_hhi", supplier_hhi_delta3 = "partner_hhi_delta3",
           n_suppliers = "n_partners", top_supplier_share = "top_partner_share")
  supplier_cols <- if (flow == "Import")
    c("partner_hhi", "partner_hhi_delta3", "n_partners", "top_partner_share") else character()
  cols_m <- c("country_code", "year", "month", "commodity_group", "value_usd", "value_share",
              "mirror_share", "cv_unweighted", "cv_weighted", "cv_basket_wtd", "cv_basket_coverage",
              "cv_basket_wb_share", "n_active_commodities", "top_commodity_share",
              "top3_commodity_share", "var_05", "var_10", "cvar_05", "max_drawdown",
              "current_drawdown", "neg_return_freq", supplier_cols, "uv_index", "uv_index_yoy_pct",
              "uv_index_vol_12m", "uv_index_coverage", "shock")
  cols_a <- c(setdiff(cols_m, c("month", "mirror_share", "shock")),
              "mirror_share_annual", "months_in_year", "snapshot_month",
              "trend_slope", "trend_pct", "shock_months_yr", "shock_flag")
  list(
    monthly = bind_rows(out_m) |> filter(year >= TS_START_YR) |> select(all_of(cols_m)) |>
      rename(any_of(ren)) |> arrange(country_code, commodity_group, year, month),
    annual  = bind_rows(out_a) |> filter(year >= TS_START_YR) |> select(all_of(cols_a)) |>
      rename(any_of(ren)) |> arrange(country_code, commodity_group, year)
  )
}

exp_tables <- build_flow("Export")
write_silver(exp_tables$monthly, "comtrade_export_groups_monthly", con)
write_silver(exp_tables$annual,  "comtrade_export_groups_ts",      con)

imp_tables <- build_flow("Import")
write_silver(imp_tables$monthly, "comtrade_import_groups_monthly", con)
write_silver(imp_tables$annual,  "comtrade_import_groups_ts",      con)

# -- Anomalies: value and world-price basket, every group and flow ---------------

message("--- Comtrade silver: anomalies ---")

# Group trade by code and month
dbExecute(con, paste(
  "CREATE OR REPLACE TEMP TABLE anom_trade AS",
  paste(sprintf(
    "SELECT iso3c, flow_desc, '%s' AS commodity_group, cmd_code, mi, value_usd
     FROM bronze.comtrade_code_monthly WHERE %s", names(GROUPS), map_chr(GROUPS, "sql")),
    collapse = " UNION ALL ")))

# World-price basket input: a code stays in the basket in the month it trades
# and the 12 after (weights look back 12 months), in months it has a world
# price, up to the country-flow's last month with data
dbExecute(con, "
  CREATE OR REPLACE TEMP TABLE anom_price_in AS
  WITH last_m AS (
    SELECT iso3c, flow_desc, MAX(mi) AS last_mi FROM bronze.comtrade_code_monthly GROUP BY ALL
  ),
  ex AS (
    SELECT DISTINCT a.iso3c, a.flow_desc, a.commodity_group, a.cmd_code, a.mi + r.k AS mi
    FROM anom_trade a
    CROSS JOIN (SELECT range AS k FROM range(13)) r
    JOIN last_m l ON l.iso3c = a.iso3c AND l.flow_desc = a.flow_desc
    WHERE a.mi + r.k <= l.last_mi
  ),
  px AS (
    SELECT cmd_code, yr * 12 + mon - 1 AS mi, AVG(price_wb) AS price
    FROM bronze.price_lookup WHERE price_wb > 0 GROUP BY ALL
  ),
  tr AS (
    SELECT iso3c, flow_desc, commodity_group, cmd_code, mi, SUM(value_usd) AS value_usd
    FROM anom_trade GROUP BY ALL
  )
  SELECT e.iso3c, e.flow_desc, e.commodity_group, e.cmd_code, e.mi,
         COALESCE(t.value_usd, 0) AS value_usd, p.price AS value_kg, 1.0 AS kg
  FROM ex e
  JOIN px p ON p.cmd_code = e.cmd_code AND p.mi = e.mi
  LEFT JOIN tr t ON t.iso3c = e.iso3c AND t.flow_desc = e.flow_desc
                AND t.commodity_group = e.commodity_group AND t.cmd_code = e.cmd_code AND t.mi = e.mi
")
price_idx <- compute_uv_index(con, "anom_price_in", c("iso3c", "flow_desc", "commodity_group")) |>
  transmute(country_code = iso3c, year, month, flow_desc, commodity_group, price_index = uv_index)

z_sql <- function(value_sql, col) glue("
  WITH s AS (
    SELECT *,
      AVG(v)         OVER w AS m, STDDEV_SAMP(v) OVER w AS sd, COUNT(v) OVER w AS n_prior
    FROM ({value_sql})
    WINDOW w AS (PARTITION BY country_code, flow_desc, commodity_group, month
                 ORDER BY year ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING)
  )
  SELECT country_code, year, month, flow_desc, commodity_group, v AS {col},
         CASE WHEN n_prior >= {BASELINE_MIN_N} AND sd > 0
              THEN GREATEST(-{Z_CAP}, LEAST({Z_CAP}, (v - m) / sd)) END AS {col}_z
  FROM s")

value_z <- dbGetQuery(con, z_sql("
  SELECT iso3c AS country_code, CAST(FLOOR(mi / 12) AS INTEGER) AS year,
         CAST(mi % 12 + 1 AS INTEGER) AS month, flow_desc, commodity_group, SUM(value_usd) AS v
  FROM anom_trade GROUP BY ALL HAVING SUM(value_usd) > 0", "value")) |> as_tibble()

dbWriteTable(con, "price_idx_tmp", price_idx, overwrite = TRUE, temporary = TRUE)
price_z <- dbGetQuery(con, z_sql("
  SELECT country_code, year, month, flow_desc, commodity_group, price_index AS v FROM price_idx_tmp",
  "price_index")) |> as_tibble()

keys <- c("country_code", "flow_desc", "commodity_group")
anomalies <- value_z |>
  add_robust_z("value", "value_anomaly_z_r", keys) |>
  rename(value_usd = value, value_anomaly_z = value_z) |>
  full_join(price_z |>
              add_robust_z("price_index", "price_anomaly_z_r", keys) |>
              rename(price_anomaly_z = price_index_z),
            by = c(keys, "year", "month")) |>
  filter(year >= TS_START_YR) |>
  select(country_code, year, month, flow_desc, commodity_group, value_usd,
         value_anomaly_z, value_anomaly_z_r, price_index, price_anomaly_z, price_anomaly_z_r) |>
  arrange(country_code, flow_desc, commodity_group, year, month)
write_silver(anomalies, "comtrade_anomalies_monthly", con)

# -- Retired tables and cleanup ------------------------------------------------------

drop_tables(con, "silver", c("d2_import_hhi_monthly", "d2_import_hhi_annual",
                             "d3_export_fragility_monthly", "d3_export_fragility_annual",
                             "monthly_disruption_d2", "monthly_disruption_d3",
                             "bilateral_category_shares"))
dbExecute(con, "DROP VIEW IF EXISTS uv_group_in")
dbExecute(con, "DROP VIEW IF EXISTS uv_sub_in")
for (t in c("anom_trade", "anom_price_in", "price_idx_tmp")) dbExecute(con, sprintf("DROP TABLE IF EXISTS %s", t))

# -- Summary -------------------------------------------------------------------

message("--- Comtrade silver complete ---")
for (nm in c("comtrade_export_groups_monthly", "comtrade_import_groups_monthly",
             "comtrade_export_groups_ts", "comtrade_import_groups_ts",
             "comtrade_unit_value_index_monthly", "comtrade_anomalies_monthly")) {
  s <- dbGetQuery(con, sprintf(
    "SELECT COUNT(*) n, COUNT(DISTINCT country_code) c, MIN(year) y0, MAX(year) y1 FROM silver.%s", nm))
  message(sprintf("  %-38s %9s rows | %d countries | %d-%d", nm, format(s$n, big.mark = ","), s$c, s$y0, s$y1))
}
