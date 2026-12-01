# run_comtrade_profiles.R
# ------------------------------------------------------------------------------
# Top-ten import and export profiles (D-041), step by step. Run from the repo
# root (open the .Rproj).
#
# Source the whole file once a day until it reports nothing left. Every step
# resumes where the last run stopped and shares the main Comtrade download's
# daily budget, so don't run this and run_comtrade_update.R on the same day
# expecting both to finish.
#
#   PREVIEW_ONLY <- TRUE; source("run_comtrade_profiles.R")   # plan only, no calls
#
#   Step 1  annual all-heading data for PROFILE_WINDOW (~200 calls)
#   Step 2  the profile list, data/comtrade_profiles.csv, written once Step 1 is
#           complete. Review it, then set PROFILE_APPROVED_ID in config.R.
#   Step 3  monthly series with every partner for PROFILE_YEARS (~2,500 calls),
#           only for the approved profile
#
# Before a run: no other R session may be downloading (two runs at once
# overwrite each other's manifests).
# ------------------------------------------------------------------------------

if (!exists("PREVIEW_ONLY")) PREVIEW_ONLY <- FALSE

if (file.exists(".env")) readRenviron(".env")   # API key; never printed
source("config.R")
source("R/ingest_comtrade_profiles.R")          # defines the functions; downloads nothing

# -- Step 1: annual data for the profile window ----------------------------------
run_profile_annual_download(dry_run = PREVIEW_ONLY)

# -- Step 2: the profile list ---------------------------------------------------------
left_annual <- profile_annual_left()
if (nrow(left_annual) > 0) {
  message(sprintf("Step 2 waits: %d annual country-years still to fetch. Source this file again tomorrow (UTC).",
                  nrow(left_annual)))
} else if (!file.exists(PROFILES_CSV)) {
  if (!PREVIEW_ONLY) build_profiles()
} else {
  message("Profile list in place: ", read_profiles()$profile_id[1],
          if (profile_approved()) " (approved)" else " (waiting for review: set PROFILE_APPROVED_ID in config.R)")
}

# -- Step 3: monthly series for the approved profile -----------------------------------
if (file.exists(PROFILES_CSV)) {
  if (profile_approved() || PREVIEW_ONLY) {
    run_profile_monthly_download(dry_run = PREVIEW_ONLY || !profile_approved())
  } else {
    message("Step 3 waits for the profile review.")
  }
}

message("Profile run finished: ", format(Sys.time()))
