# Natural Disasters and Trade — Phase 2

Phase 2 of a Stanford research project on external shocks and trade
(Keven Pi). The longer-run goal is a comparison with armed conflict
(UCDP). This repository is the **public data share** for the product
screen, not the Phase 1 PPML chapter-level estimates.

Phase 2 asks which HS-6 products were actually disrupted when a natural
disaster struck an exporting country. The screen has three layers:

1. **Candidates.** Products for which the disaster country already held
   more than 5% of world exports in the year *before* the event.
2. **Annual prices.** Whether that origin’s unit value rose relative to
   the rest of the world between the year before and the year after.
3. **News.** For the largest events, a contemporaneous, date-verified
   source that names both the EM-DAT event and the product family.

Interactive appendix: open `output/explorer.html` (or the Vercel site).
Every number on that page is computed from the files in `data/` by
`code/11_export_explorer.py`.

## What the screen found

These figures are from the files on disk, regenerated 2026-08-14:

- **9,747** natural-disaster events and **5,246,255** event–product
  pairs (2000–2024), 186 exporters, 5,018 HS-6 codes. Median 73
  candidate products per event; the mean is 538 because China and the
  United States clear the 5% threshold in thousands of codes (together
  ~67% of all pairs).
- The **annual price screen is almost centered at zero.** Median
  origin-versus-world log-price effect −0.001. Among pairs with a
  z-score, 4.1% have *z* > 1.64 and 3.6% have *z* < −1.64 — close to
  Gaussian tails. Raising the export-share cutoff does not shift this.
- The **news screen is sparse and strict.** 954 pairs on 105 large
  events: 30 LINKED, 147 INDIRECT, 777 NOT_FOUND. Only 18 events have
  at least one LINKED product.
- News-linked products have a modestly higher mean annual *z* than
  NOT_FOUND products (0.35 vs −0.09; Welch *t* = 2.36, *p* ≈ 0.018).
  That does **not** make *z* > 1.64 a classifier: **1 of 27** LINKED
  pairs with a z-score clears it. Chilean copper cathodes after the
  2010 Maule earthquake are LINKED in the news and have *z* = −0.07
  annually, because a days-to-weeks halt is averaged away in a
  year-before versus year-after window.

The practical implication is that the annual z-score cannot define an
affected product. The news screen is the higher-quality label on a
small set of events; monthly EU import unit values (Comext, 2010–)
are the intended statistical counterpart. The monthly panel is not in
this GitHub share; `output/rederive_chile_740311.csv` is the public
check that the monthly copper-cathode build matches an independent
parse of the raw Comext files.

## Data in this repository

| File | What it is |
|---|---|
| `data/disaster_product_candidates.parquet` | Event × HS-6 candidates (share > 5% at *t*−1), with EM-DAT fields and BACI product names |
| `data/price_screen_annual/` | Annual origin-versus-world price screen (two parquet parts; GitHub 100 MB limit). Read with `arrow::open_dataset("data/price_screen_annual")` or `pyarrow.dataset.dataset(...)` |
| `data/pair_price_series_annual.parquet` | Origin × HS-6 × year median prices (origin and rest-of-world) used to build the screen |
| `data/news_screen_verdicts.psv` | Pipe-delimited news verdicts (LINKED / INDIRECT / NOT_FOUND) plus evidence and URL |
| `output/news_price_joined.csv` | The 954 news-screened pairs joined to the annual screen (written by `code/11_export_explorer.py`) |
| `output/SAMPLE-chile-2010.md` | One event walked through every layer, including monthly Comext |
| `output/summary_stats.txt` | Cleaned BACI panel dimensions (the 270-million-row panel itself is not in the share) |
| `output/prices_key_products*.png` | World unit-value sanity plots for copper, coffee, wheat, bananas |

Not included (~tens of GB): raw BACI CSVs, EM-DAT xlsx, Comext 7z
files, the cleaned annual panel, and the monthly EU panel.

## Pipeline (run in order, locally)

Scripts default to `~/disaster-trade`. Override with
`DISASTER_TRADE_ROOT=/path/to/clone`.

Raw inputs (not in git):

1. BACI HS92 V202601, 1995–2024, into `data/raw/baci/`
   ([CEPII](http://www.cepii.fr/CEPII/en/bdd_modele/bdd_modele_item.asp?id=37)).
2. EM-DAT natural disasters into `data/raw/emdat/`
   ([public.emdat.be](https://public.emdat.be)).
3. Optional, 2010+: Eurostat Comext monthly bulk into
   `data/raw/phase2/comext/` (`code/download_comext.sh`).

| Script | Purpose |
|---|---|
| `code/01_build_panel.R` | BACI → origin × destination × HS-6 × year parquet |
| `code/02_clean_unit_values.R` | TUV-style unit-value flags (Berthou & Emlinger 2011) |
| `code/03_descriptives.R` | Panel dimensions and key-product price plots |
| `code/04_sanity_gates.R` | Cell-level reconciliation against raw BACI; must PASS |
| `code/06_disaster_candidates.R` | EM-DAT × pre-event world-export share > 5% |
| `code/08_price_response_screen.R` | Annual origin-versus-world log-price effect and *z* |
| `code/05_build_monthly_comext.R` | CN-8 unit values, quantity-weighted to HS-6 |
| `code/07_sanity_gates_monthly.R` | Independent re-derivation of Comext cells; must PASS |
| `code/09_price_response_monthly.R` | Six-month post vs pre, EU imports from the origin vs others |
| `code/10_descriptives_monthly.R` | Monthly sanity plots (HS vintage splits bananas/wheat in 2012) |
| `code/11_export_explorer.py` | Join news + annual screen; write this appendix’s data object |

Specification notes that affect interpretation:

- Unit value = BACI `v/q` = thousands of USD / metric tons = USD/kg.
- Taiwan disasters (EM-DAT `TWN`) are remapped to BACI `S19`.
- 2024 events have no *t*+1 year in BACI V202601, so annual effects
  are missing by construction.
- Comext follows the CN vintage of each year; copper 740311 and coffee
  090111 are stable, bananas and wheat recode in HS2012 and are plotted
  as separate segments.
- Comext values are EUR. Do not mix with BACI USD without converting.

## Rebuild the appendix

```bash
pip install pandas pyarrow
python3 code/11_export_explorer.py
```

Then open `output/explorer.html` (needs `output/explorer_data.js` next
to it). Serve the repo root if you want `/output/explorer.html` as a
URL, e.g. `python3 -m http.server 8787`.

## Phase 1

Phase 1 estimated PPML models of export *composition* (exporter ×
HS-chapter × year, 2001–2024) for floods, droughts, earthquakes, and
storms. That code, the fitted models, and the old explorer were replaced
by this data share on 7 August 2026. The git history still contains them
(`8a0ee42` and earlier).
