# unit_value_index.R
# ------------------------------------------------------------------------------
# Unit-value index: how the price per kilogram of a basket of codes moves, with
# the basket's mix held to recent trade. Annual-overlap method (as in the IMF
# Export and Import Price Index Manual): monthly prices are compared with an
# earlier year's level and the index is linked once a year through annual
# levels, so month-to-month noise in Comtrade unit values does not accumulate.
# Used by ingest_comtrade.R (food price volatility) and
# compute_silver_comtrade.R. Sourced by those scripts and by the tests.
#
# For a basket b (a subcategory or a commodity group in one country and flow),
# code k, month t in year y:
#
#   uv[k,t]    = value[k,t] / kg[k,t], over the rows with a weight in kilograms
#                (net weight, or a quantity in kilograms; see ingest_comtrade.R)
#   G[k,y]     = k's annual level: the geometric mean of its monthly unit values
#                in y, leaving out months more than a factor exp(max_dln) from
#                the year's median; needs at least min_base_months months
#   s[k,y]     = the latest year before y with a G (usually y-1; an earlier year
#                bridges years without data). In the basket's first year, y itself.
#   r[k,t]     = ln(uv[k,t] / G[k, s]); dropped when |r| > max_dln
#                (taken as a recording error)
#   w[k,y]     = k's trade value in y-1 (its value in s if it had none)
#
#   Annual link:  L[b,y] = sum_k w * (L[b,s] + ln(G[k,y] / G[k,s])) / sum_k w,
#                 over codes with G in y and in s; L = 0 in the basket's first
#                 year; a year with no such code keeps the earlier link
#   Monthly level: lnP[b,t] = sum_k w * (L[b,s] + r[k,t]) / sum_k w, over the
#                 codes priced in t
#   uv_index   = 100 * exp(lnP) / mean(exp(lnP) over base_yr), so the base year
#                averages 100 (or the basket's first year from base_yr on)
#
# Because the link uses the same annual level G that months are compared
# with, the noise in successive G's cancels along the chain instead of adding
# up. Each code is compared only with itself, so the index does not depend on
# the units quantities are recorded in, and a shift in the mix between codes
# does not move it. A month with no priced code has no index value (NA).
#
# Other columns: uv_dln (lnP[t] - lnP[t-1], consecutive months), uv_yoy_pct
# (index vs 12 months earlier), uv_vol_12m (SD of uv_dln over the 12 months
# ending t, at least 6), n_codes_priced, value_coverage (share of the basket's
# value in y-1 carried by the codes priced in t, at most 1).
# ------------------------------------------------------------------------------

# input: a DuckDB table or view with columns <keys>, cmd_code, mi (year * 12 +
#        month - 1), value_usd, value_kg (value of the rows with a kilogram
#        weight) and kg. Key columns must not be NULL.
# Returns one row per key and month that has any trade in the input.
compute_uv_index <- function(con, input, keys,
                             max_dln = if (exists("UV_MAX_DLN")) UV_MAX_DLN else log(5),
                             min_base_months = if (exists("UV_MIN_BASE_MONTHS")) UV_MIN_BASE_MONTHS else 3L,
                             base_yr = if (exists("UV_INDEX_BASE_YR")) UV_INDEX_BASE_YR else 2015L) {
  k     <- paste(keys, collapse = ", ")
  on_k  <- function(a, b) paste(sprintf("%1$s.%3$s = %2$s.%3$s", a, b, keys), collapse = " AND ")
  sel   <- function(a) paste0(a, ".", keys, collapse = ", ")

  DBI::dbExecute(con, sprintf("
    CREATE OR REPLACE TEMP TABLE uvx_cm AS
    SELECT %1$s, cmd_code, mi, CAST(FLOOR(mi / 12) AS INTEGER) AS yr,
           SUM(value_usd) AS value_usd,
           CASE WHEN SUM(kg) > 0 AND SUM(value_kg) > 0 THEN SUM(value_kg) / SUM(kg) END AS uv
    FROM %2$s GROUP BY %1$s, cmd_code, mi", k, input))
  DBI::dbExecute(con, sprintf("
    CREATE OR REPLACE TEMP TABLE uvx_cy AS
    WITH med AS (
      SELECT %1$s, cmd_code, yr, MEDIAN(uv) AS uv_med, SUM(value_usd) AS v_year
      FROM uvx_cm GROUP BY ALL
    ),
    g AS (
      SELECT m.*, EXP(AVG(CASE WHEN ABS(LN(c.uv / m.uv_med)) <= %3$.12f THEN LN(c.uv) END)) AS g,
             COUNT(CASE WHEN ABS(LN(c.uv / m.uv_med)) <= %3$.12f THEN 1 END) AS n_uv
      FROM med m JOIN uvx_cm c ON %4$s AND c.cmd_code = m.cmd_code AND c.yr = m.yr
      GROUP BY ALL
    )
    SELECT *,
           CASE WHEN n_uv >= %2$d THEN g END AS g_ok,
           MAX(CASE WHEN n_uv >= %2$d THEN yr END) OVER (
             PARTITION BY %1$s, cmd_code ORDER BY yr
             ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS prev_yr,
           MIN(yr) OVER (PARTITION BY %1$s) AS first_yr,
           LAG(v_year) OVER (PARTITION BY %1$s, cmd_code ORDER BY yr) AS v_prev_row,
           LAG(yr)     OVER (PARTITION BY %1$s, cmd_code ORDER BY yr) AS yr_prev_row
    FROM g", k, as.integer(min_base_months), max_dln, on_k("c", "m")))

  # Monthly relatives: each code-month against G in its base year s
  rel <- DBI::dbGetQuery(con, sprintf("
    WITH y AS (
      SELECT *, COALESCE(prev_yr, CASE WHEN yr = first_yr AND g_ok IS NOT NULL THEN yr END) AS s
      FROM uvx_cy
    )
    SELECT %1$s, c.mi, c.yr AS year, y.s AS base_yr,
           COALESCE(CASE WHEN y.yr_prev_row = c.yr - 1 THEN y.v_prev_row END, b.v_year) AS w,
           LN(c.uv / b.g_ok) AS r
    FROM uvx_cm c
    JOIN y ON %2$s AND y.cmd_code = c.cmd_code AND y.yr = c.yr
    JOIN uvx_cy b ON %3$s AND b.cmd_code = c.cmd_code AND b.yr = y.s
    WHERE c.uv IS NOT NULL AND b.g_ok > 0 AND ABS(LN(c.uv / b.g_ok)) <= %4$.12f",
    sel("c"), on_k("y", "c"), on_k("b", "c"), max_dln)) |>
    dplyr::as_tibble() |>
    dplyr::filter(w > 0)

  # Annual links: each code's change in G from its base year s to y
  alink <- DBI::dbGetQuery(con, sprintf("
    SELECT %1$s, a.yr AS year, a.prev_yr AS base_yr,
           COALESCE(CASE WHEN a.yr_prev_row = a.yr - 1 THEN a.v_prev_row END, b.v_year) AS w,
           LN(a.g_ok / b.g_ok) AS d
    FROM uvx_cy a
    JOIN uvx_cy b ON %2$s AND b.cmd_code = a.cmd_code AND b.yr = a.prev_yr
    WHERE a.g_ok > 0 AND b.g_ok > 0",
    sel("a"), on_k("b", "a"))) |>
    dplyr::as_tibble() |>
    dplyr::filter(w > 0)

  # Every basket-month with trade, and the basket's value in the year before
  months <- DBI::dbGetQuery(con, sprintf("
    WITH bm AS (SELECT DISTINCT %1$s, mi, yr FROM uvx_cm),
         bv AS (SELECT %1$s, yr, SUM(value_usd) AS v_basket FROM uvx_cm GROUP BY ALL)
    SELECT %2$s, m.mi, m.yr AS year, CAST(m.mi %% 12 + 1 AS INTEGER) AS month, p.v_basket AS v_prev
    FROM bm m LEFT JOIN bv p ON %3$s AND p.yr = m.yr - 1",
    k, sel("m"), on_k("p", "m"))) |>
    dplyr::as_tibble()
  DBI::dbExecute(con, "DROP TABLE IF EXISTS uvx_cm")
  DBI::dbExecute(con, "DROP TABLE IF EXISTS uvx_cy")

  # The latest link at or before each (basket, base year)
  link_at <- function(need, lbar) {
    need |>
      dplyr::distinct(dplyr::across(dplyr::all_of(c(keys, "base_yr")))) |>
      dplyr::inner_join(lbar, by = keys, relationship = "many-to-many") |>
      dplyr::filter(year <= base_yr) |>
      dplyr::group_by(dplyr::across(dplyr::all_of(c(keys, "base_yr")))) |>
      dplyr::slice_max(year, n = 1, with_ties = FALSE) |>
      dplyr::ungroup() |>
      dplyr::select(dplyr::all_of(c(keys, "base_yr")), lbar_b = lbar)
  }

  first <- months |> dplyr::group_by(dplyr::across(dplyr::all_of(keys))) |>
    dplyr::summarise(year = min(year), .groups = "drop")
  lbar <- first |> dplyr::mutate(lbar = 0)           # L = 0 in the basket's first year
  monthly <- list()
  for (y in sort(unique(months$year))) {
    # Annual link for y (not in a basket's first year)
    ay <- alink |> dplyr::filter(year == y) |>
      dplyr::anti_join(first |> dplyr::filter(year == y), by = keys)
    if (nrow(ay) > 0) {
      new <- ay |> dplyr::inner_join(link_at(ay, lbar), by = c(keys, "base_yr")) |>
        dplyr::group_by(dplyr::across(dplyr::all_of(keys))) |>
        dplyr::summarise(lbar = sum(w * (lbar_b + d)) / sum(w), .groups = "drop") |>
        dplyr::mutate(year = y)
      lbar <- dplyr::bind_rows(lbar, new)
    }
    # Monthly levels for y
    ry <- rel |> dplyr::filter(year == y)
    if (nrow(ry) > 0) {
      monthly[[as.character(y)]] <- ry |>
        dplyr::inner_join(link_at(ry, lbar), by = c(keys, "base_yr")) |>
        dplyr::group_by(dplyr::across(dplyr::all_of(c(keys, "mi")))) |>
        dplyr::summarise(ln_p = sum(w * (lbar_b + r)) / sum(w),
                         n_codes_priced = dplyr::n(), w_priced = sum(w), .groups = "drop")
    }
  }

  monthly <- dplyr::bind_rows(monthly)
  if (nrow(monthly) == 0)   # nothing priced at all
    monthly <- months |> dplyr::select(dplyr::all_of(c(keys, "mi"))) |> dplyr::slice(0) |>
      dplyr::mutate(ln_p = numeric(), n_codes_priced = integer(), w_priced = numeric())
  out <- months |>
    dplyr::left_join(monthly, by = c(keys, "mi")) |>
    dplyr::mutate(n_codes_priced = dplyr::coalesce(n_codes_priced, 0L),
                  value_coverage = pmin(1, w_priced / v_prev)) |>
    dplyr::group_by(dplyr::across(dplyr::all_of(keys))) |>
    dplyr::arrange(mi, .by_group = TRUE) |>
    dplyr::mutate(
      ref_yr = {
        yv <- unique(year[!is.na(ln_p)])
        if (any(yv >= base_yr)) min(yv[yv >= base_yr]) else if (length(yv)) max(yv) else NA_integer_
      },
      uv_index   = 100 * exp(ln_p) / mean(exp(ln_p[year == ref_yr]), na.rm = TRUE),
      uv_dln     = dplyr::if_else(dplyr::lag(mi) == mi - 1L, ln_p - dplyr::lag(ln_p), NA_real_),
      uv_yoy_pct = 100 * (uv_index / uv_index[match(mi - 12L, mi)] - 1),
      uv_vol_12m = vapply(seq_along(mi), \(i) {
        win <- uv_dln[mi >= mi[i] - 11L & mi <= mi[i]]
        if (sum(!is.na(win)) >= 6) stats::sd(win, na.rm = TRUE) else NA_real_
      }, numeric(1))
    ) |>
    dplyr::ungroup() |>
    dplyr::select(dplyr::all_of(keys), year, month, mi, uv_index, uv_dln, uv_yoy_pct,
                  uv_vol_12m, n_codes_priced, value_coverage)
  out
}
