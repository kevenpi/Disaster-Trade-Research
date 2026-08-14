# Phase 2 sanity gates on the MONTHLY EU panel (Comext). All must PASS.
# Gate A: 5 random panel cells re-derived from the raw .dat inside the 7z.
# Gate B: one reporter-month export total reconciles raw vs panel.
# Gate C: uv positive/finite; plausible medians for the 4 key products
#         (EUR/kg; EUR-USD within ~0.7-1.6 of the USD bands historically,
#         so bands are set wide).
# Gate D: panel month files == downloaded non-empty 7z months.
# Exits non-zero on any failure.

suppressPackageStartupMessages({
  library(data.table); library(arrow); library(dplyr)
})
set.seed(20260807)

root <- Sys.getenv("DISASTER_TRADE_ROOT", unset = "")
if (!nzchar(root)) root <- path.expand("~/disaster-trade")
raw_dir <- file.path(root, "data/raw/phase2/comext")
pan_dir <- file.path(root, "data/processed/phase2_panel_monthly_eu")
ds <- open_dataset(pan_dir)
fails <- character(0)
note <- function(ok, label, detail = "") {
  cat(sprintf("[%s] %s %s\n", if (ok) "PASS" else "FAIL", label, detail))
  if (!ok) fails <<- c(fails, label)
}

months_panel <- sort(sub("month=(\\d{6})\\.parquet", "\\1",
                         list.files(pan_dir, pattern = "parquet$")))
read_raw_month <- function(ym) {
  inner <- sprintf("full_%s.dat", ym)
  archive::archive_extract(file.path(raw_dir, sprintf("full_v2_%s.7z", ym)),
                           dir = tempdir(), files = inner)
  dt <- fread(file.path(tempdir(), inner),
              select = c("REPORTER", "PARTNER", "PRODUCT_NC", "FLOW",
                         "VALUE_EUR", "QUANTITY_KG"),
              colClasses = list(character = "PRODUCT_NC"))
  file.remove(file.path(tempdir(), inner))
  # force double: integer64 columns silently truncate mixed arithmetic
  # (the bug this gate exists to catch — do not share the pipeline's types)
  dt[, `:=`(VALUE_EUR = as.numeric(VALUE_EUR),
            QUANTITY_KG = as.numeric(QUANTITY_KG))]
  dt[nchar(PRODUCT_NC) == 8 & grepl("^\\d{8}$", PRODUCT_NC)]
}

# --- Gate A: 5 random cells (re-derive HS6 aggregate from CN8 raw) ---------
for (ym in sample(months_panel, 5)) {
  raw <- read_raw_month(ym)
  raw[, hs6 := substr(PRODUCT_NC, 1, 6)]
  cell <- raw[sample(.N, 1), .(REPORTER, PARTNER, FLOW, hs6)]
  sub <- raw[cell, on = .(REPORTER, PARTNER, FLOW, hs6)]
  # same DEFINITION as the build (uv needs positive value AND quantity);
  # independently coded — see the type-handling note above
  sub[, uv8 := fifelse(QUANTITY_KG > 0 & VALUE_EUR > 0,
                       VALUE_EUR / QUANTITY_KG, NA_real_)]
  w <- sub[!is.na(uv8), QUANTITY_KG]
  exp_uv <- if (length(w) && sum(w) > 0)
    sub[!is.na(uv8), sum(uv8 * QUANTITY_KG) / sum(QUANTITY_KG)] else NA_real_
  yy <- as.integer(substr(ym, 1, 4)); mm <- as.integer(substr(ym, 5, 6))
  c_rep <- cell$REPORTER; c_par <- cell$PARTNER
  c_flow <- cell$FLOW; c_hs6 <- cell$hs6
  p <- ds |> filter(year == yy, month == mm,
                    iso2_o == c_rep, iso2_d == c_par,
                    flow == c_flow, hs6 == c_hs6) |> collect()
  ok <- nrow(p) == 1 &&
    isTRUE(all.equal(p$value_keur, sub[, sum(VALUE_EUR)] / 1000)) &&
    isTRUE(all.equal(p$qty_tons, sub[, sum(QUANTITY_KG)] / 1000)) &&
    ((is.na(p$uv) && is.na(exp_uv)) || isTRUE(all.equal(p$uv, exp_uv)))
  note(ok, sprintf("Gate A %s %s->%s f%s %s", ym, cell$REPORTER, cell$PARTNER,
                   cell$FLOW, cell$hs6),
       sprintf("raw v=%.3f uv=%.4f | panel v=%.3f uv=%.4f",
               sub[, sum(VALUE_EUR)]/1000, exp_uv, p$value_keur[1], p$uv[1]))
  rm(raw, sub); gc(verbose = FALSE)
}

# --- Gate B: one reporter-month export total -------------------------------
ym <- sample(months_panel, 1)
raw <- read_raw_month(ym)
rep_pick <- raw[FLOW == 2, .N, by = REPORTER][order(-N)][1, REPORTER]
raw_total <- raw[REPORTER == rep_pick & FLOW == 2, sum(VALUE_EUR)] / 1000
yy <- as.integer(substr(ym, 1, 4)); mm <- as.integer(substr(ym, 5, 6))
pan_total <- ds |> filter(year == yy, month == mm,
                          iso2_o == rep_pick, flow == 2) |>
  summarise(v = sum(value_keur)) |> collect() |> pull(v)
note(isTRUE(all.equal(raw_total, pan_total)),
     sprintf("Gate B %s exports %s", rep_pick, ym),
     sprintf("raw %.0f kEUR vs panel %.0f kEUR", raw_total, pan_total))
rm(raw); gc(verbose = FALSE)

# --- Gate C: uv sanity ------------------------------------------------------
bad <- ds |> filter(!is.na(uv), uv <= 0 | is.infinite(uv)) |>
  summarise(n = n()) |> collect() |> pull(n)
note(bad == 0, "Gate C uv positive & finite", sprintf("%d violations", bad))
key <- data.table(hs6 = c("740311", "090111", "100190", "080300"),
                  lo = c(1, 0.4, 0.04, 0.08), hi = c(20, 25, 2, 6))
kp <- ds |> filter(hs6 %in% key$hs6, !is.na(uv), flow == 1) |>
  select(hs6, uv) |> collect() |> as.data.table()
med <- kp[, .(m = median(uv)), by = hs6][key, on = "hs6"]
for (r in seq_len(nrow(med)))
  note(med$m[r] > med$lo[r] && med$m[r] < med$hi[r],
       sprintf("Gate C median %s", med$hs6[r]),
       sprintf("%.3f EUR/kg (band %g-%g)", med$m[r], med$lo[r], med$hi[r]))

# --- Gate D: month coverage -------------------------------------------------
dl <- list.files(raw_dir, pattern = "^full_v2_\\d{6}\\.7z$")
dl <- dl[file.size(file.path(raw_dir, dl)) > 1e6]
dl_months <- sort(sub("full_v2_(\\d{6})\\.7z", "\\1", dl))
missing <- setdiff(dl_months, months_panel)
note(length(missing) == 0, "Gate D all downloaded months in panel",
     if (length(missing)) paste("missing:", paste(missing, collapse = ","))
     else sprintf("%d months", length(months_panel)))

cat(sprintf("\n%s\n", if (length(fails)) paste("FAILED:", paste(fails, collapse = "; "))
    else "ALL GATES PASS"))
quit(status = if (length(fails)) 1 else 0)
