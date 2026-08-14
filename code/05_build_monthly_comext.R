# Phase 2: monthly EU-reporter panel from Eurostat Comext bulk files.
# Kev's Aug 4 decision: hybrid frequency — annual (BACI) pre-2010,
# monthly 2010+. Comext = EU reporters x all world partners, CN8, monthly,
# VALUE_EUR + QUANTITY_KG. Free bulk, no key.
#
# TUV principle applied: unit values computed at the FINEST level (CN8)
# first, then aggregated to HS6 as the quantity-weighted average of CN8
# unit values (Berthou-Emlinger 2011 §2.5) so values and quantities are
# never aggregated separately.
#
# Output: data/processed/phase2_panel_monthly_eu/ (parquet, one file per
# month): iso2_o (EU reporter), iso2_d (partner), hs6, year, month,
# value_keur, qty_tons, uv (EUR/kg, quantity-weighted from CN8).
# NOTE: values are EUR (BACI panel is USD) — do not mix without
# converting; currency conversion is an analysis-stage decision.
#
# Usage: Rscript phase2/05_build_monthly_comext.R [start YYYYMM] [end YYYYMM]

suppressPackageStartupMessages({ library(data.table); library(arrow) })

root <- Sys.getenv("DISASTER_TRADE_ROOT", unset = "")
if (!nzchar(root)) root <- path.expand("~/disaster-trade")
raw_dir <- file.path(root, "data/raw/phase2/comext")
out_dir <- file.path(root, "data/processed/phase2_panel_monthly_eu")
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)

args <- commandArgs(trailingOnly = TRUE)
start <- if (length(args) >= 1) args[[1]] else "201001"
end   <- if (length(args) >= 2) args[[2]] else "202605"

files <- sort(list.files(raw_dir, pattern = "^full_v2_\\d{6}\\.7z$", full.names = TRUE))
files <- files[sapply(files, function(f) {
  ym <- sub(".*full_v2_(\\d{6})\\.7z", "\\1", f); ym >= start & ym <= end
})]
cat(sprintf("processing %d files (%s..%s)\n", length(files), start, end))
log <- c()

for (f in files) {
  ym <- sub(".*full_v2_(\\d{6})\\.7z", "\\1", f)
  done_file <- file.path(out_dir, sprintf("month=%s.parquet", ym))
  if (file.exists(done_file)) next
  inner <- sprintf("full_%s.dat", ym)
  tmp <- file.path(tempdir(), inner)
  ok <- tryCatch({
    archive::archive_extract(f, dir = tempdir(), files = inner); TRUE
  }, error = function(e) { cat("EXTRACT FAIL", ym, conditionMessage(e), "\n"); FALSE })
  if (!ok) { log <- c(log, sprintf("%s EXTRACT FAIL", ym)); next }

  dt <- fread(tmp, select = c("REPORTER", "PARTNER", "PRODUCT_NC", "FLOW",
                              "PERIOD", "VALUE_EUR", "QUANTITY_KG"),
              colClasses = list(character = c("PRODUCT_NC", "PERIOD")))
  file.remove(tmp)
  # fread parses big counts as integer64; bit64 arithmetic COERCES double
  # operands to integer64 (uv8 * weight truncated 5.59 -> 5). Force double.
  dt[, `:=`(VALUE_EUR = as.numeric(VALUE_EUR),
            QUANTITY_KG = as.numeric(QUANTITY_KG))]
  n_in <- nrow(dt)
  # Keep exports (FLOW==2) and imports (FLOW==1) as separate rows via flow col;
  # CN8 codes only (8 digits, numeric); drop aggregates/totals.
  dt <- dt[nchar(PRODUCT_NC) == 8 & grepl("^\\d{8}$", PRODUCT_NC)]
  dt[, hs6 := substr(PRODUCT_NC, 1, 6)]
  # CN8-level unit value (EUR/kg); NA when kg missing/zero OR value zero —
  # Comext records confidential/negligible values as VALUE_EUR=0 with real
  # tonnage (e.g. ship registrations); 0 EUR/kg is a missing price, not a
  # price, and would drag down quantity-weighted cell means.
  dt[, uv8 := fifelse(QUANTITY_KG > 0 & VALUE_EUR > 0,
                      VALUE_EUR / QUANTITY_KG, NA_real_)]
  agg <- dt[, .(
    value_keur = sum(VALUE_EUR) / 1000,
    qty_tons = sum(QUANTITY_KG) / 1000,
    # TUV-style: quantity-weighted mean of CN8 unit values
    uv = { w <- QUANTITY_KG[!is.na(uv8)]
           if (length(w) && sum(w) > 0)
             sum(uv8[!is.na(uv8)] * w) / sum(w) else NA_real_ }
  ), by = .(iso2_o = REPORTER, iso2_d = PARTNER, flow = FLOW, hs6,
            year = as.integer(substr(PERIOD, 1, 4)),
            month = as.integer(substr(PERIOD, 5, 6)))]
  write_parquet(agg, done_file)
  msg <- sprintf("%s: %d raw rows -> %d hs6 cells, uv missing %.1f%%",
                 ym, n_in, nrow(agg), 100 * agg[, mean(is.na(uv))])
  cat(msg, "\n"); log <- c(log, msg)
  rm(dt, agg); gc(verbose = FALSE)
}
writeLines(log, file.path(root, "phase2/output/build_monthly_log.txt"))
cat("done\n")
