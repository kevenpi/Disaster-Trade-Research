# Phase 2 sanity gates on the RAW panel build. All gates must PASS.
# Gate A: 5 random panel cells match the raw BACI csv exactly.
# Gate B: one country-year total (Chile 2023 exports) reconciles panel vs raw csv.
# Gate C: unit-value distributions positive/finite; key products plausible.
# Gate D: parquet row counts == csv data-row counts for every year.
# Exits non-zero if any gate fails.

suppressPackageStartupMessages({
  library(data.table); library(arrow); library(dplyr)
})
set.seed(20260804)

root <- Sys.getenv("DISASTER_TRADE_ROOT", unset = "")
if (!nzchar(root)) root <- path.expand("~/disaster-trade")
baci_dir <- file.path(root, "data/raw/baci")
ds <- open_dataset(file.path(root, "data/processed/phase2_panel_raw"))
cc <- fread(file.path(baci_dir, "country_codes_V202601.csv"))
fails <- character(0)
note <- function(ok, label, detail = "") {
  cat(sprintf("[%s] %s %s\n", if (ok) "PASS" else "FAIL", label, detail))
  if (!ok) fails <<- c(fails, label)
}

# --- Gate A: 5 random cells ------------------------------------------------
yrs <- sample(1995:2024, 5)
for (yr in yrs) {
  raw <- fread(file.path(baci_dir, sprintf("BACI_HS92_Y%d_V202601.csv", yr)),
               colClasses = list(character = "k"))
  r <- raw[sample(.N, 1)]
  iso_o <- cc[country_code == r$i, country_iso3]
  iso_d <- cc[country_code == r$j, country_iso3]
  p <- ds |> filter(year == yr, iso3_o == iso_o, iso3_d == iso_d, hs6 == r$k) |>
    collect() |> as.data.table()
  ok <- nrow(p) == 1 && isTRUE(all.equal(p$value_kusd, r$v)) &&
    (isTRUE(all.equal(p$qty_tons, r$q)) || (is.na(p$qty_tons) && is.na(r$q))) &&
    (is.na(p$uv) || isTRUE(all.equal(p$uv, r$v / r$q)))
  note(ok, sprintf("Gate A cell %d %s->%s %s", yr, iso_o, iso_d, r$k),
       sprintf("raw v=%.3f q=%.3f | panel v=%.3f q=%.3f uv=%.4f",
               r$v, r$q, p$value_kusd[1], p$qty_tons[1], p$uv[1]))
  rm(raw); gc(verbose = FALSE)
}

# --- Gate B: Chile 2023 total exports --------------------------------------
raw23 <- fread(file.path(baci_dir, "BACI_HS92_Y2023_V202601.csv"))
chl_code <- cc[country_iso3 == "CHL", country_code]
raw_total <- raw23[i == chl_code, sum(v)]
panel_total <- ds |> filter(year == 2023, iso3_o == "CHL") |>
  summarise(v = sum(value_kusd)) |> collect() |> pull(v)
ok <- isTRUE(all.equal(raw_total, panel_total))
note(ok, "Gate B Chile 2023 export total",
     sprintf("raw %.0f kUSD vs panel %.0f kUSD (= %.1f billion USD)",
             raw_total, panel_total, panel_total / 1e6))
rm(raw23); gc(verbose = FALSE)

# --- Gate C: uv distributions ----------------------------------------------
bad_uv <- ds |> filter(!is.na(uv), uv <= 0 | is.infinite(uv)) |>
  summarise(n = n()) |> collect() |> pull(n)
note(bad_uv == 0, "Gate C uv positive & finite", sprintf("%d violations", bad_uv))

key <- data.table(hs6 = c("740311", "090111", "100190", "080300"),
                  lo = c(1, 0.5, 0.05, 0.1), hi = c(15, 20, 1.5, 5))
kp <- ds |> filter(hs6 %in% key$hs6, !is.na(uv)) |>
  select(hs6, uv) |> collect() |> as.data.table()
med <- kp[, .(median_uv = median(uv)), by = hs6][key, on = "hs6"]
for (r in seq_len(nrow(med))) {
  m <- med[r]
  note(m$median_uv > m$lo && m$median_uv < m$hi,
       sprintf("Gate C median uv plausible %s", m$hs6),
       sprintf("median %.3f USD/kg (plausible band %g-%g)", m$median_uv, m$lo, m$hi))
}

# --- Gate D: row counts per year -------------------------------------------
cnt <- ds |> count(year) |> collect() |> as.data.table()
for (yr in 1995:2024) {
  csv_n <- as.integer(system2("wc",
    c("-l", file.path(baci_dir, sprintf("BACI_HS92_Y%d_V202601.csv", yr))),
    stdout = TRUE) |> trimws() |> strsplit(" ") |> unlist() |> head(1)) - 1L
  ok <- cnt[year == yr, n] == csv_n
  if (!ok) note(FALSE, sprintf("Gate D rows %d", yr),
                sprintf("csv %d vs parquet %d", csv_n, cnt[year == yr, n]))
}
note(TRUE, "Gate D row counts (only failures printed above)")

cat(sprintf("\n%s\n", if (length(fails)) paste("FAILED GATES:",
    paste(fails, collapse = "; ")) else "ALL GATES PASS"))
quit(status = if (length(fails)) 1 else 0)
