# Phase 2: TUV-style unit-value cleaning (rules per phase2/NOTES-TUV.md,
# from Berthou & Emlinger 2011, CEPII WP 2011-10, section 2.3).
#
# Rule 1 (cross-section): median uv by exporter x hs6 x year (pooled over
#   destinations); flag uv > median*100 or < median/100.
# Rule 2 (time): within exporter x importer x hs6, flag uv_t if >1000x or
#   <1/1000 of the rule-1-surviving uv at t-1 or t+1 (symmetric; see notes).
# Flagged uv -> NA in uv_clean; rows kept (values remain valid).
#
# Two passes so rule 2 compares against rule-1-surviving neighbors only,
# processing 3 adjacent years at a time (memory-safe on ~250M rows).
# Output: data/processed/phase2_panel_clean/ + phase2/output/clean_log.txt

suppressPackageStartupMessages({ library(data.table); library(arrow) })

root <- Sys.getenv("DISASTER_TRADE_ROOT", unset = "")
if (!nzchar(root)) root <- path.expand("~/disaster-trade")
in_dir  <- file.path(root, "data/processed/phase2_panel_raw")
out_dir <- file.path(root, "data/processed/phase2_panel_clean")
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)
years <- 1995:2024
log <- c(sprintf("cleaning started %s", format(Sys.time())))

read_year <- function(yr) {
  as.data.table(read_parquet(file.path(in_dir, sprintf("year=%d.parquet", yr))))
}

# Pass 1: rule-1 flags, per year (independent across years).
cat("Pass 1: cross-section rule (median*100 by exporter x hs6 x year)\n")
tmp_dir <- file.path(root, "data/processed/phase2_tmp_r1")
dir.create(tmp_dir, showWarnings = FALSE)
for (yr in years) {
  dt <- read_year(yr)
  dt[, med := median(uv, na.rm = TRUE), by = .(iso3_o, hs6)]
  dt[, r1_out := !is.na(uv) & !is.na(med) & (uv > med * 100 | uv < med / 100)]
  dt[, med := NULL]
  n_uv <- dt[!is.na(uv), .N]; n_r1 <- dt[r1_out == TRUE, .N]
  msg <- sprintf("year %d: %d nonmissing uv, rule1 flags %d (%.3f%%)",
                 yr, n_uv, n_r1, 100 * n_r1 / n_uv)
  cat(msg, "\n"); log <- c(log, msg)
  write_parquet(dt, file.path(tmp_dir, sprintf("year=%d.parquet", yr)))
  rm(dt); gc(verbose = FALSE)
}

# Pass 2: time rule against rule-1-surviving neighbors, 3-year window.
cat("Pass 2: time rule (1000x vs t-1 / t+1 within flow)\n")
surv <- function(dt) dt[r1_out == FALSE & !is.na(uv),
                        .(iso3_o, iso3_d, hs6, uv_nb = uv)]
read_tmp <- function(yr) {
  if (yr < min(years) || yr > max(years)) return(NULL)
  as.data.table(read_parquet(file.path(tmp_dir, sprintf("year=%d.parquet", yr))))
}
prev <- NULL; cur <- read_tmp(years[1])
for (idx in seq_along(years)) {
  yr <- years[idx]
  nxt <- read_tmp(yr + 1)
  dt <- copy(cur)
  dt[, r2_out := FALSE]
  for (nb in list(prev, nxt)) {
    if (is.null(nb)) next
    dt <- merge(dt, surv(nb), by = c("iso3_o", "iso3_d", "hs6"),
                all.x = TRUE, sort = FALSE)
    dt[!is.na(uv) & !is.na(uv_nb) & (uv > 1000 * uv_nb | uv < uv_nb / 1000),
       r2_out := TRUE]
    dt[, uv_nb := NULL]
  }
  dt[, uv_clean := fifelse(r1_out | r2_out, NA_real_, uv)]
  n_uv <- dt[!is.na(uv), .N]
  n_r2 <- dt[r2_out == TRUE & r1_out == FALSE, .N]
  n_cl <- dt[!is.na(uv_clean), .N]
  msg <- sprintf("year %d: rule2 flags %d (%.3f%%); clean uv kept %d of %d (%.2f%%)",
                 yr, n_r2, 100 * n_r2 / n_uv, n_cl, n_uv, 100 * n_cl / n_uv)
  cat(msg, "\n"); log <- c(log, msg)
  out <- dt[, .(iso3_o, iso3_d, hs6, year, value_kusd, qty_tons,
                uv, uv_clean, flag_r1 = r1_out, flag_r2 = r2_out)]
  write_parquet(out, file.path(out_dir, sprintf("year=%d.parquet", yr)))
  n_small <- dt[value_kusd < 1, .N]
  log <- c(log, sprintf("year %d: flows below USD 1,000: %d (logged only, kept)",
                        yr, n_small))
  prev <- cur; cur <- nxt
  rm(dt, out); gc(verbose = FALSE)
}
unlink(tmp_dir, recursive = TRUE)
log <- c(log, sprintf("cleaning finished %s", format(Sys.time())))
writeLines(log, file.path(root, "phase2/output/clean_log.txt"))
cat("Done. Log at phase2/output/clean_log.txt\n")
