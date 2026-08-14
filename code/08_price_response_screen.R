# Phase 2, C1: price-response screen over ALL disaster x candidate-product
# pairs (Benny's "look if the price of this product responds").
#
# ANNUAL era (this script, runs on phase2_panel_clean):
#   For each event x candidate hs6:
#     origin price   p_o,y = MEDIAN uv_clean across the origin's
#                            destination flows (robust; avoids Sv/Sq bias)
#     counterfactual p_w,y = MEDIAN uv_clean across ALL OTHER origins' flows
#     effect = [log p_o(t+1) - log p_o(t-1)] - [log p_w(t+1) - log p_w(t-1)]
#     z = effect / (sd_hist * sqrt(2)), sd_hist = sd of the pair's own
#         consecutive annual d[log p_o - log p_w] (the same diff object the
#         effect is built from) using years <= t-1 only (no look-ahead),
#         min 3 diffs, else z = NA. sqrt(2) treats the two annual steps as
#         iid — a HEURISTIC scaling (empirically conservative: annual
#         dlogs mean-revert), so z>1.64 is a screening cutoff, not a
#         calibrated 5% test.
#   Run for ALL events (pre-2010 primary; 2010+ kept as robustness column).
#
# MONTHLY era (2010+) is computed by 09_price_response_monthly.R once the
# Comext panel is complete; both merge into disaster_products_flagged.parquet.
#
# Output: data/processed/price_screen_annual.parquet + log.

suppressPackageStartupMessages({
  library(data.table); library(arrow); library(dplyr)
})

root <- Sys.getenv("DISASTER_TRADE_ROOT", unset = "")
if (!nzchar(root)) root <- path.expand("~/disaster-trade")
cand <- as.data.table(read_parquet(
  file.path(root, "data/processed/disaster_product_candidates.parquet")))
pairs <- unique(cand[, .(iso3_o = iso3, hs6)])
cand_hs6 <- unique(pairs$hs6)
cat(sprintf("candidates: %d events, %d unique origin-product pairs, %d hs6 codes\n",
            uniqueN(cand$dis_no), nrow(pairs), length(cand_hs6)))

# --- per-pair annual price series (origin median + excl-origin world median)
in_dir <- file.path(root, "data/processed/phase2_panel_clean")
series_file <- file.path(root, "data/processed/pair_price_series_annual.parquet")

build_series <- function(want) {  # want: data.table(iso3_o, hs6)
  want_hs6 <- unique(want$hs6)
  out <- vector("list", 30)
  for (i in seq_along(1995:2024)) {
    yr <- (1995:2024)[i]
    dt <- as.data.table(read_parquet(
      file.path(in_dir, sprintf("year=%d.parquet", yr)),
      col_select = c("iso3_o", "hs6", "uv_clean")))[!is.na(uv_clean) & hs6 %chin% want_hs6]
    po <- dt[want, on = .(iso3_o, hs6), nomatch = NULL][
      , .(p_o = median(uv_clean), n_o = .N), by = .(iso3_o, hs6)]
    # world-excluding-origin median per candidate pair
    pw <- dt[, .(uv = list(uv_clean), org = list(iso3_o)), by = hs6][
      want, on = .(hs6), nomatch = NULL]
    pw <- pw[, {
      u <- uv[[1]]; o <- org[[1]]; keep <- o != iso3_o
      .(p_w = if (any(keep)) median(u[keep]) else NA_real_, n_w = sum(keep))
    }, by = .(iso3_o, hs6)]
    s <- merge(po, pw, by = c("iso3_o", "hs6"), all = TRUE)
    s[, year := yr]
    out[[i]] <- s
    cat(sprintf("year %d: %d pair-series\n", yr, nrow(s)))
    rm(dt, po, pw, s); gc(verbose = FALSE)
  }
  rbindlist(out)
}

if (file.exists(series_file)) {
  series <- as.data.table(read_parquet(series_file))[
    , .(iso3_o, hs6, p_o, n_o, p_w, n_w, year)]
  cat("loaded existing pair series:", nrow(series), "rows\n")
  # build series for pairs added since the file was saved (e.g. S19/Taiwan)
  new_pairs <- pairs[!unique(series[, .(iso3_o, hs6)]), on = .(iso3_o, hs6)]
  if (nrow(new_pairs)) {
    cat("building series for", nrow(new_pairs), "new pairs\n")
    series <- rbindlist(list(series, build_series(new_pairs)), use.names = TRUE)
  }
} else {
  series <- build_series(pairs)
}
setkey(series, iso3_o, hs6, year)

# --- historical volatility: expanding sd of the annual change in the
# origin-vs-world log price DIFF (the same object the effect is built
# from), using only years <= y (no look-ahead), via cumulative moments.
# NOTE: consecutive-row diffs can silently span >1 year when a pair-year
# is missing (0.010% of valid dlogs; inflates sd_hist -> conservative z).
series[, dlog_d := (log(p_o) - log(p_w)) -
         shift(log(p_o) - log(p_w)), by = .(iso3_o, hs6)]
series[, `:=`(d_ok = !is.na(dlog_d) & is.finite(dlog_d))]
series[, `:=`(cn = cumsum(d_ok),
              cs = cumsum(fifelse(d_ok, dlog_d, 0)),
              cs2 = cumsum(fifelse(d_ok, dlog_d^2, 0))),
       by = .(iso3_o, hs6)]
series[, sd_hist := fifelse(cn >= 3,
        sqrt(pmax(0, (cs2 - cs^2 / cn) / (cn - 1))), NA_real_)]
write_parquet(series, series_file)  # full schema incl. sd_hist

# --- event-level effects ---------------------------------------------------
ev <- unique(cand[, .(dis_no, iso3, hs6, share, type, start_year, start_month)])
ev[, `:=`(y_pre = start_year - 1L, y_post = start_year + 1L)]
lk <- series[, .(iso3 = iso3_o, hs6, year, p_o, p_w, sd_hist)]
setkey(lk, iso3, hs6, year)
ev[lk, on = .(iso3, hs6, y_pre = year),
   `:=`(p_o_pre = i.p_o, p_w_pre = i.p_w, sd_hist = i.sd_hist)]
ev[lk, on = .(iso3, hs6, y_post = year),
   `:=`(p_o_post = i.p_o, p_w_post = i.p_w)]
ev[, effect_annual := (log(p_o_post) - log(p_o_pre)) -
     (log(p_w_post) - log(p_w_pre))]
ev[, z_annual := effect_annual / (sd_hist * sqrt(2))]

out <- file.path(root, "data/processed/price_screen_annual.parquet")
write_parquet(ev, out)

log <- c(
  sprintf("event-product rows: %d; effect computed for %d (%.1f%%); z for %d",
          nrow(ev), sum(!is.na(ev$effect_annual)),
          100 * mean(!is.na(ev$effect_annual)), sum(!is.na(ev$z_annual))),
  sprintf("median effect %.4f; share with effect>0: %.3f; share z>1.64: %.3f",
          median(ev$effect_annual, na.rm = TRUE),
          mean(ev$effect_annual > 0, na.rm = TRUE),
          mean(ev$z_annual > 1.64, na.rm = TRUE)),
  "sanity Chile 2010 quake copper:",
  capture.output(print(ev[dis_no == "2010-0091-CHL" & substr(hs6,1,4) %in% c("7402","7403"),
     .(hs6, share = round(share,3), effect_annual = round(effect_annual,4),
       z_annual = round(z_annual,2))]))
)
writeLines(log, file.path(root, "phase2/output/price_screen_annual_log.txt"))
cat(paste(log, collapse = "\n"), "\n")
