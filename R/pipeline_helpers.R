# pipeline_helpers.R
# ------------------------------------------------------------------------------
# Writers shared by every bronze and silver script. Sourced by config.R, so any
# script run after config.R can use them.
#
#   write_bronze()      overwrite bronze.<table> from an R data frame, stamping pull_ts
#   write_silver()      overwrite silver.<table> from an R data frame, stamping transform_ts
#   write_bronze_sql()  the same from a SELECT run inside DuckDB (large tables)
#   write_silver_sql()
#   drop_tables()       remove retired tables, listing what was dropped
# ------------------------------------------------------------------------------

write_bronze <- function(df, table_name, con) {
  df <- dplyr::mutate(df, pull_ts = Sys.time())
  DBI::dbExecute(con, "CREATE SCHEMA IF NOT EXISTS bronze")
  DBI::dbWriteTable(con, DBI::Id(schema = "bronze", table = table_name), df, overwrite = TRUE)
  message(sprintf("  [bronze.%s] %s rows written", table_name, format(nrow(df), big.mark = ",")))
  invisible(nrow(df))
}

write_silver <- function(df, table_name, con) {
  df <- dplyr::mutate(df, transform_ts = Sys.time())
  DBI::dbExecute(con, "CREATE SCHEMA IF NOT EXISTS silver")
  DBI::dbWriteTable(con, DBI::Id(schema = "silver", table = table_name), df, overwrite = TRUE)
  message(sprintf("  [silver.%s] %s rows written", table_name, format(nrow(df), big.mark = ",")))
  invisible(nrow(df))
}

# Large tables: build them with a SELECT inside DuckDB instead of pulling the
# rows into R and writing them back.
write_table_sql <- function(con, schema, table_name, select_sql, ts_col) {
  DBI::dbExecute(con, sprintf("CREATE SCHEMA IF NOT EXISTS %s", schema))
  DBI::dbExecute(con, sprintf(
    "CREATE OR REPLACE TABLE %s.%s AS SELECT *, CAST(current_timestamp AS TIMESTAMP) AS %s FROM (%s)",
    schema, table_name, ts_col, select_sql))
  n <- DBI::dbGetQuery(con, sprintf("SELECT COUNT(*) AS n FROM %s.%s", schema, table_name))$n
  message(sprintf("  [%s.%s] %s rows written", schema, table_name, format(n, big.mark = ",")))
  invisible(n)
}
write_bronze_sql <- function(con, table_name, select_sql)
  write_table_sql(con, "bronze", table_name, select_sql, "pull_ts")
write_silver_sql <- function(con, table_name, select_sql)
  write_table_sql(con, "silver", table_name, select_sql, "transform_ts")

# Tables a script no longer writes. Dropping them keeps old outputs from being
# read as if they were current.
drop_tables <- function(con, schema, tables) {
  for (t in tables) {
    exists <- DBI::dbGetQuery(con, sprintf(
      "SELECT COUNT(*) AS n FROM information_schema.tables WHERE table_schema = '%s' AND table_name = '%s'",
      schema, t))$n > 0
    if (exists) {
      DBI::dbExecute(con, sprintf("DROP TABLE %s.%s", schema, t))
      message(sprintf("  [%s.%s] retired table dropped", schema, t))
    }
  }
}
