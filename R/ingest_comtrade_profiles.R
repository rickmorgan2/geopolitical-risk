# ingest_comtrade_profiles.R
# ------------------------------------------------------------------------------
# Top-ten import and export profiles (D-041): each country's ten largest imports
# and ten largest exports at four-digit HS (all goods), fixed for a window of
# years and reviewed yearly, then downloaded monthly with every partner.
#
# Sourcing this file only defines functions. Run run_comtrade_profiles.R once a
# day: every step resumes where it stopped and shares the daily call budget of
# the main Comtrade download (DAILY_CALL_BUDGET, all manifests in CALL_MANIFESTS).
#
# -- Step 1: annual data for the profile window (PROFILE_WINDOW) -----------------
#   run_profile_annual_download()
#   a. Own reports: reporters against World, every four-digit heading (AG4),
#      all window years in one call, about ten reporters per call.
#      -> PROFILE_ANNUAL_DIR/self/ISO_YEAR.csv, PROFILE_ANNUAL_MANIFEST
#   b. Partners' reports, for each country-year with no own annual report: every
#      reporter against that country, AG4, one year per call.
#      -> PROFILE_ANNUAL_DIR/mirror/ISO_YEAR.csv, PROFILE_ANNUAL_MIRROR_MANIFEST
#
# -- Step 2: the profile list ------------------------------------------------------
#   build_profiles() -> PROFILES_CSV, one row per country, flow and rank, with a
#   profile_id. The monthly download waits until PROFILE_APPROVED_ID (config.R)
#   is set to that profile_id, after review.
#   Ranking: the median of the yearly values over the window (PROFILE_RANK_STAT;
#   a heading absent in a year counts 0 for it), so a one-year spike, such as a
#   one-off purchase or a recording error, can't place a heading. Values come
#   from the country's own report where a year has one and from its partners'
#   reports otherwise (partners' imports from the country = its exports;
#   partners' exports to it = its imports). Chapter 99 never ranks
#   (PROFILE_EXCLUDE_RE). Values are as reported: one CIF/FOB ratio would not
#   change the order within a flow. share and cum_share are shares of the
#   country's average yearly trade in that flow over the window.
#
# -- Step 3: monthly series with every partner (PROFILE_YEARS) ---------------------
#   run_profile_monthly_download()
#   For each country-year, the country's profile codes (up to 20) plus TOTAL:
#   a. Own reports, where the main download found monthly data (its manifest
#      says "ok"): the country against every partner.
#      -> PROFILE_CSV_DIR/ISO_YEAR.csv, PROFILE_MANIFEST
#   b. Partners' reports, where it has none or not all twelve months: every
#      reporter against the country.
#      -> PROFILE_MIRROR_DIR/ISO_YEAR.csv, PROFILE_MIRROR_MANIFEST
#   Partners and reporters are kept to the main download's country list
#   (use_iso3c, less the country itself); World rows are kept in own-report
#   files. Recent years are refreshed after REFRESH_AFTER_DAYS, and a new
#   profile_id re-downloads everything.
#
# -- Requests -----------------------------------------------------------------------
#   "Every reporter" leaves the reporter list out of the URL: Comtrade then
#   returns all reporters (tested 2026-11-30: 274 characters instead of 1,768,
#   so no HTTP 414). AG4 is not in comtradr's code list, so the request is
#   built with a placeholder and the code swapped in. A call that reaches the
#   100,000-row cap or gets HTTP 414 is split: by flow, then reporters, then
#   codes, then periods.
#
# Requires: config.R, COMTRADE_API_KEY in .env. No database.
# ------------------------------------------------------------------------------

library(dplyr)
library(readr)
library(tidyr)
library(purrr)
library(glue)

if (!exists("PROFILE_ANNUAL_DIR")) stop("Source config.R first")
if (!exists("perform_comtrade")) source("R/ingest_comtrade_download.R")   # request, manifest, budget

# -- Paths ---------------------------------------------------------------------------

profile_annual_path <- function(kind, iso3c, year)
  file.path(PROFILE_ANNUAL_DIR, kind, paste0(iso3c, "_", year, ".csv"))

profile_monthly_path <- function(kind, iso3c, year)
  file.path(if (kind == "self") PROFILE_CSV_DIR else PROFILE_MIRROR_DIR,
            paste0(iso3c, "_", year, ".csv"))

profile_manifest_path <- function(step, kind)
  switch(paste(step, kind),
         "annual self"    = PROFILE_ANNUAL_MANIFEST,
         "annual mirror"  = PROFILE_ANNUAL_MIRROR_MANIFEST,
         "monthly self"   = PROFILE_MANIFEST,
         "monthly mirror" = PROFILE_MIRROR_MANIFEST)

# -- Requests ------------------------------------------------------------------------

# One Comtrade request (the only function here that talks to the API; tests
# substitute a stub). reporters: ISO3 codes, or NULL for every reporter.
# partner: "World", "everything" or an ISO3 code. freq: "A" or "M". periods:
# consecutive "YYYY" or "YYYY-MM" strings. codes: HS codes, or "AG4".
profile_request <- function(reporters, partner, freq, periods, codes,
                            flows = c("import", "export")) {
  ag4 <- identical(codes, "AG4")
  params <- comtradr:::ct_check_params(
    type = "goods", frequency = freq, commodity_classification = "HS",
    commodity_code = if (ag4) "TOTAL" else codes, flow_direction = flows,
    reporter = if (is.null(reporters)) "all_countries" else reporters, partner = partner,
    start_date = periods[1], end_date = periods[length(periods)],
    mode_of_transport = "TOTAL modes of transport", partner_2 = "World",
    customs_code = "C00", update = FALSE, verbose = FALSE, extra_params = NULL, bulk = FALSE)
  req <- comtradr:::ct_build_request(params, primary_token = comtradr::get_primary_comtrade_key(),
                                     verbose = FALSE, bulk = FALSE)
  if (ag4) req <- httr2::req_url_query(req, cmdCode = "AG4")
  if (is.null(reporters)) req <- httr2::req_url_query(req, reporterCode = NULL)
  comtradr:::ct_process_response(perform_comtrade(req), verbose = FALSE, tidy_cols = TRUE, bulk = FALSE)
}

halves <- function(x) { h <- ceiling(length(x) / 2); list(x[seq_len(h)], x[-seq_len(h)]) }

# A request as a list of profile_request() arguments, made against the budget in
# `state`. Splits and retries on the row cap or HTTP 414. Returns list(ok, data,
# status, msg); data is NULL when Comtrade has nothing.
profile_fetch <- function(spec, state) {
  if (state$calls >= state$budget)
    stop(comtrade_stop(sprintf("call budget of %d reached", state$budget)))
  state$calls <- state$calls + 1L
  res <- tryCatch(do.call(profile_request, spec), error = function(e) e)
  Sys.sleep(runif(1, 1, 3))   # respectful API usage

  split_spec <- function() {
    if (length(spec$flows) > 1)
      return(lapply(spec$flows, \(f) modifyList(spec, list(flows = f))))
    if (length(spec$reporters) > 1)
      return(lapply(halves(spec$reporters), \(r) modifyList(spec, list(reporters = r))))
    if (!identical(spec$codes, "AG4") && length(spec$codes) > 1)
      return(lapply(halves(spec$codes), \(x) modifyList(spec, list(codes = x))))
    if (length(spec$periods) > 1)
      return(lapply(halves(spec$periods), \(p) modifyList(spec, list(periods = p))))
    NULL
  }
  retry_split <- function(why) {
    parts <- split_spec()
    if (is.null(parts))
      return(list(ok = FALSE, data = NULL, status = 200L,
                  msg = paste(why, "and the request cannot be split further")))
    cat(glue("  {why}: splitting the request in {length(parts)}\n\n"))
    out <- lapply(parts, profile_fetch, state = state)
    bad <- Filter(\(o) !o$ok, out)
    if (length(bad) > 0) return(bad[[1]])
    list(ok = TRUE, data = bind_rows(lapply(out, `[[`, "data")), status = 200L, msg = NA_character_)
  }

  if (inherits(res, "error")) {
    status <- http_status_of(res)
    if (!is.na(status) && status %in% STOP_HTTP_STATUS)
      stop(comtrade_stop(sprintf("HTTP %d from Comtrade -- %s", status, conditionMessage(res))))
    if (identical(status, 414L)) return(retry_split("HTTP 414"))
    return(list(ok = FALSE, data = NULL, status = status, msg = conditionMessage(res)))
  }
  if (!"partner_iso" %in% names(res))   # Comtrade's "no data": data.frame(count = 0)
    return(list(ok = TRUE, data = NULL, status = 200L, msg = NA_character_))
  if (nrow(res) >= MAX_ROWS_PER_CALL)
    return(retry_split(sprintf("%s rows (row cap)", format(nrow(res), big.mark = ","))))
  list(ok = TRUE, data = res, status = 200L, msg = NA_character_)
}

# Budget left today across every manifest that logs calls
profile_budget <- function(call_budget) {
  used <- calls_used_today(bind_rows(lapply(unique(CALL_MANIFESTS), read_manifest)))
  max(0L, as.integer(call_budget) - used)
}

new_state <- function(budget) { s <- new.env(); s$calls <- 0L; s$budget <- budget; s }

write_rows <- function(d, path) {
  dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)
  write_country_year(list(d), path)
}

# -- Step 1: annual data for the profile window ----------------------------------------

# Country-years still to fetch, for a closed window (no refresh)
plan_profile_annual <- function(need, manifest, kind) {
  need |>
    left_join(select(manifest, iso3c, year, status), by = c("iso3c", "year")) |>
    mutate(file_missing = !file.exists(profile_annual_path(kind, iso3c, year)),
           reason = case_when(
             is.na(status)                    ~ "not attempted",
             status %in% c("error", "interrupted") ~ "retry",
             status == "ok" & file_missing    ~ "file missing",
             TRUE                             ~ NA_character_)) |>
    filter(!is.na(reason))
}

profile_annual_left <- function(window = PROFILE_WINDOW, countries = use_iso3c) {
  m_self <- read_manifest(PROFILE_ANNUAL_MANIFEST)
  self <- plan_profile_annual(expand_grid(iso3c = countries, year = as.integer(window)), m_self, "self")
  need_mirror <- m_self |> filter(iso3c %in% countries, year %in% window, status == "no_data") |>
    select(iso3c, year)
  mirror <- plan_profile_annual(need_mirror, read_manifest(PROFILE_ANNUAL_MIRROR_MANIFEST), "mirror")
  bind_rows(mutate(self, kind = "self"), mutate(mirror, kind = "mirror"))
}

run_profile_annual_download <- function(window = PROFILE_WINDOW, countries = NULL,
                                        reporters_per_call = 10L,
                                        call_budget = DAILY_CALL_BUDGET, dry_run = FALSE) {
  countries <- countries %||% use_iso3c
  window    <- as.integer(window)
  m_self <- read_manifest(PROFILE_ANNUAL_MANIFEST)
  m_mir  <- read_manifest(PROFILE_ANNUAL_MIRROR_MANIFEST)
  todo_self <- plan_profile_annual(expand_grid(iso3c = countries, year = window), m_self, "self")
  budget <- profile_budget(call_budget)
  n_batches <- ceiling(n_distinct(todo_self$iso3c) / reporters_per_call)
  cat(glue("\n=== PROFILES, STEP 1: ANNUAL DATA {min(window)}-{max(window)} ===\n",
           "Own reports to fetch: {nrow(todo_self)} country-years (~{n_batches} calls) | ",
           "partners' reports: for the country-years found without own reports | ",
           "Budget left today: {budget} of {call_budget} calls\n\n"))
  if (dry_run) return(invisible(todo_self))
  if (budget == 0) { cat("Today's call budget is spent; rerun tomorrow (UTC).\n"); return(invisible(NULL)) }
  state <- new_state(budget); stopped <- NULL

  # a. Own reports, reporters in batches, all window years per call
  batches <- split(unique(todo_self$iso3c), ceiling(seq_along(unique(todo_self$iso3c)) / reporters_per_call))
  for (b in batches) {
    cat(glue("Own reports: {paste(b, collapse = ' ')}\n\n"))
    calls0 <- state$calls
    res <- tryCatch(profile_fetch(list(reporters = b, partner = "World", freq = "A",
                                       periods = as.character(window), codes = "AG4",
                                       flows = c("import", "export")), state),
                    comtrade_stop = function(e) e)
    used <- state$calls - calls0
    keys <- todo_self |> filter(iso3c %in% b)
    if (inherits(res, "comtrade_stop")) {
      stopped <- conditionMessage(res)
      if (used > 0) {
        m_self <- upsert_manifest(m_self, manifest_row(keys$iso3c[1], keys$year[1], "interrupted",
                                                       calls = used, message = paste("stopped:", stopped)))
        write_manifest(m_self, PROFILE_ANNUAL_MANIFEST)
      }
      break
    }
    rows <- pmap(list(keys$iso3c, keys$year, seq_len(nrow(keys))), \(iso, yr, i) {
      calls <- if (i == 1) used else 0L          # a batch's calls are logged on its first row
      if (!res$ok) return(manifest_row(iso, yr, "error", calls = calls, http_status = res$status,
                                       message = res$msg))
      d <- if (is.null(res$data)) NULL else filter(res$data, reporter_iso == iso, ref_year == yr)
      if (is.null(d) || nrow(d) == 0) return(manifest_row(iso, yr, "no_data", n_rows = 0L, calls = calls,
                                                          http_status = 200L))
      write_rows(d, profile_annual_path("self", iso, yr))
      manifest_row(iso, yr, "ok", n_rows = nrow(d), calls = calls, http_status = 200L)
    }) |> list_rbind()
    m_self <- upsert_manifest(m_self, rows)
    write_manifest(m_self, PROFILE_ANNUAL_MANIFEST)
    cat(glue("  {sum(rows$status == 'ok')} with data, {sum(rows$status == 'no_data')} without | {used} calls\n\n"))
  }

  # b. Partners' reports for country-years without own reports
  if (is.null(stopped)) {
    need <- m_self |> filter(iso3c %in% countries, year %in% window, status == "no_data") |> select(iso3c, year)
    todo_mir <- plan_profile_annual(need, m_mir, "mirror")
    cat(glue("Partners' reports to fetch: {nrow(todo_mir)} country-years\n\n"))
    for (i in seq_len(nrow(todo_mir))) {
      iso <- todo_mir$iso3c[i]; yr <- todo_mir$year[i]
      calls0 <- state$calls
      res <- tryCatch(profile_fetch(list(reporters = NULL, partner = iso, freq = "A",
                                         periods = as.character(yr), codes = "AG4",
                                         flows = c("import", "export")), state),
                      comtrade_stop = function(e) e)
      used <- state$calls - calls0
      if (inherits(res, "comtrade_stop")) {
        stopped <- conditionMessage(res)
        if (used > 0) {
          m_mir <- upsert_manifest(m_mir, manifest_row(iso, yr, "interrupted", calls = used,
                                                       message = paste("stopped:", stopped)))
          write_manifest(m_mir, PROFILE_ANNUAL_MIRROR_MANIFEST)
        }
        break
      }
      d <- if (res$ok && !is.null(res$data)) filter(res$data, reporter_iso %in% setdiff(use_iso3c, iso)) else NULL
      row <- if (!res$ok) manifest_row(iso, yr, "error", calls = used, http_status = res$status, message = res$msg)
             else if (is.null(d) || nrow(d) == 0) manifest_row(iso, yr, "no_data", n_rows = 0L, calls = used, http_status = 200L)
             else { write_rows(d, profile_annual_path("mirror", iso, yr))
                    manifest_row(iso, yr, "ok", n_rows = nrow(d), calls = used, http_status = 200L) }
      cat(glue("Partners' reports: {iso} {yr}: {row$status}, {coalesce(row$n_rows, 0L)} rows, {used} calls\n\n"))
      m_mir <- upsert_manifest(m_mir, row)
      write_manifest(m_mir, PROFILE_ANNUAL_MIRROR_MANIFEST)
    }
  }

  left <- profile_annual_left(window, countries)
  cat(glue("\n=== STEP 1 SUMMARY: {state$calls} calls this run | {nrow(left)} country-years still to fetch ===\n\n"))
  if (!is.null(stopped)) cat(glue("Stopped early: {stopped}\nRerun to resume.\n\n"))
  invisible(left)
}

# -- Step 2: the profile list ---------------------------------------------------------

# Yearly values per country, flow and HS4 heading for the window: own report
# where the year has one, partners' reports otherwise
profile_annual_values <- function(window = PROFILE_WINDOW, countries = use_iso3c) {
  m_self <- read_manifest(PROFILE_ANNUAL_MANIFEST)
  m_mir  <- read_manifest(PROFILE_ANNUAL_MIRROR_MANIFEST)
  read_one <- function(path) read_csv(path, col_types = cols(.default = "c"), show_col_types = FALSE) |>
    transmute(reporter_iso, partner_iso, year = as.integer(ref_year), flow_desc,
              cmd_code, cmd_desc, value = as.numeric(primary_value))
  self_keys <- m_self |> filter(iso3c %in% countries, year %in% window, status == "ok")
  mir_keys  <- m_mir  |> filter(iso3c %in% countries, year %in% window, status == "ok") |>
    anti_join(self_keys, by = c("iso3c", "year"))
  self <- map2(self_keys$iso3c, self_keys$year, \(iso, yr) read_one(profile_annual_path("self", iso, yr)) |>
                 mutate(iso3c = iso, source = "self")) |> list_rbind()
  mirror <- map2(mir_keys$iso3c, mir_keys$year, \(iso, yr) read_one(profile_annual_path("mirror", iso, yr)) |>
                   mutate(iso3c = iso, source = "partners",
                          # partners' imports from the country are its exports, and the reverse
                          flow_desc = if_else(flow_desc == "Import", "Export", "Import"))) |> list_rbind()
  bind_rows(self, mirror) |>
    filter(nchar(cmd_code) == 4) |>
    group_by(iso3c, year, source, flow_desc, cmd_code) |>
    summarise(cmd_desc = first(cmd_desc), value = sum(value, na.rm = TRUE), .groups = "drop")
}

build_profiles <- function(window = PROFILE_WINDOW, top_n = PROFILE_TOP_N,
                           exclude_re = PROFILE_EXCLUDE_RE, rank_stat = PROFILE_RANK_STAT,
                           countries = use_iso3c, out = PROFILES_CSV, set_on = Sys.Date()) {
  stopifnot(rank_stat %in% c("median", "mean"))
  v <- profile_annual_values(window, countries) |> filter(!grepl(exclude_re, cmd_code))
  profile_id <- sprintf("%d-%d_%s_%s", min(window), max(window), rank_stat, format(set_on))
  years_used <- v |> group_by(iso3c, flow_desc) |>
    summarise(years_used = n_distinct(year),
              source = if (n_distinct(source) > 1) "mixed" else first(source), .groups = "drop")
  # one description per heading: the wording varies by HS edition and reporter,
  # so take the latest year's most common one
  descs <- v |> count(cmd_code, year, cmd_desc) |>
    arrange(cmd_code, desc(year), desc(n), cmd_desc) |>
    distinct(cmd_code, .keep_all = TRUE) |> select(cmd_code, cmd_desc)
  prof <- v |>
    select(iso3c, flow_desc, year, cmd_code, value) |>
    # a heading absent in one of the country-flow's years counts 0 for that year
    group_by(iso3c, flow_desc) |>
    complete(year, cmd_code, fill = list(value = 0)) |>
    group_by(iso3c, flow_desc, cmd_code) |>
    summarise(median_value_usd = median(value), mean_value_usd = mean(value), .groups = "drop") |>
    left_join(descs, by = "cmd_code") |>
    left_join(years_used, by = c("iso3c", "flow_desc")) |>
    mutate(rank_value = if (rank_stat == "median") median_value_usd else mean_value_usd) |>
    group_by(iso3c, flow_desc) |>
    mutate(share = mean_value_usd / sum(mean_value_usd)) |>
    arrange(desc(rank_value), desc(mean_value_usd), cmd_code, .by_group = TRUE) |>
    slice_head(n = top_n) |>
    mutate(rank = row_number(), cum_share = cumsum(share)) |>
    ungroup() |>
    transmute(profile_id, iso3c, flow_desc, rank, cmd_code, cmd_desc, median_value_usd,
              mean_value_usd, share, cum_share, source, years_used, rank_stat,
              window = sprintf("%d-%d", min(window), max(window)), set_on = format(set_on)) |>
    arrange(iso3c, flow_desc, rank)
  if (file.exists(out)) {   # keep the previous profile next to it
    old_id <- read_csv(out, col_types = cols(.default = "c"), show_col_types = FALSE)$profile_id[1]
    if (!identical(old_id, profile_id))
      file.copy(out, sub("\\.csv$", paste0("_", old_id, ".csv"), out), overwrite = TRUE)
  }
  dir.create(dirname(out), showWarnings = FALSE, recursive = TRUE)
  write_csv(prof, out)
  cat(glue("\nProfile {profile_id}: {n_distinct(prof$iso3c)} countries, ",
           "{n_distinct(prof$cmd_code)} distinct headings -> {out}\n",
           "Review it, then set PROFILE_APPROVED_ID <- \"{profile_id}\" in config.R.\n\n"))
  invisible(prof)
}

read_profiles <- function(path = PROFILES_CSV)
  read_csv(path, col_types = cols(.default = "c", rank = "i", median_value_usd = "d",
                                  mean_value_usd = "d", share = "d", cum_share = "d",
                                  years_used = "i"), show_col_types = FALSE)

profile_approved <- function(path = PROFILES_CSV) {
  file.exists(path) && !is.na(PROFILE_APPROVED_ID) &&
    identical(read_profiles(path)$profile_id[1], PROFILE_APPROVED_ID)
}

# -- Step 3: monthly series ----------------------------------------------------------

profile_codes <- function(profiles, iso)
  c(sort(unique(profiles$cmd_code[profiles$iso3c == iso])), "TOTAL")

# Country-years that need own-report and partner-report downloads, from the
# main download's manifest: own reports where it found monthly data; partners'
# reports where it found none or fewer than twelve months
profile_monthly_need <- function(countries, years) {
  main <- read_manifest(COMTRADE_MANIFEST) |>
    group_by(iso3c, year) |> slice_tail(n = 1) |> ungroup() |>
    filter(iso3c %in% countries, year %in% years)
  list(self   = main |> filter(status == "ok") |> select(iso3c, year),
       mirror = main |> filter(status != "ok" | (!is.na(n_months) & n_months < 12)) |> select(iso3c, year))
}

plan_profile_monthly <- function(need, manifest, kind, profile_id, now = Sys.time()) {
  recent_from <- as.integer(format(now, "%Y")) - REFRESH_RECENT_YEARS + 1L
  need |>
    left_join(select(manifest, iso3c, year, status, downloaded_at, source), by = c("iso3c", "year")) |>
    mutate(file_missing = !file.exists(profile_monthly_path(kind, iso3c, year)),
           age_days = as.numeric(difftime(now, downloaded_at, units = "days")),
           reason = case_when(
             is.na(status)                                       ~ "not attempted",
             status %in% c("error", "interrupted")               ~ "retry",
             source != profile_id                                ~ "new profile",
             status == "ok" & file_missing                       ~ "file missing",
             year >= recent_from & age_days > REFRESH_AFTER_DAYS ~ "refresh recent year",
             TRUE                                                ~ NA_character_)) |>
    filter(!is.na(reason)) |>
    mutate(kind = kind)
}

profile_monthly_left <- function(years = PROFILE_YEARS, countries = NULL, profiles = read_profiles()) {
  pid <- profiles$profile_id[1]
  countries <- intersect(countries %||% use_iso3c, unique(profiles$iso3c))
  need <- profile_monthly_need(countries, as.integer(years))
  bind_rows(
    plan_profile_monthly(need$self,   read_manifest(PROFILE_MANIFEST),        "self",   pid),
    plan_profile_monthly(need$mirror, read_manifest(PROFILE_MIRROR_MANIFEST), "mirror", pid))
}

run_profile_monthly_download <- function(years = PROFILE_YEARS, countries = NULL,
                                         call_budget = DAILY_CALL_BUDGET, dry_run = FALSE) {
  profiles <- read_profiles()
  pid <- profiles$profile_id[1]
  todo <- profile_monthly_left(years, countries, profiles) |>
    arrange(desc(year), desc(kind == "self"), iso3c)
  budget <- profile_budget(call_budget)
  cat(glue("\n=== PROFILES, STEP 3: MONTHLY SERIES, profile {pid} ===\n",
           "To download: {sum(todo$kind == 'self')} own-report and {sum(todo$kind == 'mirror')} ",
           "partner-report country-years (~{nrow(todo)} calls) | ",
           "Budget left today: {budget} of {call_budget} calls\n\n"))
  if (nrow(todo) > 0) print(count(todo, kind, reason), n = Inf)
  if (dry_run || nrow(todo) == 0) return(invisible(todo))
  if (!profile_approved()) {
    cat(glue("Profile {pid} is not approved: set PROFILE_APPROVED_ID in config.R after review.\n\n"))
    return(invisible(todo))
  }
  if (budget == 0) { cat("Today's call budget is spent; rerun tomorrow (UTC).\n"); return(invisible(todo)) }
  manifests <- list(self = read_manifest(PROFILE_MANIFEST), mirror = read_manifest(PROFILE_MIRROR_MANIFEST))
  state <- new_state(budget); stopped <- NULL

  for (i in seq_len(nrow(todo))) {
    iso <- todo$iso3c[i]; yr <- todo$year[i]; kind <- todo$kind[i]
    codes  <- profile_codes(profiles, iso)
    months <- sprintf("%d-%02d", yr, 1:12)
    spec <- if (kind == "self")
      list(reporters = iso, partner = "everything", freq = "M", periods = months, codes = codes)
    else
      list(reporters = NULL, partner = iso, freq = "M", periods = months, codes = codes)
    spec$flows <- c("import", "export")
    calls0 <- state$calls
    res <- tryCatch(profile_fetch(spec, state), comtrade_stop = function(e) e)
    used <- state$calls - calls0
    mpath <- profile_manifest_path("monthly", kind)
    if (inherits(res, "comtrade_stop")) {
      stopped <- conditionMessage(res)
      if (used > 0) {
        manifests[[kind]] <- upsert_manifest(manifests[[kind]], manifest_row(
          iso, yr, "interrupted", calls = used, message = paste("stopped:", stopped), source = pid))
        write_manifest(manifests[[kind]], mpath)
      }
      break
    }
    d <- NULL
    if (res$ok && !is.null(res$data)) {
      d <- res$data
      is_world <- d$partner_iso %in% "W00" | (if ("partner_code" %in% names(d)) d$partner_code %in% 0 else FALSE)
      d <- if (kind == "self") d[is_world | d$partner_iso %in% setdiff(use_iso3c, iso), , drop = FALSE]
           else d[d$reporter_iso %in% setdiff(use_iso3c, iso), , drop = FALSE]
    }
    prev <- todo$status[i]
    row <- if (!res$ok) {
      manifest_row(iso, yr, "error", calls = used, http_status = res$status, message = res$msg, source = pid)
    } else if (is.null(d) || nrow(d) == 0) {
      if (identical(prev, "ok") && identical(todo$source[i], pid))   # never replace data with nothing
        manifest_row(iso, yr, "ok", calls = used, http_status = 200L, source = pid,
                     message = "refresh returned no rows; previous file kept")
      else manifest_row(iso, yr, "no_data", n_rows = 0L, calls = used, http_status = 200L, source = pid)
    } else {
      write_rows(d, profile_monthly_path(kind, iso, yr))
      mo <- sort(unique(as.integer(d$ref_month)))
      manifest_row(iso, yr, "ok", n_rows = nrow(d), n_months = length(mo), max_month = max(mo),
                   calls = used, http_status = 200L, source = pid)
    }
    cat(glue("{kind} {iso} {yr} ({todo$reason[i]}): {row$status}, {coalesce(row$n_rows, 0L)} rows, ",
             "{coalesce(row$n_months, 0L)} months, {used} calls\n\n"))
    manifests[[kind]] <- upsert_manifest(manifests[[kind]], row)
    write_manifest(manifests[[kind]], mpath)
  }

  left <- profile_monthly_left(years, countries, profiles)
  cat(glue("\n=== STEP 3 SUMMARY: {state$calls} calls this run | {nrow(left)} country-years still to download ===\n\n"))
  if (!is.null(stopped)) cat(glue("Stopped early: {stopped}\nRerun to resume.\n\n"))
  invisible(left)
}
