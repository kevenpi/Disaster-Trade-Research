# Phase 2, B (monthly): descriptive stats + sanity plots on the Comext
# monthly EU panel. NO disaster analysis — just "does the data look right".
#
# HS-VINTAGE CAVEAT (DECISIONS #13): Comext PRODUCT_NC follows the CN
# nomenclature of each year, so 6-digit codes follow the CURRENT HS
# vintage, not HS92. Copper 740311 and coffee 090111 are stable across
# vintages; bananas and wheat were recoded in HS2012 (080300 -> 080390;
# 100190 -> 100199). Those are plotted as SEPARATE code segments (no
# splicing = no aggregation).
#
# Outputs: phase2/output/monthly_descriptives_log.txt + PNGs in
# phase2/output/plots_monthly/. All prices EUR/kg (EU import flows).

suppressPackageStartupMessages({
  library(data.table); library(arrow); library(dplyr); library(ggplot2)
})

root <- Sys.getenv("DISASTER_TRADE_ROOT", unset = "")
if (!nzchar(root)) root <- path.expand("~/disaster-trade")
pan_dir <- file.path(root, "data/processed/phase2_panel_monthly_eu")
plot_dir <- file.path(root, "phase2/output/plots_monthly")
dir.create(plot_dir, showWarnings = FALSE, recursive = TRUE)
ds <- open_dataset(pan_dir)
log <- c()
say <- function(...) { m <- sprintf(...); cat(m, "\n"); log <<- c(log, m) }

# --- summary stats ---------------------------------------------------------
tot <- ds |> summarise(rows = n(), v = sum(value_keur)) |> collect()
say("panel rows: %s | total value: %.0f bn EUR", format(tot$rows, big.mark=","),
    tot$v / 1e6)
cov <- ds |> group_by(year) |>
  summarise(months = n_distinct(month), cells = n(),
            uv_miss = sum(as.integer(is.na(uv)))) |> collect() |> arrange(year)
for (r in seq_len(nrow(cov)))
  say("  %d: %2d months, %s cells, uv missing %.1f%%", cov$year[r],
      cov$months[r], format(cov$cells[r], big.mark=","),
      100 * cov$uv_miss[r] / cov$cells[r])

# --- monthly world price series for key products (EU imports, flow==1) -----
# median uv across reporter x partner flows per month; IQR ribbon.
KEY <- rbind(
  data.table(code = "740311", label = "Copper cathodes 740311 (stable)"),
  data.table(code = "090111", label = "Coffee, not roasted 090111 (stable)"),
  data.table(code = "080300", label = "Bananas 080300 (CN pre-2012)"),
  data.table(code = "080390", label = "Bananas excl. plantains 080390 (CN 2012+)"),
  data.table(code = "100190", label = "Wheat, other 100190 (CN pre-2012)"),
  data.table(code = "100199", label = "Wheat, other 100199 (CN 2012+)")
)
kp <- ds |> filter(hs6 %in% KEY$code, flow == 1, !is.na(uv)) |>
  select(hs6, year, month, uv) |> collect() |> as.data.table()
ser <- kp[, .(p50 = median(uv), p25 = quantile(uv, .25), p75 = quantile(uv, .75),
              n = .N), by = .(hs6, year, month)]
ser[, date := as.Date(sprintf("%d-%02d-01", year, month))]
ser <- merge(ser, KEY, by.x = "hs6", by.y = "code")
say("key-product monthly observations: %s", format(nrow(kp), big.mark=","))
for (k in KEY$code) {
  s <- ser[hs6 == k]
  if (!nrow(s)) { say("  %s: NO DATA", k); next }
  say("  %s: %d months %s..%s, median-of-medians %.2f EUR/kg",
      k, nrow(s), format(min(s$date), "%Y-%m"), format(max(s$date), "%Y-%m"),
      median(s$p50))
}

p <- ggplot(ser, aes(date, p50)) +
  geom_ribbon(aes(ymin = p25, ymax = p75), fill = "#4F63D2", alpha = 0.18) +
  geom_line(color = "#4F63D2", linewidth = 0.5) +
  facet_wrap(~label, scales = "free_y", ncol = 2) +
  labs(title = "Monthly unit values, EU imports (Comext), 2010-2026",
       subtitle = "Median across reporter x partner flows; ribbon = IQR. Vintage-recoded products shown as separate segments.",
       x = NULL, y = "EUR/kg") +
  theme_minimal(base_size = 11) +
  theme(panel.grid.minor = element_blank())
ggsave(file.path(plot_dir, "key_products_monthly.png"), p,
       width = 10, height = 7, dpi = 150)

# --- Chile Feb-2010 quake: copper 740311, EU imports from Chile vs world ---
cu <- ds |> filter(hs6 == "740311", flow == 1, !is.na(uv),
                   year <= 2011) |>
  select(iso2_d, year, month, uv) |> collect() |> as.data.table()
cu[, origin := fifelse(iso2_d == "CL", "Chile", "All other partners")]
cs <- cu[, .(p50 = median(uv), n = .N), by = .(origin, year, month)]
cs[, date := as.Date(sprintf("%d-%02d-01", year, month))]
say("Chile copper check: %d Chile months, %d other months (panel starts 2010-01: only 1 pre-quake month)",
    nrow(cs[origin == "Chile"]), nrow(cs[origin != "Chile"]))
p2 <- ggplot(cs, aes(date, p50, linetype = origin)) +
  geom_vline(xintercept = as.Date("2010-02-27"), color = "grey40",
             linetype = "dotted") +
  geom_line(color = "#4F63D2", linewidth = 0.6) +
  annotate("text", x = as.Date("2010-03-10"), y = max(cs$p50), hjust = 0,
           label = "Feb 27, 2010 quake", size = 3, color = "grey30") +
  labs(title = "Copper cathodes 740311: EU import unit values, Chile vs other origins",
       subtitle = "Median EUR/kg across EU reporters. Panel starts 2010-01, so only one pre-quake month exists.",
       x = NULL, y = "EUR/kg", linetype = NULL) +
  theme_minimal(base_size = 11) +
  theme(legend.position = "top", panel.grid.minor = element_blank())
ggsave(file.path(plot_dir, "chile_quake_copper_monthly.png"), p2,
       width = 9, height = 5.5, dpi = 150)

writeLines(log, file.path(root, "phase2/output/monthly_descriptives_log.txt"))
cat("done\n")
