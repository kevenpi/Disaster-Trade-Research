# Phase 2 descriptives: Benny's step 3 — "plot changes of prices of key
# products over time, not related to disasters or anything, just to see
# that it all looks [right]".
#
# Usage: Rscript phase2/03_descriptives.R [panel_dir]
#   panel_dir defaults to data/processed/phase2_panel_clean, falls back
#   to phase2_panel_raw (so it can sanity-check the raw build too).
#
# Outputs in phase2/output/:
#   summary_stats.txt           panel dimensions + per-product uv stats
#   prices_key_products.png     median world unit value + IQR band, by year
#   prices_key_products_log.png same, log scale

suppressPackageStartupMessages({
  library(data.table); library(arrow); library(ggplot2); library(dplyr)
})

root <- Sys.getenv("DISASTER_TRADE_ROOT", unset = "")
if (!nzchar(root)) root <- path.expand("~/disaster-trade")
args <- commandArgs(trailingOnly = TRUE)
panel_dir <- if (length(args) >= 1) args[[1]] else {
  cand <- file.path(root, "data/processed/phase2_panel_clean")
  if (dir.exists(cand)) cand else file.path(root, "data/processed/phase2_panel_raw")
}
cat("Using panel:", panel_dir, "\n")
ds <- open_dataset(panel_dir)
# Use the TUV-cleaned unit value when this is the clean panel.
if ("uv_clean" %in% names(ds)) {
  cat("uv_clean column found - using cleaned unit values\n")
  ds <- ds |> mutate(uv = uv_clean)
}

# Key products (HS92 6-digit). Names checked against product_codes_HS92.
key <- data.table(
  hs6 = c("740311", "090111", "100190", "080300"),
  product = c("Refined copper cathodes (740311)",
              "Coffee, not roasted (090111)",
              "Wheat excl. durum (100190)",
              "Bananas & plantains (080300)")
)

# --- Summary stats ---------------------------------------------------------
dims <- ds |>
  summarise(rows = n(), years = n_distinct(year),
            origins = n_distinct(iso3_o), dests = n_distinct(iso3_d),
            products = n_distinct(hs6)) |>
  collect()

uv_cov <- ds |>
  summarise(rows = n(), uv_nonmiss = sum(!is.na(uv)),
            total_value_kusd = sum(value_kusd)) |>
  collect()

sink(file.path(root, "phase2/output/summary_stats.txt"))
cat("Phase-2 panel summary —", panel_dir, "\n")
cat(sprintf("rows: %s | years: %d | origins: %d | destinations: %d | HS6 products: %d\n",
            format(dims$rows, big.mark = ","), dims$years, dims$origins,
            dims$dests, dims$products))
cat(sprintf("unit value non-missing: %.1f%% of rows | total value: %.2f trillion USD\n",
            100 * uv_cov$uv_nonmiss / uv_cov$rows, uv_cov$total_value_kusd / 1e9))
cat("\nPer-key-product unit-value stats (USD/kg), pooled over all years/flows:\n")

kp <- ds |> filter(hs6 %in% key$hs6, !is.na(uv)) |>
  select(hs6, year, uv, value_kusd) |> collect() |> as.data.table()
kp <- merge(kp, key, by = "hs6")
print(kp[, .(n_flows = .N, p5 = quantile(uv, .05), median = median(uv),
             p95 = quantile(uv, .95), max = max(uv)), by = product])
sink()

# --- Price time series: median + IQR band per product-year -----------------
ts <- kp[, .(med = median(uv), q25 = quantile(uv, .25),
             q75 = quantile(uv, .75)), by = .(product, year)]

line_col <- "#4F63D2"; band_col <- "#4F63D2"
p <- ggplot(ts, aes(year, med)) +
  geom_ribbon(aes(ymin = q25, ymax = q75), fill = band_col, alpha = 0.15) +
  geom_line(color = line_col, linewidth = 0.7) +
  facet_wrap(~product, scales = "free_y", ncol = 2) +
  labs(title = "World unit values of key products",
       subtitle = "Median across bilateral flows; band = interquartile range",
       x = NULL, y = "USD per kg") +
  theme_minimal(base_size = 11) +
  theme(panel.grid.minor = element_blank(),
        panel.grid.major = element_line(color = "grey92"),
        strip.text = element_text(face = "bold"),
        plot.title.position = "plot")
ggsave(file.path(root, "phase2/output/prices_key_products.png"), p,
       width = 9, height = 6, dpi = 150, bg = "white")
ggsave(file.path(root, "phase2/output/prices_key_products_log.png"),
       p + scale_y_log10(), width = 9, height = 6, dpi = 150, bg = "white")
cat("Wrote summary_stats.txt and 2 plots to phase2/output/\n")
