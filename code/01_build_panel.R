# Phase 2, step 1 of build: raw bilateral panel at HS6.
# origin x destination x HS6 x year, columns value + unit_value.
# (Monthly is a pending decision for Benny — BACI is annual; see
# phase2/NOTES-DATA-SOURCES.md. Structure is month-ready: a `month`
# column can be added when/if a monthly source is adopted.)
#
# Output: data/processed/phase2_panel_raw/ (parquet, partitioned by year)
#   iso3_o, iso3_d, hs6, year, value_kusd, qty_tons, uv  (uv = USD per kg,
#   since v is in 1000 USD and q in metric tons: v/q = kUSD/ton = USD/kg)
# No cleaning here beyond structural validity (q > 0 for uv; uv NA otherwise).
# TUV-style outlier cleaning happens in 02_clean_unit_values.R so that
# every cleaning rule's impact is logged separately.

suppressPackageStartupMessages({
  library(data.table)
  library(arrow)
})

root <- Sys.getenv("DISASTER_TRADE_ROOT", unset = "")
if (!nzchar(root)) root <- path.expand("~/disaster-trade")
baci_dir <- file.path(root, "data/raw/baci")
out_dir <- file.path(root, "data/processed/phase2_panel_raw")
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)

cc <- fread(file.path(baci_dir, "country_codes_V202601.csv"),
            select = c("country_code", "country_iso3"))

files <- sort(list.files(baci_dir, pattern = "^BACI_HS92_Y\\d{4}_V202601\\.csv$",
                         full.names = TRUE))
stopifnot(length(files) == 30)  # 1995-2024

log_lines <- c(sprintf("build started %s", format(Sys.time())))

for (f in files) {
  yr <- as.integer(sub(".*_Y(\\d{4})_.*", "\\1", f))
  dt <- fread(f, colClasses = list(character = "k"))
  n_in <- nrow(dt)

  dt <- merge(dt, cc, by.x = "i", by.y = "country_code", all.x = TRUE)
  setnames(dt, "country_iso3", "iso3_o")
  dt <- merge(dt, cc, by.x = "j", by.y = "country_code", all.x = TRUE)
  setnames(dt, "country_iso3", "iso3_d")
  n_no_iso <- dt[is.na(iso3_o) | is.na(iso3_d), .N]

  dt <- dt[, .(iso3_o, iso3_d, hs6 = k, year = t,
               value_kusd = v, qty_tons = q)]
  dt[, uv := fifelse(!is.na(qty_tons) & qty_tons > 0,
                     value_kusd / qty_tons, NA_real_)]

  write_parquet(dt, file.path(out_dir, sprintf("year=%d.parquet", yr)))
  msg <- sprintf("year %d: %d rows in, %d rows out, %d missing-iso3 rows kept-as-NA, %.1f%% uv missing",
                 yr, n_in, nrow(dt), n_no_iso, 100 * dt[, mean(is.na(uv))])
  cat(msg, "\n")
  log_lines <- c(log_lines, msg)
  rm(dt); gc(verbose = FALSE)
}

log_lines <- c(log_lines, sprintf("build finished %s", format(Sys.time())))
writeLines(log_lines, file.path(root, "phase2/output/build_panel_log.txt"))
