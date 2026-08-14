# Phase 2: disaster -> candidate affected products (Benny's step 4).
# "Consider only the products that the focal country that experiences the
#  disaster is a major exporter of (> X% of total global exports)."
#
# For each EM-DAT event (country, start year/month, type), list HS6
# products where the country's share of WORLD exports exceeded X% in the
# year BEFORE the event (pre-determined, so the disaster can't affect the
# share used for selection). X defaults to 5%; the share itself is kept
# so any threshold can be applied downstream ("play around with the
# threshold" — Benny).
#
# This produces the CANDIDATE list only. Flagging actually-affected
# products (LLM/news search + price response) is the next step and
# happens per-candidate.
#
# Output: data/processed/disaster_product_candidates.parquet + a CSV
# sample for eyeballing, log in phase2/output/.

suppressPackageStartupMessages({
  library(data.table); library(arrow); library(dplyr)
})

root <- Sys.getenv("DISASTER_TRADE_ROOT", unset = "")
if (!nzchar(root)) root <- path.expand("~/disaster-trade")
X_THRESHOLD <- 0.05

# --- World export shares by origin x hs6 x year (from clean annual panel)
ds <- open_dataset(file.path(root, "data/processed/phase2_panel_clean"))
exp_ohy <- ds |>
  group_by(iso3_o, hs6, year) |>
  summarise(v = sum(value_kusd), .groups = "drop") |>
  collect() |> as.data.table()
exp_ohy[, world_v := sum(v), by = .(hs6, year)]
exp_ohy[, share := v / world_v]

# --- EM-DAT events -----------------------------------------------------
em <- as.data.table(readxl::read_excel(
  file.path(root, "data/raw/emdat/public_emdat_2026-07-06.xlsx")))
setnames(em, c("DisNo.", "Disaster Type", "Disaster Subtype", "ISO",
               "Country", "Start Year", "Start Month", "Total Deaths",
               "Total Affected"),
         c("dis_no", "type", "subtype", "iso3", "country", "start_year",
           "start_month", "deaths", "affected"))
em <- em[`Disaster Group` == "Natural" &
           start_year >= 1996 & start_year <= 2024,
         .(dis_no, type, subtype, iso3, country, start_year, start_month,
           deaths, affected)]
# NOTE: the public EM-DAT download only contains events from 2000 onward,
# so despite the 1996 filter bound the effective coverage is 2000-2024.
cat(sprintf("EM-DAT natural events (effective %d-%d): %d rows (event x country)\n",
            min(em$start_year), max(em$start_year), nrow(em)))

# BACI reports Taiwan under "Other Asia, nes" (code 490, iso3 "S19");
# EM-DAT uses TWN. Remap so Taiwan's disasters (69 events; quakes x
# electronics is the canonical supply-shock case) aren't silently lost.
# Approximation: S19 includes a small non-Taiwan residual.
em[iso3 == "TWN", iso3 := "S19"]

# --- Join: country's share in the year BEFORE the event ----------------
em[, share_year := start_year - 1L]
cand <- merge(em,
              exp_ohy[, .(iso3 = iso3_o, hs6, share_year = year, share,
                          world_v_kusd = world_v, own_v_kusd = v)],
              by = c("iso3", "share_year"), allow.cartesian = TRUE)
cand <- cand[share > X_THRESHOLD]

# product names
pc <- fread(file.path(root, "data/raw/baci/product_codes_HS92_V202601.csv"),
            colClasses = "character")
cand <- merge(cand, pc, by.x = "hs6", by.y = "code", all.x = TRUE)
setorder(cand, dis_no, -share)

out <- file.path(root, "data/processed/disaster_product_candidates.parquet")
write_parquet(cand, out)
fwrite(cand[iso3 == "CHL" & type == "Earthquake"],
       file.path(root, "phase2/output/candidates_sample_chile_quakes.csv"))

n_nomatch <- uniqueN(em[!exp_ohy[, .(iso3 = iso3_o, share_year = year)],
                        on = c("iso3", "share_year")]$dis_no)
log <- c(
  sprintf("threshold X = %.0f%% of world exports, share measured at t-1", 100 * X_THRESHOLD),
  sprintf("events with >=1 candidate product: %d of %d",
          uniqueN(cand$dis_no), uniqueN(em$dis_no)),
  sprintf("events with NO (iso3, share_year) match in panel (territories not separate BACI reporters, e.g. PRI/REU; SACU pre-2000 under ZA1): %d",
          n_nomatch),
  sprintf("total candidate (event x product) pairs: %d", nrow(cand)),
  sprintf("median candidates per flagged event: %.0f",
          cand[, .N, by = dis_no][, median(N)]),
  "sanity: Chile earthquakes -> copper?",
  capture.output(print(cand[iso3 == "CHL" & type == "Earthquake" &
                              substr(hs6, 1, 4) %in% c("7402", "7403"),
                            .(dis_no, start_year, hs6, share = round(share, 3))]))
)
writeLines(log, file.path(root, "phase2/output/disaster_candidates_log.txt"))
cat(paste(log, collapse = "\n"), "\n")
