# Tests for R/unit_value_index.R (offline: an in-memory DuckDB, no data/).

source(repo_file("R", "unit_value_index.R"), local = TRUE)

# Codes A and B, monthly from 2014 for n_months, at prices price_a(m), price_b(m)
# ($/kg, m = months since 2014-01). The mix moves from mostly A to mostly B.
two_codes <- function(price_a = function(m) 2, price_b = function(m) 10, n_months = 36) {
  m <- seq_len(n_months) - 1L; mi0 <- 2014L * 12L
  rbind(
    data.frame(iso3c = "AAA", sub = "Cereals", cmd_code = "A", mi = mi0 + m,
               kg = 1000 * (n_months - m), p = vapply(m, price_a, 0)),
    data.frame(iso3c = "AAA", sub = "Cereals", cmd_code = "B", mi = mi0 + m,
               kg = 100 * (1 + m), p = vapply(m, price_b, 0))) |>
    transform(value_usd = kg * p, value_kg = kg * p)
}

run_index <- function(d, ...) {
  con <- DBI::dbConnect(duckdb::duckdb()); on.exit(DBI::dbDisconnect(con, shutdown = TRUE))
  DBI::dbWriteTable(con, "uv_in", d)
  compute_uv_index(con, "uv_in", c("iso3c", "sub"), ...)
}
annual <- function(r) { a <- tapply(r$uv_index, r$year, mean, na.rm = TRUE); setNames(as.numeric(a), names(a)) }

test_that("a shift in the mix at fixed prices leaves the index flat", {
  r <- run_index(two_codes())
  expect_equal(unique(round(r$uv_index, 10)), 100)
  expect_true(all(abs(r$uv_dln[!is.na(r$uv_dln)]) < 1e-12))
})

test_that("a price change moves the index by its weight times the log change", {
  d <- two_codes(price_a = function(m) if (m >= 24) 4 else 2)   # A doubles in 2016-01
  r <- run_index(d, base_yr = 2015L)
  w <- with(subset(d, mi >= 2015 * 12 & mi <= 2015 * 12 + 11), tapply(value_usd, cmd_code, sum))
  jan16 <- r[r$year == 2016 & r$month == 1, ]
  expect_equal(jan16$uv_dln, unname(w["A"] / sum(w) * log(2)), tolerance = 1e-12)
  expect_equal(r$uv_index[r$year == 2015], rep(100, 12))
  expect_equal(jan16$uv_yoy_pct, 100 * (exp(jan16$uv_dln) - 1), tolerance = 1e-9)
})

test_that("the index does not depend on the units quantities are recorded in", {
  d  <- two_codes(price_b = function(m) 10 + m %% 5)
  d2 <- transform(d, kg = ifelse(cmd_code == "B", kg * 1000, kg))
  expect_equal(run_index(d)$uv_index, run_index(d2)$uv_index, tolerance = 1e-12)
})

test_that("unit values far from the base are dropped as recording errors", {
  d <- two_codes(price_a = function(m) if (m == 20) 2 * 10 else 2)   # one month at 10x
  r <- run_index(d)
  spike <- r[r$year == 2015 & r$month == 9, ]                       # m = 20 is 2015-09
  expect_equal(spike$n_codes_priced, 1)                              # only B counted
  expect_equal(spike$uv_index, 100)
})

test_that("noisy monthly unit values do not drift the level", {
  # A true price of 2 $/kg with 20% monthly noise and four recording errors,
  # over 20 years. Annual levels wobble by about 0.2 / sqrt(12) but must not
  # wander off: no year far from 100, and late years no further than early ones.
  devs <- vapply(1:5, \(seed) {
    set.seed(seed)
    noise <- exp(rnorm(240, 0, 0.2))
    noise[c(15, 40, 77, 101)] <- c(8, 0.1, 9, 0.12)
    d <- two_codes(price_a = function(m) 2 * noise[m + 1], price_b = function(m) 10, n_months = 240)
    a <- log(annual(run_index(d, base_yr = 2015L)) / 100)
    c(max_abs = max(abs(a[as.character(2016:2033)])),
      early = mean(abs(a[as.character(2016:2020)])), late = mean(abs(a[as.character(2029:2033)])))
  }, numeric(3))
  expect_lt(max(devs["max_abs", ]), 0.20)
  expect_lt(mean(devs["late", ]), 2 * mean(devs["early", ]) + 0.02)
})

test_that("a year without data is bridged", {
  d <- two_codes(price_a = function(m) if (m >= 24) 3 else 2, price_b = function(m) if (m >= 24) 15 else 10,
                 n_months = 48)
  d <- d[!(d$mi %/% 12 == 2015), ]                                   # no 2015
  r <- run_index(d, base_yr = 2014L)
  a <- annual(r)
  expect_equal(unname(a[c("2014", "2016", "2017")]), c(100, 150, 150), tolerance = 1e-9)
})

test_that("rows without kilograms give no unit value", {
  d <- transform(two_codes(), kg = NA_real_, value_kg = NA_real_)
  r <- run_index(d)
  expect_true(all(r$n_codes_priced == 0))
  expect_true(all(is.na(r$uv_index)))
})
