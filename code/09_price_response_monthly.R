# Phase 2, C1 monthly: price-response screen for events 2010+ using the
# Comext monthly EU panel. The disaster origin is observed as the PARTNER
# of EU imports (flow==1): origin price = median uv of EU imports from
# that origin for that hs6; counterfactual = median uv of EU imports of
# the same hs6 from all OTHER partners.
#
# effect_monthly = [mean log p_o months +1..+6  -  mean log p_o -6..-1]
#                - [same for p_w]
# z_monthly: sd of monthly log p_o over the pre-window t-36..t-7 (min 12
# obs), z = effect / (sd * sqrt(2/6)) — difference of two 6-month means,
# iid approximation (logged in DECISIONS.md).
#
# Output: data/processed/price_screen_monthly.parquet; merged with the
# annual screen into disaster_products_flagged.parquet.

suppressPackageStartupMessages({
  library(data.table); library(arrow); library(dplyr); library(countrycode)
})

root <- Sys.getenv("DISASTER_TRADE_ROOT", unset = "")
if (!nzchar(root)) root <- path.expand("~/disaster-trade")
pan_dir <- file.path(root, "data/processed/phase2_panel_monthly_eu")
cand <- as.data.table(read_parquet(
  file.path(root, "data/processed/disaster_product_candidates.parquet")))
cand <- cand[start_year >= 2010 & !is.na(start_month)]
cand[, iso2 := countrycode(iso3, "iso3c", "iso2c")]
cand[iso3 == "S19", iso2 := "TW"]  # BACI "Other Asia, nes" = Taiwan (DECISIONS #11)
cand <- cand[!is.na(iso2)]
pairs <- unique(cand[, .(iso2_d = iso2, hs6)])
cand_hs6 <- unique(pairs$hs6)
cat(sprintf("monthly-era: %d events, %d origin-product pairs, %d hs6\n",
            uniqueN(cand$dis_no), nrow(pairs), length(cand_hs6)))

# --- per-pair monthly series ----------------------------------------------
mfiles <- sort(list.files(pan_dir, pattern = "parquet$", full.names = TRUE))
series <- vector("list", length(mfiles))
for (i in seq_along(mfiles)) {
  dt <- as.data.table(read_parquet(mfiles[i],
    col_select = c("iso2_d", "hs6", "flow", "uv", "year", "month")))
  dt <- dt[flow == 1 & !is.na(uv) & hs6 %chin% cand_hs6]
  po <- dt[pairs, on = .(iso2_d, hs6), nomatch = NULL][
    , .(p_o = median(uv), n_o = .N, year = year[1], month = month[1]),
    by = .(iso2_d, hs6)]
  pw <- dt[, .(uv = list(uv), org = list(iso2_d)), by = hs6][
    pairs, on = .(hs6), nomatch = NULL]
  pw <- pw[, { u <- uv[[1]]; o <- org[[1]]; keep <- o != iso2_d
    .(p_w = if (any(keep)) median(u[keep]) else NA_real_) },
    by = .(iso2_d, hs6)]
  s <- merge(po, pw, by = c("iso2_d", "hs6"), all.x = TRUE)
  series[[i]] <- s
  if (i %% 24 == 0) cat("month", i, "of", length(mfiles), "\n")
  rm(dt, po, pw, s); gc(verbose = FALSE)
}
series <- rbindlist(series)
series[, ym := year * 12L + month]
setkey(series, iso2_d, hs6, ym)
write_parquet(series, file.path(root, "data/processed/pair_price_series_monthly.parquet"))

# --- event effects ---------------------------------------------------------
ev <- unique(cand[, .(dis_no, iso3, iso2, hs6, share, type,
                      start_year, start_month)])
ev[, ym0 := start_year * 12L + start_month]
win <- function(o, k, a, b, col)
  series[iso2_d == o & hs6 == k & ym >= a & ym <= b,
         mean(log(get(col)), na.rm = TRUE)]
ev[, `:=`(
  lp_o_pre  = mapply(win, iso2, hs6, ym0 - 6, ym0 - 1, MoreArgs = list(col = "p_o")),
  lp_o_post = mapply(win, iso2, hs6, ym0 + 1, ym0 + 6, MoreArgs = list(col = "p_o")),
  lp_w_pre  = mapply(win, iso2, hs6, ym0 - 6, ym0 - 1, MoreArgs = list(col = "p_w")),
  lp_w_post = mapply(win, iso2, hs6, ym0 + 1, ym0 + 6, MoreArgs = list(col = "p_w"))
)]
ev[, effect_monthly := (lp_o_post - lp_o_pre) - (lp_w_post - lp_w_pre)]
ev[, sd_pre := mapply(function(o, k, a, b) {
  x <- series[iso2_d == o & hs6 == k & ym >= a & ym <= b, log(p_o)]
  if (sum(is.finite(x)) >= 12) sd(x[is.finite(x)]) else NA_real_
}, iso2, hs6, ym0 - 36, ym0 - 7)]
ev[, z_monthly := effect_monthly / (sd_pre * sqrt(2 / 6))]

write_parquet(ev, file.path(root, "data/processed/price_screen_monthly.parquet"))

# --- merge with annual screen + news verdicts into the deliverable ---------
ann <- as.data.table(read_parquet(file.path(root, "data/processed/price_screen_annual.parquet")))
flag <- merge(ann[, .(dis_no, iso3, hs6, share, type, start_year, start_month,
                      effect_annual, z_annual)],
              ev[, .(dis_no, hs6, effect_monthly, z_monthly)],
              by = c("dis_no", "hs6"), all.x = TRUE)
# news screen (C2): pilot + top-100 events, LINKED/INDIRECT/NOT_FOUND + URL;
# NA news_verdict = pair not news-screened (only top-100 events were).
news_file <- file.path(root, "data/news_screen_verdicts.psv")
if (!file.exists(news_file)) {
  news_file <- file.path(root, "phase2/output/news_screen/news_screen_verdicts.psv")
}
news <- fread(news_file, sep = "|", colClasses = "character")
flag <- merge(flag,
              news[, .(dis_no, hs6, news_verdict = verdict, news_url = url)],
              by = c("dis_no", "hs6"), all.x = TRUE)
write_parquet(flag, file.path(root, "data/processed/disaster_products_flagged.parquet"))

log <- c(
  sprintf("monthly effects computed: %d of %d event-products (%.1f%%)",
          sum(is.finite(ev$effect_monthly)), nrow(ev),
          100 * mean(is.finite(ev$effect_monthly))),
  sprintf("share z_monthly > 1.64: %.3f",
          mean(ev$z_monthly > 1.64, na.rm = TRUE)),
  sprintf("news-screened pairs in flagged output: %d (LINKED %d, INDIRECT %d, NOT_FOUND %d)",
          sum(!is.na(flag$news_verdict)),
          sum(flag$news_verdict == "LINKED", na.rm = TRUE),
          sum(flag$news_verdict == "INDIRECT", na.rm = TRUE),
          sum(flag$news_verdict == "NOT_FOUND", na.rm = TRUE)),
  "Chile 2015 Illapel quake copper (2015-0435-CHL):",
  capture.output(print(ev[dis_no == "2015-0435-CHL",
    .(hs6, effect_monthly = round(effect_monthly, 4),
      z_monthly = round(z_monthly, 2))]))
)
writeLines(log, file.path(root, "phase2/output/price_screen_monthly_log.txt"))
cat(paste(log, collapse = "\n"), "\n")
