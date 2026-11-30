# Pipeline-wide rules and small reference lists (offline: no data/, no network).

test_that("no pipeline script reassigns START_YR (config.R owns it)", {
  files <- list.files(repo_file("R"), pattern = "\\.R$", full.names = TRUE)
  hits <- unlist(lapply(files, \(f) {
    l <- readLines(f, warn = FALSE)
    i <- grep("^\\s*START_YR\\s*(<-|=)", l)
    if (length(i)) paste0(basename(f), ":", i) else character()
  }))
  expect_identical(hits, character())
})

test_that("the landlocked list is right", {
  exprs <- parse(repo_file("R", "transform_silver.R"), keep.source = FALSE)
  is_def <- vapply(exprs, \(e) is.call(e) && identical(e[[1]], as.name("<-")) &&
                     identical(e[[2]], as.name("LANDLOCKED_ISO3")), logical(1))
  env <- new.env(); eval(exprs[[which(is_def)]], env)
  ll <- env$LANDLOCKED_ISO3
  expect_length(ll, 45)
  expect_false(anyDuplicated(ll) > 0)
  expect_true(all(c("AUT", "CHE", "CZE", "ETH", "BOL", "PRY") %in% ll))
  expect_false(any(c("NAM", "TZA", "MOZ", "GIN") %in% ll))   # coastal
})

# USGS: load the definitions in ingest_usgs.R, stopping before the download loop
load_usgs <- function() {
  env <- new.env(parent = globalenv())
  env$con <- "no-db"; env$USGS_RAW_DIR <- tempfile(); env$USGS_MCS_EDITIONS <- 2026L
  for (e in parse(repo_file("R", "ingest_usgs.R"), keep.source = FALSE)) {
    if (is.call(e) && identical(e[[1]], as.name("for"))) break
    quietly(suppressWarnings(eval(e, env)))   # library(): "built under R x.y" notes
  }
  env
}

test_that("USGS names map to the right mineral", {
  u <- load_usgs()
  expect_equal(u$key_for_name(c("Tin", "Platinum-Group metals", "Palladium", "Platinum",
                                "Titanium Mineral Concentrates", "Graphite (Natural)",
                                "Zirconium", "Tantalum", "Niobium (Columbium)", "Bauxite",
                                "Mineral Commodity Summaries 2024 - Copper Data Release")),
               c("TIN", "PLATINUM-GROUP METALS", "PLATINUM-GROUP METALS", "PLATINUM-GROUP METALS",
                 "TITANIUM", "GRAPHITE", "ZIRCONIUM AND HAFNIUM", "TANTALUM", NA, NA, "COPPER"))
})

test_that("USGS keeps one production line per mineral", {
  u <- load_usgs()
  row <- function(key, measure, value)
    data.frame(country_raw = "X", name = key, mcs_edition = 2026L, stat = "production",
               year = 2025L, value = value, unit = "t", measure = measure, is_estimate = FALSE,
               usgs_commodity = key)
  d <- rbind(
    row("COPPER", "Mine production", 5300), row("COPPER", "Mine production: rounded", 5300),
    row("COPPER", "Refinery production", 2000),
    row("PLATINUM-GROUP METALS", "Mine production: Platinum", 120),
    row("PLATINUM-GROUP METALS", "Mine production: Palladium", 70),
    row("TITANIUM", "Mine production, ilmentite, titanium dioxide (TiO2) content", 1300),
    row("TITANIUM", "Mine production, rutile, titanium dioxide (TiO2) content", 100),
    row("TITANIUM", "Sponge Metal Production", 9),
    row("TELLURIUM", "Refinery production", 50), row("TELLURIUM", "Refinery production: concentrate", 5))
  s <- u$select_measures(d)
  kept <- split(s$value, s$usgs_commodity)
  expect_equal(kept$COPPER, 5300)
  expect_equal(sort(kept$`PLATINUM-GROUP METALS`), c(70, 120))
  expect_equal(sort(kept$TITANIUM), c(100, 1300))
  expect_equal(kept$TELLURIUM, 50)
})
