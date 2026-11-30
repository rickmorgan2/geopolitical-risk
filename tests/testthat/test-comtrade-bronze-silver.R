# End to end on a small made-up parquet: R/ingest_comtrade.R, then
# R/compute_silver_comtrade.R, into a temporary DuckDB. Offline: no data/.
#
# Two reporters (AAA through 2016-06, BBB through 2016-03), months from 2013-01,
# five commodity codes in kilograms, electricity in MWh, chips (manufactured).
# Every flow has partners BBB, CCC and EEE (less the reporter itself); partner
# DDD also sells AAA cereals, in 2015-01 only.

skip_if_not_installed("arrow")
skip_if_not_installed("duckdb")
skip_if_not_installed("zoo")

fixture_codes <- data.frame(
  cmd_code       = c("1001", "1006", "0201", "2709", "3102", "2716", "8542"),
  commodity_name = c("wheat", "rice", "beef", "crude oil", "urea", "electricity", "chips"),
  pink_sheet     = c("1", "1", "1", "1", "1", "", ""),
  category       = c("Food", "Food", "Food", "Energy", "Fertilizers", "Energy", "Technology"),
  subcategory    = c("Cereals", "Cereals", "Meat", "Oil", "Nitrogen", "Electricity", "Semiconductors"),
  price_source   = c("WB", "WB", "WB", "WB", "WB", "none", "none"),
  price_name     = "", in_data = "TRUE", parent_code = "", broad_heading = "0",
  conflict_mineral = "0", critical_mineral = "0",
  manufactured   = c("0", "0", "0", "0", "0", "0", "1"),
  stringsAsFactors = FALSE)

build_fixture <- function(root) {
  set.seed(7)
  last <- c(AAA = 2016 * 12 + 5, BBB = 2016 * 12 + 2)   # month index of the last month
  partners <- c("BBB", "CCC", "EEE")
  rows <- list()
  for (iso in names(last)) for (mi in (2013 * 12):last[[iso]]) for (k in seq_len(nrow(fixture_codes))) {
    cc <- fixture_codes[k, ]
    for (flow in c("Import", "Export")) {
      pp <- setdiff(partners, iso)
      v  <- round(runif(length(pp), 1e5, 1e6) * (1 + (k %% 3)))
      kg <- if (cc$cmd_code == "2716") NA_real_ else v / (1 + k + 0.2 * sin(mi))
      rows[[length(rows) + 1]] <- data.frame(
        iso3c = iso, yr = mi %/% 12, mon = as.integer(mi %% 12 + 1), flow_desc = flow,
        partner_iso3c = pp, cmd_code = cc$cmd_code,
        qty_unit_code = if (cc$cmd_code == "2716") 3L else 8L,
        qty_comtrade = if (cc$cmd_code == "2716") v / 50 else kg,
        net_wgt_comtrade = kg,                                   # electricity: no weight
        constant_value_2024 = v, primary_value = v * 0.9,
        mirrored = runif(length(pp)) < 0.3, commodity_name = cc$commodity_name,
        category = cc$category, subcategory = cc$subcategory)
    }
  }
  d <- do.call(rbind, rows)
  # DDD: cereals to AAA in 2015-01 only
  d <- rbind(d, data.frame(iso3c = "AAA", yr = 2015, mon = 1L, flow_desc = "Import",
                           partner_iso3c = "DDD", cmd_code = "1001", qty_unit_code = 8L,
                           qty_comtrade = 1e6, net_wgt_comtrade = 1e6,
                           constant_value_2024 = 5e6, primary_value = 4.5e6,
                           mirrored = FALSE, commodity_name = "wheat", category = "Food",
                           subcategory = "Cereals"))
  for (part in split(d, list(d$iso3c, d$yr), drop = TRUE)) {
    dir <- file.path(root, paste0("iso3c=", part$iso3c[1]), paste0("yr=", part$yr[1]))
    dir.create(dir, recursive = TRUE)
    arrow::write_parquet(part[setdiff(names(part), c("iso3c", "yr"))], file.path(dir, "part-0.parquet"))
  }
  d
}

run_fixture <- function() {
  tmp  <- withr::local_tempdir(.local_envir = parent.frame())
  pq   <- file.path(tmp, "parquet"); dir.create(pq)
  raw  <- build_fixture(pq)
  xw   <- file.path(tmp, "crosswalk.csv"); utils::write.csv(fixture_codes, xw, row.names = FALSE)
  con  <- DBI::dbConnect(duckdb::duckdb(), file.path(tmp, "test.duckdb"))
  withr::defer(DBI::dbDisconnect(con, shutdown = TRUE), envir = parent.frame())

  # bronze.price_lookup for the priced codes: a random walk per code
  px <- expand.grid(cmd_code = fixture_codes$cmd_code[1:5], mi = (2013 * 12):(2016 * 12 + 5),
                    stringsAsFactors = FALSE)
  px$price_wb <- ave(exp(rnorm(nrow(px), 0, 0.03)), px$cmd_code, FUN = cumprod) * 100
  px$yr <- px$mi %/% 12; px$mon <- as.integer(px$mi %% 12 + 1)
  DBI::dbExecute(con, "CREATE SCHEMA bronze")
  DBI::dbWriteTable(con, DBI::Id(schema = "bronze", table = "price_lookup"),
                    px[c("cmd_code", "yr", "mon", "price_wb")])

  env <- new.env(parent = globalenv())
  env$con <- con
  env$COMTRADE_PARQUET <- pq; env$CROSSWALK_CSV <- xw
  env$COUNTRY_FRAME <- data.frame(iso3c = c("AAA", "BBB"))
  env$START_YR <- 2015L; env$TS_START_YR <- 2015L; env$BURN_IN_START_YR <- 2013L
  env$CMD_MIN_USD <- 1; env$YOY_CAP <- 500
  env$UV_MAX_DLN <- log(5); env$UV_MIN_BASE_MONTHS <- 3L; env$UV_INDEX_BASE_YR <- 2015L
  sys.source(repo_file("R", "pipeline_helpers.R"), envir = env)
  bronze_r <- repo_file("R", "ingest_comtrade.R")          # absolute: the scripts run
  silver_r <- repo_file("R", "compute_silver_comtrade.R")  # from the repo root
  withr::with_dir(repo_file(), {
    quietly(suppressWarnings(source(bronze_r, local = env)))
    quietly(suppressWarnings(source(silver_r, local = env)))
  })
  list(con = con, raw = raw)
}

fx <- run_fixture()
q  <- function(sql) DBI::dbGetQuery(fx$con, sql)

test_that("bronze tables start in 2015; the base table keeps 2013-2014 as burn-in", {
  expect_equal(q("SELECT MIN(yr) y FROM bronze.comtrade_code_monthly")$y, 2013)
  for (t in c("comtrade_food_net_trade", "comtrade_food_net_trade_monthly", "comtrade_commodity_exposure_monthly",
              "comtrade_partner_concentration_monthly", "comtrade_top5_commodities_monthly"))
    expect_equal(q(sprintf("SELECT MIN(yr) y FROM bronze.%s", t))$y, 2015, label = t)
})

test_that("monthly tables stop at each country's last month with data", {
  for (t in c("bronze.comtrade_code_monthly", "bronze.comtrade_partner_concentration_monthly",
              "bronze.comtrade_top5_commodities_monthly", "bronze.comtrade_food_net_trade_monthly")) {
    last <- q(sprintf("SELECT iso3c, MAX(yr * 100 + mon) ym FROM %s GROUP BY 1 ORDER BY 1", t))
    expect_equal(last$ym, c(201606, 201603), label = t)
  }
  last <- q("SELECT country_code, MAX(year * 100 + month) ym FROM silver.comtrade_import_groups_monthly GROUP BY 1 ORDER BY 1")
  expect_equal(last$ym, c(201606, 201603))
})

test_that("monthly food net trade adds up to the annual table", {
  m <- q("SELECT iso3c, yr, food_subcategory, SUM(net_trade_usd) s FROM bronze.comtrade_food_net_trade_monthly GROUP BY ALL")
  a <- q("SELECT iso3c, yr, food_subcategory, net_trade_usd s FROM bronze.comtrade_food_net_trade")
  j <- merge(m, a, by = c("iso3c", "yr", "food_subcategory"))
  expect_equal(nrow(j), nrow(a))
  expect_equal(j$s.x, j$s.y, tolerance = 1e-9)
})

test_that("December's trailing 12 months equal the calendar year", {
  # Food supplier HHI for 2015, straight from the made-up rows
  r <- subset(fx$raw, yr == 2015 & flow_desc == "Import" & category == "Food")
  v <- tapply(r$constant_value_2024, list(r$iso3c, r$partner_iso3c), sum)
  hhi <- apply(v, 1, \(x) { x <- x[!is.na(x)]; sum((x / sum(x))^2) })
  dec <- q("SELECT iso3c, partner_hhi h, n_partners n FROM bronze.comtrade_partner_concentration_monthly
            WHERE grp = 'Food' AND yr = 2015 AND mon = 12 ORDER BY 1")
  expect_equal(dec$h, unname(hhi[dec$iso3c]), tolerance = 1e-12)
  expect_equal(dec$n, unname(rowSums(!is.na(v))[dec$iso3c]))
  dec <- q("SELECT iso3c, flow_desc, rank, commodity_name, trade_value_usd_12m v FROM bronze.comtrade_top5_commodities_monthly WHERE yr = 2015 AND mon = 12 ORDER BY 1, 2, 3")
  ann <- q("SELECT iso3c, flow_desc, rank, commodity_name, trade_value_usd v FROM bronze.comtrade_top5_commodities WHERE yr = 2015 ORDER BY 1, 2, 3")
  expect_equal(dec$commodity_name, ann$commodity_name); expect_equal(dec$v, ann$v, tolerance = 1e-9)
})

test_that("a partner stays in the 12-month window after it stops trading", {
  n <- q("SELECT yr * 100 + mon ym, n_partners n FROM bronze.comtrade_partner_concentration_monthly
          WHERE iso3c = 'AAA' AND grp = 'Food' ORDER BY 1")
  expect_equal(n$n[n$ym == 201512], 4)   # BBB, CCC, EEE and DDD (DDD sold cereals, part of food)
  expect_equal(n$n[n$ym == 201601], 3)   # DDD's January 2015 sale has left the window
})

test_that("HHIs only for food and fertilizer imports (D-042), on a 0-1 scale", {
  expect_setequal(q("SELECT DISTINCT grp FROM bronze.comtrade_partner_concentration_monthly")$grp,
                  c("Food", "Fertilizers"))
  expect_equal(q("SELECT DISTINCT flow_desc FROM bronze.comtrade_partner_concentration_monthly")$flow_desc, "Import")
  s <- q("SELECT commodity_group, COUNT(supplier_hhi) n, MIN(supplier_hhi) lo, MAX(supplier_hhi) hi,
                 MAX(top_commodity_share) top FROM silver.comtrade_import_groups_monthly GROUP BY 1")
  expect_true(all(s$n[s$commodity_group %in% c("food", "fertilizer")] > 0))
  expect_true(all(s$n[!s$commodity_group %in% c("food", "fertilizer")] == 0))
  expect_true(all(c(s$lo, s$hi, s$top) >= 0 & c(s$lo, s$hi, s$top) <= 1, na.rm = TRUE))
  cols <- function(t) q(sprintf("SELECT column_name FROM information_schema.columns
                                 WHERE table_schema = 'silver' AND table_name = '%s'", t))$column_name
  expect_false(any(grepl("hhi", c(cols("comtrade_export_groups_monthly"), cols("comtrade_export_groups_ts")))))
  expect_false("commodity_hhi" %in% cols("comtrade_import_groups_monthly"))
})

test_that("annual silver rows say how many months the year has", {
  a <- q("SELECT country_code, year, months_in_year, snapshot_month FROM silver.comtrade_import_groups_ts
          WHERE commodity_group = 'food' ORDER BY 1, 2")
  expect_equal(a$months_in_year, c(12, 6, 12, 3))
  expect_equal(a$snapshot_month, c(12, 6, 12, 3))
})

test_that("the unit-value index covers subcategories with weights only", {
  subs <- q("SELECT DISTINCT subcategory FROM silver.comtrade_unit_value_index_monthly ORDER BY 1")$subcategory
  expect_true(all(c("Cereals", "Meat", "Oil", "Nitrogen") %in% subs))
  expect_false("Electricity" %in% subs)
  b <- q("SELECT AVG(uv_index) m FROM silver.comtrade_unit_value_index_monthly
          WHERE year = 2015 GROUP BY country_code, flow_desc, subcategory")
  expect_equal(b$m, rep(100, nrow(b)), tolerance = 1e-9)
})

test_that("the anomalies table and the retired tables", {
  expect_gt(q("SELECT COUNT(*) n FROM silver.comtrade_anomalies_monthly WHERE price_index IS NOT NULL")$n, 0)
  tabs <- q("SELECT table_name FROM information_schema.tables WHERE table_schema = 'silver'")$table_name
  expect_false(any(grepl("^d[23]_|^monthly_disruption", tabs)))
})
