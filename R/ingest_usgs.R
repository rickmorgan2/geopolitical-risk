# ingest_usgs.R
#
# Bronze-layer ingest: USGS Mineral Commodity Summaries (MCS). Country-level
# production and reserves for the critical minerals in the crosswalk.
#
# -- Source --------------------------------------------------------------------
#   USGS National Minerals Information Center, published each January, through
#   ScienceBase (sbtools). Editions in USGS_MCS_EDITIONS; editions not yet
#   published are skipped. Downloads are cached in USGS_RAW_DIR.
#     MCS 2022-2024  one CSV per commodity (world production and reserves)
#     MCS 2025       one wide CSV for all commodities
#     MCS 2026+      one long CSV for all commodities
#   Each edition gives two years of production (the later one estimated) and
#   current reserves. Where editions overlap, the latest edition wins.
#
# -- One measure per mineral ---------------------------------------------------
#   USGS tables carry several production lines for some minerals: mine and
#   refinery copper, platinum and palladium, ilmenite and rutile, and in MCS
#   2026 a rounded copy of every line. MINERAL_KEYS fixes which line counts:
#   mine production by default, smelter or refinery production where that is
#   what USGS reports for the mineral. Rounded copies are dropped. For
#   platinum-group metals (platinum + palladium) and titanium mineral
#   concentrates (ilmenite + rutile) the parts are summed.
#
# -- Output tables -------------------------------------------------------------
#   bronze.usgs_production   iso3c, country_raw, usgs_commodity, comtrade_commodity,
#                            mcs_edition, year, production, unit, measure, is_estimate
#   bronze.usgs_reserves     iso3c, country_raw, usgs_commodity, comtrade_commodity,
#                            mcs_edition, reserves, unit, measure
#
# Expects: `con` and config.R values (USGS_RAW_DIR, USGS_MCS_EDITIONS).

library(DBI)
library(sbtools)
library(readr)
library(dplyr)
library(tidyr)
library(stringr)
library(purrr)
library(glue)

if (!exists("con")) stop("No DB connection. Run via run_pipeline.R")
if (!exists("USGS_RAW_DIR"))      USGS_RAW_DIR      <- "data/raw_usgs"
if (!exists("USGS_MCS_EDITIONS")) USGS_MCS_EDITIONS <- 2022:as.integer(format(Sys.Date(), "%Y"))

RAW_DIR <- USGS_RAW_DIR
dir.create(RAW_DIR, showWarnings = FALSE, recursive = TRUE)

# -- Minerals ------------------------------------------------------------------
# usgs_commodity: the key written to bronze. name_re: matches the USGS commodity
# name or item title (upper case). measure_pref: production lines to keep, in
# order of preference ("||" separates alternatives; the first one present in an
# edition wins). measure_excl: lines never kept. additive: sum the kept lines.
MINERAL_KEYS <- tribble(
  ~usgs_commodity,         ~name_re,                          ~measure_pref,                                     ~measure_excl,                         ~additive,
  "ALUMINUM",              "\\bALUMINUM\\b",                  "smelter production",                              NA,                                    FALSE,
  "ANTIMONY",              "\\bANTIMONY\\b",                  "mine production",                                 NA,                                    FALSE,
  "ARSENIC",               "\\bARSENIC\\b",                   "arsenic trioxide||production",                    NA,                                    FALSE,
  "BARITE",                "\\bBARITE\\b",                    "mine production",                                 NA,                                    FALSE,
  "BERYLLIUM",             "\\bBERYLLIUM\\b",                 "mine production",                                 NA,                                    FALSE,
  "BISMUTH",               "\\bBISMUTH\\b",                   "refinery production||mine production",            NA,                                    FALSE,
  "CHROMIUM",              "\\bCHROMIUM\\b",                  "mine production",                                 NA,                                    FALSE,
  "COBALT",                "\\bCOBALT\\b",                    "mine production",                                 "refinery",                            FALSE,
  "COPPER",                "\\bCOPPER\\b",                    "mine production",                                 "refinery",                            FALSE,
  "FLUORSPAR",             "\\bFLUORSPAR\\b",                 "mine production",                                 NA,                                    FALSE,
  "GOLD",                  "\\bGOLD\\b",                      "mine production",                                 NA,                                    FALSE,
  "GRAPHITE",              "\\bGRAPHITE\\b",                  "mine production",                                 NA,                                    FALSE,
  "LEAD",                  "\\bLEAD\\b",                      "mine production",                                 "refinery",                            FALSE,
  "LITHIUM",               "\\bLITHIUM\\b",                   "mine production",                                 NA,                                    FALSE,
  "MAGNESIUM COMPOUNDS",   "\\bMAGNESIUM COMPOUNDS\\b",       "mine production",                                 NA,                                    FALSE,
  "MAGNESIUM METAL",       "\\bMAGNESIUM METAL\\b",           "smelter production||production",                  NA,                                    FALSE,
  "MANGANESE",             "\\bMANGANESE\\b",                 "mine production",                                 NA,                                    FALSE,
  "NICKEL",                "\\bNICKEL\\b",                    "mine production",                                 "refinery",                            FALSE,
  "PLATINUM-GROUP METALS", "\\bPLATINUM\\b|\\bPALLADIUM\\b",  "mine production.*(platinum|palladium)",          "platinum-group",                      TRUE,
  "RARE EARTHS",           "\\bRARE EARTHS\\b",               "mine production",                                 NA,                                    FALSE,
  "SILVER",                "\\bSILVER\\b",                    "mine production",                                 NA,                                    FALSE,
  "TANTALUM",              "\\bTANTALUM\\b",                  "mine production",                                 NA,                                    FALSE,
  "TELLURIUM",             "\\bTELLURIUM\\b",                 "^refinery production$||refinery production",      NA,                                    FALSE,
  "TIN",                   "\\bTIN\\b",                       "mine production",                                 "refinery|smelter",                    FALSE,
  "TITANIUM",              "\\bTITANIUM\\b",                  "ilmen|rutile",                                    "ilmenite and rutile|sponge|pigment",  TRUE,
  "TUNGSTEN",              "\\bTUNGSTEN\\b",                  "mine production",                                 NA,                                    FALSE,
  "ZINC",                  "\\bZINC\\b",                      "mine production",                                 "refinery|smelter",                    FALSE,
  "ZIRCONIUM AND HAFNIUM", "\\bZIRCONIUM\\b",                 "zirconium mineral concentrates||mine production", NA,                                    FALSE
)

# Crosswalk commodity name -> USGS key. NA = no MCS equivalent (manufactured).
MINERAL_CROSSWALK <- tribble(
  ~comtrade_name,       ~usgs_name,
  "aluminum",           "ALUMINUM",
  "antimony",           "ANTIMONY",
  "arsenic sulfide",    "ARSENIC",
  "barium",             "BARITE",
  "beryllium",          "BERYLLIUM",
  "bismuth",            "BISMUTH",
  "borotellurate",      "TELLURIUM",
  "cerium",             "RARE EARTHS",
  "cermets",            NA_character_,      # manufactured product
  "chromium",           "CHROMIUM",
  "cobalt",             "COBALT",
  "copper",             "COPPER",
  "ferrocerium",        NA_character_,      # manufactured product
  "ferromanganese",     "MANGANESE",
  "fluorine",           "FLUORSPAR",
  "fluorspar",          "FLUORSPAR",
  "gold",               "GOLD",
  "graphite",           "GRAPHITE",
  "lead",               "LEAD",
  "lithium",            "LITHIUM",
  "magnesite",          "MAGNESIUM COMPOUNDS",
  "magnesium",          "MAGNESIUM METAL",
  "magnesium sulfate",  "MAGNESIUM COMPOUNDS",
  "manganese",          "MANGANESE",
  "nickel",             "NICKEL",
  "platinum",           "PLATINUM-GROUP METALS",
  "silver",             "SILVER",
  "tantalum",           "TANTALUM",
  "tin",                "TIN",
  "titanium",           "TITANIUM",
  "tungsten",           "TUNGSTEN",
  "zinc",               "ZINC",
  "zirconium",          "ZIRCONIUM AND HAFNIUM"
)

# -- Helpers -------------------------------------------------------------------

utf8_safe <- function(x) iconv(x, from = "UTF-8", to = "UTF-8", sub = "?")

# First MINERAL_KEYS entry whose name pattern matches; NA when none does
key_for_name <- function(name) {
  up <- str_to_upper(utf8_safe(name))
  vapply(up, \(u) {
    if (is.na(u)) return(NA_character_)
    hit <- MINERAL_KEYS$usgs_commodity[str_detect(u, MINERAL_KEYS$name_re)]
    if (length(hit) == 0) NA_character_ else hit[1]
  }, character(1), USE.NAMES = FALSE)
}

clean_num <- function(x) {
  s <- str_remove_all(coalesce(x, ""), "[,\\s]")
  s[s %in% c("", "W", "NA", "XX", "-", "--", "—")] <- NA_character_
  suppressWarnings(as.numeric(s))
}

# Unit token in old per-commodity column names (Prod_kt_2022, Reserves_t)
unit_from_token <- function(tok) {
  map <- c(t = "metric tons", kt = "thousand metric tons", kg = "kilograms",
           mt = "metric tons", mmt = "million metric tons")
  out <- unname(map[str_to_lower(tok)])
  ifelse(is.na(out), tok, out)
}

# Find the MCS Data Release parent item for one edition
find_mcs_edition <- function(year) {
  query_text <- glue("Mineral Commodity Summaries {year} Data Release")
  message(sprintf("  Searching ScienceBase: '%s'", query_text))
  results <- tryCatch(query_sb_text(query_text, limit = 100),
                      error = \(e) { warning(glue("SB query failed [{year}]: {e$message}")); NULL })
  if (is.null(results) || length(results) == 0) return(NULL)
  # Parent titles: "Mineral Commodity Summaries 2022 Data Release" (2022+) or
  # "U.S. Geological Survey Mineral Commodity Summaries 2020 Data Release".
  # Commodity items ("... 2024 - COBALT Data Release") have text in between.
  matched <- keep(results, \(item) str_detect(str_to_lower(item$title),
                                              glue("mineral commodity summar.*{year}\\s+data release")))
  if (length(matched) == 0) {
    message(glue("  No MCS {year} parent item on ScienceBase (not yet published?)"))
    return(NULL)
  }
  message(sprintf("  Found: '%s' [%s]", matched[[1]]$title, matched[[1]]$id))
  matched[[1]]
}

# Download a file to the cache (sbtools first, direct URL as fallback)
download_csv_cached <- function(item_id, fname, url, dest_dir) {
  dest_path <- file.path(dest_dir, fname)
  if (file.exists(dest_path)) return(dest_path)
  result <- tryCatch(item_file_download(item_id, names = fname, destinations = dest_path),
                     error = \(e) { warning(glue("item_file_download failed: {e$message}")); NULL })
  Sys.sleep(0.3)
  if (!is.null(result) && file.exists(dest_path)) return(dest_path)
  tryCatch({ download.file(url, dest_path, mode = "wb", quiet = TRUE); dest_path },
           error = \(e) { warning(glue("Direct download failed [{fname}]: {e$message}")); NULL })
}

# -- Parsers: every format -> one long table -----------------------------------
# Columns: country_raw, name, mcs_edition, stat ("production" / "reserves"),
#          year (NA for reserves), value, unit, measure, is_estimate

# MCS 2022-2024: one file per commodity.
#   Source, Country, Type, Prod_t_2021, Prod_t_est_2022, Prod_notes, Reserves_t, ...
#   The unit is in the column name (t, kt, kg); the production line in Type.
parse_mcs_per_commodity <- function(csv_path, name, mcs_edition) {
  raw <- tryCatch(read_csv(csv_path, col_types = cols(.default = "c"), show_col_types = FALSE),
                  error = \(e) { warning(glue("Parse failed [{csv_path}]: {e$message}")); NULL })
  if (is.null(raw) || nrow(raw) == 0) return(NULL)
  raw <- raw |> select(-matches("^\\.\\.\\.\\d+$"))
  country_col <- names(raw)[str_detect(str_to_lower(names(raw)), "country")][1]
  if (is.na(country_col)) return(NULL)
  measure <- if ("Type" %in% names(raw)) utf8_safe(str_trim(raw$Type)) else "mine production"
  rows <- tibble(country_raw = raw[[country_col]], measure = measure) |>
    bind_cols(raw |> select(matches("^(Prod|Reserves)_", ignore.case = TRUE)))
  rows <- rows |> filter(!is.na(country_raw), country_raw != "")

  prod_cols <- names(rows)[str_detect(names(rows), regex("^Prod_[a-z]+_.*20[0-9]{2}", ignore_case = TRUE))]
  prod <- NULL
  if (length(prod_cols) > 0) {
    prod <- rows |>
      select(country_raw, measure, all_of(prod_cols)) |>
      pivot_longer(all_of(prod_cols), names_to = "col", values_to = "value_raw") |>
      transmute(country_raw, name = name, mcs_edition = as.integer(mcs_edition),
                stat = "production",
                year = as.integer(str_extract(col, "20[0-9]{2}")),
                value = clean_num(value_raw),
                unit = unit_from_token(str_match(col, regex("^Prod_([a-z]+)_", ignore_case = TRUE))[, 2]),
                measure,
                is_estimate = str_detect(col, regex("_est_", ignore_case = TRUE)))
  }
  res_col <- names(rows)[str_detect(names(rows), regex("^Reserves_[a-z]+$", ignore_case = TRUE))][1]
  res <- NULL
  if (!is.na(res_col)) {
    res <- rows |>
      transmute(country_raw, name = name, mcs_edition = as.integer(mcs_edition),
                stat = "reserves", year = NA_integer_,
                value = clean_num(.data[[res_col]]),
                unit = unit_from_token(str_match(res_col, regex("^Reserves_([a-z]+)$", ignore_case = TRUE))[, 2]),
                measure, is_estimate = FALSE)
  }
  bind_rows(prod, res)
}

# MCS 2025: one wide file.
#   SOURCE, COMMODITY, COUNTRY, TYPE, UNIT_MEAS, PROD_2023, PROD_EST_ 2024,
#   PROD_NOTES, CAP_..., RESERVES_2024, RESERVE_NOTES
parse_mcs2025 <- function(csv_path, mcs_edition) {
  raw <- tryCatch(read_csv(csv_path, col_types = cols(.default = "c"), show_col_types = FALSE),
                  error = \(e) { warning(glue("Parse failed [{csv_path}]: {e$message}")); NULL })
  if (is.null(raw) || nrow(raw) == 0) return(NULL)
  names(raw) <- str_replace_all(names(raw), "\\s+", "_")
  raw <- raw |> mutate(COMMODITY = utf8_safe(COMMODITY), TYPE = utf8_safe(TYPE))
  prod_cols <- names(raw)[str_detect(names(raw), regex("^PROD(_EST)?_+20[0-9]{2}$", ignore_case = TRUE))]
  prod <- raw |>
    select(country_raw = COUNTRY, name = COMMODITY, measure = TYPE, unit = UNIT_MEAS, all_of(prod_cols)) |>
    pivot_longer(all_of(prod_cols), names_to = "col", values_to = "value_raw") |>
    transmute(country_raw, name, mcs_edition = as.integer(mcs_edition), stat = "production",
              year = as.integer(str_extract(col, "20[0-9]{2}")), value = clean_num(value_raw),
              unit, measure, is_estimate = str_detect(col, regex("EST", ignore_case = TRUE)))
  res_col <- names(raw)[str_detect(names(raw), regex("^RESERVES?_20[0-9]{2}$", ignore_case = TRUE))][1]
  res <- NULL
  if (!is.na(res_col)) {
    res <- raw |>
      transmute(country_raw = COUNTRY, name = COMMODITY, mcs_edition = as.integer(mcs_edition),
                stat = "reserves", year = NA_integer_, value = clean_num(.data[[res_col]]),
                unit = UNIT_MEAS, measure = TYPE, is_estimate = FALSE)
  }
  bind_rows(prod, res)
}

# MCS 2026 and later: one long file.
#   MCS chapter, Section, Commodity, Country, Statistics, Statistics_detail,
#   Unit, Year, Value, Notes. World tables: Section contains "World".
parse_mcs2026 <- function(csv_path, mcs_edition) {
  raw <- tryCatch(read_csv(csv_path, col_types = cols(.default = "c"), show_col_types = FALSE),
                  error = \(e) { warning(glue("Parse failed [{csv_path}]: {e$message}")); NULL })
  if (is.null(raw) || nrow(raw) == 0) return(NULL)
  raw |>
    mutate(Section = utf8_safe(Section), Commodity = utf8_safe(Commodity),
           Statistics = utf8_safe(Statistics), Statistics_detail = utf8_safe(Statistics_detail)) |>
    filter(str_detect(Section, regex("world", ignore_case = TRUE)),
           str_detect(Statistics, regex("^(production|reserves?)", ignore_case = TRUE))) |>
    transmute(country_raw = Country, name = Commodity, mcs_edition = as.integer(mcs_edition),
              stat = if_else(str_detect(Statistics, regex("^reserve", ignore_case = TRUE)),
                             "reserves", "production"),
              year = suppressWarnings(as.integer(str_extract(Year, "20[0-9]{2}"))),
              value = clean_num(Value), unit = Unit,
              measure = coalesce(Statistics_detail, Statistics),
              is_estimate = str_detect(coalesce(Statistics_detail, ""), regex("estimat", ignore_case = TRUE)))
}

# Keep the production lines MINERAL_KEYS names for each mineral (see header)
select_measures <- function(df) {
  df <- df |>
    left_join(MINERAL_KEYS |> select(usgs_commodity, measure_pref, measure_excl, additive),
              by = "usgs_commodity") |>
    mutate(m = str_to_lower(coalesce(measure, ""))) |>
    filter(!str_detect(m, "rounded"),
           is.na(measure_excl) | !str_detect(m, coalesce(measure_excl, "$^")))
  prod <- df |> filter(stat == "production") |>
    group_by(usgs_commodity, mcs_edition) |>
    group_modify(\(d, g) {
      for (p in strsplit(d$measure_pref[1], "||", fixed = TRUE)[[1]]) {
        hit <- str_detect(d$m, p)
        if (any(hit)) return(d[hit, ])
      }
      d[0, ]
    }) |>
    ungroup()
  bind_rows(prod, df |> filter(stat == "reserves")) |> select(-m, -measure_pref, -measure_excl)
}

# Normalize country names before the ISO3 lookup: re-encode strings that are not
# valid UTF-8 (a garbled Cote d'Ivoire in MCS 2026), turn non-breaking spaces
# into spaces (MCS 2026 writes "United<U+00A0>States") and squish whitespace
normalize_country <- function(x) {
  y <- ifelse(validUTF8(x), x, iconv(x, from = "latin1", to = "UTF-8", sub = "byte"))
  str_squish(gsub(" ", " ", y, fixed = TRUE))
}

# USGS uses natural-language country names, often differing from ISO standards.
# This covers the most common USGS naming quirks for mineral-producing countries.
# Extend as needed when spot-checking output.
USGS_COUNTRY_MAP <- c(
  "United States"                     = "USA",
  "China"                             = "CHN",
  "Congo (Kinshasa)"                  = "COD",
  "Congo, Democratic Republic of the" = "COD",
  "Russia"                            = "RUS",
  "Australia"                         = "AUS",
  "Chile"                             = "CHL",
  "Peru"                              = "PER",
  "South Africa"                      = "ZAF",
  "Indonesia"                         = "IDN",
  "Philippines"                       = "PHL",
  "Brazil"                            = "BRA",
  "India"                             = "IND",
  "Canada"                            = "CAN",
  "Kazakhstan"                        = "KAZ",
  "Mexico"                            = "MEX",
  "Papua New Guinea"                  = "PNG",
  "Argentina"                         = "ARG",
  "Bolivia"                           = "BOL",
  "Zimbabwe"                          = "ZWE",
  "Zambia"                            = "ZMB",
  "Ghana"                             = "GHA",
  "Turkey"                            = "TUR",
  "Türkiye"                           = "TUR",
  "Korea, Republic of"                = "KOR",
  "Korea, South"                      = "KOR",
  "Iran"                              = "IRN",
  "Myanmar"                           = "MMR",
  "Burma"                             = "MMR",
  "Morocco"                           = "MAR",
  "Portugal"                          = "PRT",
  "Spain"                             = "ESP",
  "Germany"                           = "DEU",
  "United Kingdom"                    = "GBR",
  "Japan"                             = "JPN",
  "France"                            = "FRA",
  "Finland"                           = "FIN",
  "Norway"                            = "NOR",
  "Sweden"                            = "SWE",
  "Mozambique"                        = "MOZ",
  "Madagascar"                        = "MDG",
  "Mali"                              = "MLI",
  "Namibia"                           = "NAM",
  "Tanzania"                          = "TZA",
  "Ethiopia"                          = "ETH",
  "Nigeria"                           = "NGA",
  "Sudan"                             = "SDN",
  "Thailand"                          = "THA",
  "Vietnam"                           = "VNM",
  "Viet Nam"                          = "VNM",
  "Malaysia"                          = "MYS",
  "Laos"                              = "LAO",
  "Pakistan"                          = "PAK",
  "Kyrgyzstan"                        = "KGZ",
  "Tajikistan"                        = "TJK",
  "Uzbekistan"                        = "UZB",
  "Ukraine"                           = "UKR",
  "Serbia"                            = "SRB",
  "Czech Republic"                    = "CZE",
  "Czechia"                           = "CZE",
  "Slovakia"                          = "SVK",
  "Hungary"                           = "HUN",
  "Austria"                           = "AUT",
  "Belgium"                           = "BEL",
  "Netherlands"                       = "NLD",
  "Switzerland"                       = "CHE",
  "Poland"                            = "POL",
  "Romania"                           = "ROU",
  "Bulgaria"                          = "BGR",
  "Greece"                            = "GRC",
  "New Caledonia"                     = NA_character_,  # territory, not sovereign
  "United Arab Emirates"              = "ARE",
  "Saudi Arabia"                      = "SAU",
  "Egypt"                             = "EGY",
  "Algeria"                           = "DZA",
  "Tunisia"                           = "TUN",
  "Senegal"                           = "SEN",
  "Cameroon"                          = "CMR",
  "Gabon"                             = "GAB",
  "Botswana"                          = "BWA",
  "Burkina Faso"                      = "BFA",
  "Côte d'Ivoire"                     = "CIV",
  "Cote d'Ivoire"                     = "CIV",
  "Côte d’Ivoire"             = "CIV",  # right-single-quote variant
  "C\xf4te d\x92Ivoire"              = "CIV",  # windows-1252 mojibake
  "C�TE d�IVOIRE"            = "CIV",  # replacement-char mojibake
  "C�TE d�ivoire"             = "CIV",
  "Colombia"                          = "COL",
  "Venezuela"                         = "VEN",
  "Ecuador"                           = "ECU",
  "Cuba"                              = "CUB",
  "Guatemala"                         = "GTM",
  "Honduras"                          = "HND",
  "Nicaragua"                         = "NIC",
  "Dominican Republic"                = "DOM",
  "Greenland"                         = NA_character_,  # territory, not sovereign
  # MCS 2026 additions
  "New Caledonia (overseas territory of France)" = NA_character_,  # territory, not sovereign
  "Korea, North"                      = "PRK",
  "Rwanda"                            = "RWA",
  "Russia (recoverable)"              = "RUS",  # footnote artifact
  "Russiae"                           = "RUS",  # typo/footnote artifact
  "Mongolia"                          = "MNG",
  "Bahrain"                           = "BHR",
  "Iceland"                           = "ISL",
  "Uganda"                            = "UGA",
  "Sri Lanka"                         = "LKA",
  "Israel"                            = "ISR",
  "Kenya"                             = "KEN",
  "Sierra Leone"                      = "SLE",
  "Other countries"                   = NA_character_,
  "Other"                             = NA_character_
)

# ISO3 lookup: the map above first, then countrycode for names it lacks.
# Names mapped to NA on purpose (territories, "Other countries") stay NA.
map_usgs_country <- function(x) {
  norm <- normalize_country(x)
  iso  <- coalesce(unname(USGS_COUNTRY_MAP[x]), unname(USGS_COUNTRY_MAP[norm]))
  on_purpose <- x %in% names(USGS_COUNTRY_MAP) | norm %in% names(USGS_COUNTRY_MAP)
  need <- is.na(iso) & !on_purpose &
    !str_detect(str_to_lower(coalesce(norm, "")), "other|total|world|undistrib")
  if (any(need) && requireNamespace("countrycode", quietly = TRUE)) {
    plain <- str_remove(norm[need], "\\s*\\(.*\\)\\s*$")
    iso[need] <- suppressWarnings(countrycode::countrycode(plain, "country.name", "iso3c"))
  }
  iso
}

# -- Fetch every edition ---------------------------------------------------------

message(glue("--- USGS MCS: editions {min(USGS_MCS_EDITIONS)}-{max(USGS_MCS_EDITIONS)} via sbtools ---"))
message(glue("  {nrow(MINERAL_KEYS)} minerals"))

parsed <- list()

for (yr in USGS_MCS_EDITIONS) {
  edition_item <- find_mcs_edition(yr)
  if (is.null(edition_item)) next

  # limit: the default returns only the first 20 of ~90 commodity items
  children_raw <- tryCatch(item_list_children(edition_item$id, limit = 1000),
                           error = \(e) { warning(glue("item_list_children failed [{yr}]: {e$message}")); NULL })
  if (is.null(children_raw) || length(children_raw) == 0) {
    warning(glue("  MCS {yr}: no children found")); next
  }

  if (yr <= 2024) {
    # -- One item per commodity (MCS 2022-2024) --------------------------------
    children <- tibble(item_id = map_chr(children_raw, "id"),
                       title   = map_chr(children_raw, "title")) |>
      filter(!str_detect(str_to_lower(title),
                         "salient|industry trend|statistic|overview|appendix|revision")) |>
      mutate(usgs_commodity = key_for_name(title)) |>
      filter(!is.na(usgs_commodity))
    message(glue("  MCS {yr}: {length(children_raw)} items, {nrow(children)} for {n_distinct(children$usgs_commodity)} minerals"))

    for (i in seq_len(nrow(children))) {
      files <- tryCatch(item_list_files(children$item_id[i]),
                        error = \(e) { warning(glue("item_list_files failed [{children$item_id[i]}]: {e$message}")); NULL })
      if (is.null(files) || nrow(files) == 0) next
      csv_files <- files |>
        filter(str_detect(str_to_lower(fname), "\\.csv$"),
               !str_detect(str_to_lower(fname), "salient|us-|_us_|usstat|trend|industry"))
      if (nrow(csv_files) == 0) next
      target <- csv_files |> arrange(desc(str_detect(str_to_lower(fname), "world"))) |> slice(1)
      path <- download_csv_cached(children$item_id[i], target$fname, target$url, RAW_DIR)
      if (is.null(path)) next
      parsed[[paste(yr, children$item_id[i])]] <- tryCatch(
        parse_mcs_per_commodity(path, children$usgs_commodity[i], yr),
        error = \(e) { warning(glue("  {basename(path)} not parsed: {e$message}")); NULL })
    }

  } else {
    # -- One file for all commodities (MCS 2025 on) -----------------------------
    # The edition also lists ~90 single-commodity items with their own CSVs, so
    # pick the file by name: MCS2025_World_Data.csv, MCS2026_Commodities_Data.csv
    candidates <- keep(children_raw, \(ch) str_detect(str_to_lower(ch$title),
      "world production|world.*data|commodit.*data"))
    hit <- NULL
    for (ch in candidates) {
      files <- tryCatch(item_list_files(ch$id),
                        error = \(e) { warning(glue("item_list_files failed [{ch$id}]: {e$message}")); NULL })
      if (is.null(files) || nrow(files) == 0) next
      csv_file <- files |>
        filter(str_detect(str_to_lower(fname), "^mcs\\d{4}_(world|commodities)_data\\.csv$")) |>
        slice(1)
      if (nrow(csv_file) == 1) { hit <- list(id = ch$id, file = csv_file); break }
    }
    if (is.null(hit)) {
      warning(glue("  MCS {yr}: no MCS{yr}_World_Data / _Commodities_Data CSV found; edition skipped")); next
    }
    path <- download_csv_cached(hit$id, hit$file$fname, hit$file$url, RAW_DIR)
    if (is.null(path)) next
    out <- tryCatch(if (yr == 2025) parse_mcs2025(path, yr) else parse_mcs2026(path, yr),
                    error = \(e) { warning(glue("  MCS {yr}: {basename(path)} not parsed: {e$message}")); NULL })
    if (is.null(out)) next
    parsed[[as.character(yr)]] <- out
    message(glue("  MCS {yr}: {basename(path)}, {nrow(out)} rows"))
  }
}

if (length(parsed) == 0) stop("No USGS data retrieved -- check ScienceBase connectivity")

# -- Select one measure per mineral and map countries ------------------------------

long <- list_rbind(parsed) |>
  mutate(usgs_commodity = coalesce(
           if_else(name %in% MINERAL_KEYS$usgs_commodity, name, NA_character_),
           key_for_name(name))) |>
  filter(!is.na(usgs_commodity), !is.na(value)) |>
  select_measures() |>
  mutate(iso3c = map_usgs_country(country_raw),
         # Unit labels the source gets wrong (the values are right):
         # - MCS 2025 labels titanium concentrates "metric tons", but the values
         #   are thousand metric tons: for 2024, the year MCS 2025 and 2026
         #   share, rutile reads 200 / 200 (AUS), 100 / 102 (ZAF), 8 / 9 (MOZ),
         #   and MCS 2026 says thousand metric tons.
         # - The per-commodity chromium files (MCS 2023-2024) label chromite
         #   "metric tons" (Prod_t_ columns), but South Africa's 18,000-18,600
         #   is thousand metric tons: MCS 2025 gives 19,700 thousand metric tons
         #   for 2023.
         unit = case_when(
           usgs_commodity == "TITANIUM" & mcs_edition == 2025L ~ "thousand metric tons",
           usgs_commodity == "CHROMIUM" & mcs_edition <= 2024L ~ "thousand metric tons",
           TRUE ~ unit))

# A mineral whose unit label changes between editions needs a look: report it
unit_changes <- long |> filter(stat == "production") |>
  distinct(usgs_commodity, mcs_edition, unit) |>
  group_by(usgs_commodity) |> filter(n_distinct(unit) > 1) |> ungroup()
if (nrow(unit_changes) > 0) {
  message("  CHECK: unit labels differ between editions (values may need a fix):")
  print(unit_changes |> arrange(usgs_commodity, mcs_edition), n = 50)
}

unmapped <- long |>
  filter(is.na(iso3c),
         !str_detect(str_to_lower(normalize_country(country_raw)), "other|total|world|undistrib")) |>
  distinct(country_raw) |> pull()
if (length(unmapped) > 0)
  message("  Unmapped country names (dropped; add to USGS_COUNTRY_MAP if needed): ",
          paste(unmapped, collapse = " | "))

if (!exists("COUNTRY_FRAME"))
  COUNTRY_FRAME <- dbReadTable(con, DBI::Id(schema = "bronze", table = "country_frame"))
valid_iso3c <- COUNTRY_FRAME$iso3c
dropped <- sort(setdiff(unique(na.omit(long$iso3c)), valid_iso3c))
if (length(dropped) > 0)
  message(sprintf("  %d iso3c(s) not in the country frame (dropped): %s",
                  length(dropped), paste(dropped, collapse = ", ")))
long <- long |> filter(iso3c %in% valid_iso3c)

comtrade_names <- MINERAL_CROSSWALK |>
  filter(!is.na(usgs_name)) |>
  group_by(usgs_name) |>
  summarise(comtrade_commodity = paste(sort(unique(comtrade_name)), collapse = "; "), .groups = "drop")

# Production: additive minerals sum their lines; the rest keep one line per
# country and year (the shortest measure text, i.e. the plain line). Then the
# latest edition wins for each country, mineral and year.
production_final <- long |>
  filter(stat == "production", !is.na(year)) |>
  distinct(iso3c, usgs_commodity, mcs_edition, year, measure, .keep_all = TRUE) |>
  group_by(iso3c, usgs_commodity, mcs_edition, year) |>
  summarise(
    country_raw = first(country_raw),
    production  = if (first(additive)) sum(value) else value[which.min(nchar(measure))],
    unit        = if (first(additive)) first(unit) else unit[which.min(nchar(measure))],
    measure     = if (first(additive)) paste(sort(unique(measure)), collapse = " + ")
                  else measure[which.min(nchar(measure))],
    is_estimate = any(is_estimate),
    .groups = "drop") |>
  group_by(iso3c, usgs_commodity, year) |>
  slice_max(mcs_edition, n = 1, with_ties = FALSE) |>
  ungroup() |>
  left_join(comtrade_names, by = c("usgs_commodity" = "usgs_name")) |>
  select(iso3c, country_raw, usgs_commodity, comtrade_commodity, mcs_edition, year,
         production, unit, measure, is_estimate) |>
  arrange(usgs_commodity, iso3c, year)

# Reserves: titanium sums ilmenite and rutile; for the rest the largest value
# per country (platinum-group reserves are reported once, on the platinum
# line). The latest edition wins.
reserves_final <- long |>
  filter(stat == "reserves") |>
  distinct(iso3c, usgs_commodity, mcs_edition, measure, .keep_all = TRUE) |>
  group_by(iso3c, usgs_commodity, mcs_edition) |>
  summarise(
    country_raw = first(country_raw),
    reserves    = if (first(usgs_commodity) == "TITANIUM") sum(value) else max(value),
    unit        = first(unit),
    measure     = paste(sort(unique(measure)), collapse = " + "),
    .groups = "drop") |>
  group_by(iso3c, usgs_commodity) |>
  slice_max(mcs_edition, n = 1, with_ties = FALSE) |>
  ungroup() |>
  left_join(comtrade_names, by = c("usgs_commodity" = "usgs_name")) |>
  select(iso3c, country_raw, usgs_commodity, comtrade_commodity, mcs_edition,
         reserves, unit, measure) |>
  arrange(usgs_commodity, iso3c)

write_bronze(production_final, "usgs_production", con)
write_bronze(reserves_final,   "usgs_reserves",   con)

# -- Summary -------------------------------------------------------------------

message("--- USGS MCS ingest complete ---")
message(sprintf("  Production: %d rows | %d minerals | %d countries | years %d-%d",
                nrow(production_final), n_distinct(production_final$usgs_commodity),
                n_distinct(production_final$iso3c),
                min(production_final$year), max(production_final$year)))
message(sprintf("  Reserves: %d rows | %d minerals | %d countries",
                nrow(reserves_final), n_distinct(reserves_final$usgs_commodity),
                n_distinct(reserves_final$iso3c)))
missing_keys <- setdiff(MINERAL_KEYS$usgs_commodity, production_final$usgs_commodity)
if (length(missing_keys) > 0)
  message("  Minerals with no production rows: ", paste(missing_keys, collapse = ", "))
print(production_final |> count(usgs_commodity, mcs_edition) |>
        pivot_wider(names_from = mcs_edition, values_from = n, values_fill = 0), n = 40)
