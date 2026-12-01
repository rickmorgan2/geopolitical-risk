# Tests for R/ingest_comtrade_profiles.R with a stubbed Comtrade API (no network,
# no data/).

setup_profiles <- function() {
  dir <- withr::local_tempdir(.local_envir = parent.frame())
  env <- suppressWarnings(   # library(): "built under R x.y" notes
    load_download_script(file.path(dir, "csv"), file.path(dir, "manifest.csv")))
  env$PROFILE_ANNUAL_DIR             <- file.path(dir, "annual")
  env$PROFILE_ANNUAL_MANIFEST        <- file.path(dir, "annual_manifest.csv")
  env$PROFILE_ANNUAL_MIRROR_MANIFEST <- file.path(dir, "annual_mirror_manifest.csv")
  env$PROFILES_CSV                   <- file.path(dir, "profiles.csv")
  env$PROFILE_CSV_DIR                <- file.path(dir, "monthly_self")
  env$PROFILE_MANIFEST               <- file.path(dir, "monthly_manifest.csv")
  env$PROFILE_MIRROR_DIR             <- file.path(dir, "monthly_mirror")
  env$PROFILE_MIRROR_MANIFEST        <- file.path(dir, "monthly_mirror_manifest.csv")
  env$PROFILE_WINDOW <- 2022:2024; env$PROFILE_TOP_N <- 3L; env$PROFILE_EXCLUDE_RE <- "^99"
  env$PROFILE_RANK_STAT <- "median"
  env$PROFILE_YEARS  <- 2023:2024; env$PROFILE_APPROVED_ID <- NA_character_
  env$CALL_MANIFESTS <- c(env$CALL_MANIFESTS, env$PROFILE_ANNUAL_MANIFEST, env$PROFILE_ANNUAL_MIRROR_MANIFEST,
                          env$PROFILE_MANIFEST, env$PROFILE_MIRROR_MANIFEST)
  for (e in parse(repo_file("R", "ingest_comtrade_profiles.R"), keep.source = FALSE))
    quietly(suppressWarnings(eval(e, envir = env)))
  env$Sys.sleep <- function(...) invisible(NULL)
  env$real_profile_request <- env$profile_request
  env$api <- list()
  env
}

# Install a stub: handler(spec) returns a data frame (or raises)
stub_profiles <- function(env, handler) {
  env$profile_request <- function(reporters, partner, freq, periods, codes, flows = c("import", "export")) {
    spec <- list(reporters = reporters, partner = partner, freq = freq, periods = periods,
                 codes = codes, flows = flows)
    env$api[[length(env$api) + 1]] <- spec
    handler(spec)
  }
}

flow_name <- function(f) ifelse(f == "import", "Import", "Export")

# Annual all-heading rows. values: named by HS4 code
ag4_rows <- function(reporters, partner, years, flows, values) {
  g <- expand.grid(reporter_iso = reporters, ref_year = as.integer(years), flow = flows,
                   cmd_code = names(values), stringsAsFactors = FALSE)
  data.frame(reporter_iso = g$reporter_iso, partner_iso = partner,
             partner_code = if (partner == "W00") 0L else 50L, ref_year = g$ref_year,
             flow_desc = flow_name(g$flow), cmd_code = g$cmd_code,
             cmd_desc = paste("Heading", g$cmd_code), primary_value = unname(values[g$cmd_code]),
             aggr_level = 4L, stringsAsFactors = FALSE)
}

# Own reports for everyone but BGD; BGD's partners (DEU, FRA) report its trade
annual_handler <- function(spec) {
  if (!is.null(spec$reporters)) {
    reps <- setdiff(spec$reporters, "BGD")
    if (length(reps) == 0) return(data.frame(count = 0))
    return(ag4_rows(reps, "W00", spec$periods, spec$flows,
                    c("1001" = 10, "2709" = 50, "6109" = 30, "8703" = 20, "9999" = 99)))
  }
  # partners' imports from BGD are mostly garments
  rbind(ag4_rows(c("DEU", "FRA"), "BGD", spec$periods, intersect(spec$flows, "import"),
                 c("6109" = 40, "6203" = 35, "6110" = 25, "0306" = 2)),
        ag4_rows(c("DEU", "FRA"), "BGD", spec$periods, intersect(spec$flows, "export"),
                 c("2710" = 15, "5201" = 9, "7204" = 4)))
}

test_that("own annual reports come in batches; country-years without them get partners' reports", {
  env <- setup_profiles(); stub_profiles(env, annual_handler)
  quietly(env$run_profile_annual_download(window = 2022:2024, countries = c("BGD", "DEU", "FRA"),
                                          reporters_per_call = 2))
  kinds <- vapply(env$api, \(s) if (is.null(s$reporters)) "mirror" else "self", "")
  expect_equal(sum(kinds == "self"), 2)                         # BGD+DEU, then FRA
  expect_equal(sum(kinds == "mirror"), 3)                       # BGD for each window year
  expect_true(all(vapply(env$api[kinds == "self"], \(s) identical(s$codes, "AG4") &&
                           identical(s$periods, c("2022", "2023", "2024")), TRUE)))
  m <- env$read_manifest(env$PROFILE_ANNUAL_MANIFEST)
  expect_equal(sort(m$status[m$iso3c == "BGD"]), rep("no_data", 3))
  expect_equal(sum(m$status == "ok"), 6)
  expect_equal(sum(m$calls, na.rm = TRUE), 2)                   # a batch's calls logged once
  mm <- env$read_manifest(env$PROFILE_ANNUAL_MIRROR_MANIFEST)
  expect_equal(mm$status, rep("ok", 3))
  expect_true(file.exists(env$profile_annual_path("mirror", "BGD", 2023)))
  expect_equal(nrow(env$profile_annual_left(2022:2024, c("BGD", "DEU", "FRA"))), 0)
})

test_that("the profile ranks the top N, leaves out chapter 99 and turns partners' flows around", {
  env <- setup_profiles(); stub_profiles(env, annual_handler)
  quietly(env$run_profile_annual_download(window = 2022:2024, countries = c("BGD", "DEU"), reporters_per_call = 5))
  p <- quietly(env$build_profiles(window = 2022:2024, top_n = 3, countries = c("BGD", "DEU"),
                                  set_on = as.Date("2026-11-30")))
  expect_equal(unique(p$profile_id), "2022-2024_median_2026-11-30")
  deu_x <- p[p$iso3c == "DEU" & p$flow_desc == "Export", ]
  expect_equal(deu_x$cmd_code, c("2709", "6109", "8703"))      # 9999 would rank first
  expect_equal(deu_x$median_value_usd, c(50, 30, 20))
  expect_equal(deu_x$share, c(50, 30, 20) / 110)                # share of the flow without chapter 99
  bgd_x <- p[p$iso3c == "BGD" & p$flow_desc == "Export", ]
  expect_equal(bgd_x$cmd_code, c("6109", "6203", "6110"))       # partners' imports from BGD
  expect_equal(bgd_x$median_value_usd, c(80, 70, 50))           # DEU + FRA, per year
  expect_equal(unique(bgd_x$source), "partners")
  expect_equal(p$cmd_code[p$iso3c == "BGD" & p$flow_desc == "Import"], c("2710", "5201", "7204"))
  expect_true(file.exists(env$PROFILES_CSV))
})

# DEU exports 8710 in 2024 only (500): its mean (166.7) tops the flow, its median is 0.
# 2709 is worded differently in 2022 (HS editions do this); it is still one heading.
spike_handler <- function(spec) {
  if (is.null(spec$reporters)) return(data.frame(count = 0))
  r <- rbind(ag4_rows(spec$reporters, "W00", spec$periods, spec$flows, c("2709" = 50, "6109" = 30, "8703" = 20)),
             ag4_rows(spec$reporters, "W00", "2024", spec$flows, c("8710" = 500)))
  r$cmd_desc[r$cmd_code == "2709" & r$ref_year == 2022] <- "Heading 2709, older wording"
  r
}

test_that("a heading from a one-year spike doesn't rank on the median, but does on the mean", {
  env <- setup_profiles(); stub_profiles(env, spike_handler)
  quietly(env$run_profile_annual_download(window = 2022:2024, countries = "DEU"))
  med <- quietly(env$build_profiles(window = 2022:2024, top_n = 3, countries = "DEU",
                                    set_on = as.Date("2026-11-30")))
  med_x <- med[med$flow_desc == "Export", ]
  expect_equal(med_x$cmd_code, c("2709", "6109", "8703"))
  expect_equal(med_x$median_value_usd, c(50, 30, 20))
  expect_equal(med_x$mean_value_usd, c(50, 30, 20))
  expect_equal(med_x$cmd_desc[1], "Heading 2709")               # the latest year's wording
  expect_equal(med_x$rank_stat, rep("median", 3))
  expect_equal(med_x$share, c(50, 30, 20) / (100 + 500 / 3))   # shares use mean values; 8710 counts in the total
  avg <- quietly(env$build_profiles(window = 2022:2024, top_n = 3, rank_stat = "mean", countries = "DEU",
                                    set_on = as.Date("2026-11-30")))
  avg_x <- avg[avg$flow_desc == "Export", ]
  expect_equal(avg_x$cmd_code, c("8710", "2709", "6109"))
  expect_equal(avg_x$median_value_usd, c(0, 50, 30))            # absent years count 0
  expect_equal(avg_x$mean_value_usd, c(500 / 3, 50, 30))
  expect_equal(unique(avg$profile_id), "2022-2024_mean_2026-11-30")
  # the median profile is kept next to the new one
  kept <- sub("\\.csv$", "_2022-2024_median_2026-11-30.csv", env$PROFILES_CSV)
  expect_equal(env$read_profiles(kept)$cmd_code[1:3], c("2709", "6109", "8703"))
})

test_that("a call at the row cap is split by flow, then by reporter", {
  env <- setup_profiles()
  stub_profiles(env, \(spec) {
    if (length(spec$flows) > 1 || length(spec$reporters) > 1)
      return(data.frame(partner_iso = rep("W00", 1e5)))
    ag4_rows(spec$reporters, "W00", spec$periods, spec$flows, c("1001" = 1))
  })
  state <- env$new_state(100)
  res <- quietly(env$profile_fetch(list(reporters = c("DEU", "FRA"), partner = "World", freq = "A",
                                        periods = "2023", codes = "AG4", flows = c("import", "export")), state))
  expect_true(res$ok)
  expect_equal(state$calls, 7)                                  # 1 + 2 flows + 4 reporter halves
  expect_setequal(paste(res$data$reporter_iso, res$data$flow_desc),
                  c("DEU Import", "FRA Import", "DEU Export", "FRA Export"))
})

test_that("the budget stops a run cleanly and the next run resumes", {
  env <- setup_profiles(); stub_profiles(env, annual_handler)
  quietly(env$run_profile_annual_download(window = 2023, countries = c("DEU", "FRA", "ITA"),
                                          reporters_per_call = 1, call_budget = 2))
  expect_equal(length(env$api), 2)
  expect_equal(nrow(env$profile_annual_left(2023, c("DEU", "FRA", "ITA"))), 1)
  quietly(env$run_profile_annual_download(window = 2023, countries = c("DEU", "FRA", "ITA"),
                                          reporters_per_call = 1, call_budget = 3))
  expect_equal(length(env$api), 3)                              # one more call, then done
  expect_equal(nrow(env$profile_annual_left(2023, c("DEU", "FRA", "ITA"))), 0)
})

# -- Monthly ---------------------------------------------------------------------

write_profile <- function(env, id = "2022-2024_median_2026-11-30") {
  readr::write_csv(data.frame(
    profile_id = id, iso3c = c("DEU", "DEU", "BGD", "BGD"), flow_desc = c("Export", "Import", "Export", "Import"),
    rank = 1L, cmd_code = c("8703", "2709", "6109", "2710"), cmd_desc = "x", median_value_usd = 1,
    mean_value_usd = 1, share = 0.1, cum_share = 0.1, source = "self", years_used = 3L, rank_stat = "median",
    window = "2022-2024", set_on = "2026-11-30"),
    env$PROFILES_CSV)
}

write_main_manifest <- function(env) {
  env$write_manifest(rbind(
    env$manifest_row("DEU", 2023, "ok", n_months = 12),
    env$manifest_row("DEU", 2024, "ok", n_months = 9),     # partial: partners fill the rest
    env$manifest_row("BGD", 2023, "no_data"),
    env$manifest_row("BGD", 2024, "no_data")), env$COMTRADE_MANIFEST)
}

monthly_handler <- function(spec) {
  yr <- as.integer(substr(spec$periods[1], 1, 4))
  g <- expand.grid(ref_month = 1:12, cmd_code = spec$codes, flow_desc = flow_name(spec$flows),
                   who = c("FRA", "W00", "ZZZ"), stringsAsFactors = FALSE)
  if (!is.null(spec$reporters))     # own report: partners FRA, World, and a non-country
    data.frame(reporter_iso = spec$reporters, partner_iso = g$who, partner_code = ifelse(g$who == "W00", 0L, 1L),
               ref_year = yr, ref_month = g$ref_month, flow_desc = g$flow_desc, cmd_code = g$cmd_code,
               primary_value = 1)
  else                              # partners' reports: reporters FRA, (World), ZZZ
    data.frame(reporter_iso = g$who, partner_iso = spec$partner, partner_code = 50L, ref_year = yr,
               ref_month = g$ref_month, flow_desc = g$flow_desc, cmd_code = g$cmd_code, primary_value = 1)
}

test_that("monthly: own reports where the main download found data, partners' where it didn't", {
  env <- setup_profiles(); stub_profiles(env, monthly_handler)
  write_profile(env); write_main_manifest(env)
  env$PROFILE_APPROVED_ID <- "2022-2024_median_2026-11-30"
  quietly(env$run_profile_monthly_download(years = 2023:2024, countries = c("DEU", "BGD")))
  kinds <- vapply(env$api, \(s) paste(if (is.null(s$reporters)) "mirror" else "self", s$partner), "")
  expect_setequal(kinds, c("self everything", "self everything", "mirror DEU", "mirror BGD", "mirror BGD"))
  expect_equal(env$api[[1]]$codes, c("2709", "8703", "TOTAL"))
  expect_equal(env$api[[1]]$periods, sprintf("2024-%02d", 1:12))
  self <- readr::read_csv(env$profile_monthly_path("self", "DEU", 2023), show_col_types = FALSE)
  expect_setequal(unique(self$partner_iso), c("FRA", "W00"))    # non-countries dropped, World kept
  mir <- readr::read_csv(env$profile_monthly_path("mirror", "BGD", 2024), show_col_types = FALSE)
  expect_equal(unique(mir$reporter_iso), "FRA")
  m <- env$read_manifest(env$PROFILE_MIRROR_MANIFEST)
  expect_equal(unique(m$source), "2022-2024_median_2026-11-30")
  expect_equal(unique(m$n_months), 12L)
  # nothing left; a new profile re-downloads everything
  expect_equal(nrow(env$profile_monthly_left(2023:2024, c("DEU", "BGD"))), 0)
  write_profile(env, id = "2023-2025_median_2027-11-30")
  left <- env$profile_monthly_left(2023:2024, c("DEU", "BGD"))
  expect_equal(nrow(left), 5)
  expect_equal(unique(left$reason), "new profile")
})

test_that("the monthly download waits until the profile is approved", {
  env <- setup_profiles(); stub_profiles(env, monthly_handler)
  write_profile(env); write_main_manifest(env)
  quietly(env$run_profile_monthly_download(years = 2023:2024, countries = c("DEU", "BGD")))
  expect_length(env$api, 0)
  env$PROFILE_APPROVED_ID <- "some other profile"
  quietly(env$run_profile_monthly_download(years = 2023:2024, countries = c("DEU", "BGD")))
  expect_length(env$api, 0)
})

test_that("requests leave out the reporter list for every reporter and swap in AG4", {
  env <- setup_profiles()
  env$perform_comtrade <- function(req, ...) { env$url <- req$url; stop("captured") }
  try(env$real_profile_request(NULL, "BGD", "M", sprintf("2024-%02d", 1:12), c("6109", "TOTAL")), silent = TRUE)
  expect_false(grepl("reporterCode", env$url))
  expect_true(grepl("partnerCode=50", env$url))
  expect_lt(nchar(env$url), 500)
  try(env$real_profile_request(c("DEU", "FRA"), "World", "A", c("2022", "2024"), "AG4"), silent = TRUE)
  expect_true(grepl("cmdCode=AG4", env$url))
  expect_true(grepl("reporterCode=", env$url))
})
