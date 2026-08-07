# Sample: one event through the full Phase-2 pipeline

Event **2010-0091-CHL** — Chile earthquake (Maule, Feb 27 2010, magnitude 8.8).
Every number below is computed from data on disk at generation time.

## 1. Candidate products (share of world exports in 2009, the year BEFORE)

87 candidate HS6 products with share > 5%. Top 10:

| hs6 | product | world share 2009 |
|---|---|---|
| 280120 | Iodine | 62.6% |
| 283691 | Carbonates: lithium carbonate | 58.5% |
| 310250 | Fertilizers, mineral or chemical: nitrogenous, sodium nitrat | 56.6% |
| 030321 | Fish: trout (salmo trutta, salmo gairdneri, salmo clarki, sa | 56.0% |
| 261310 | Molybdenum ores and concentrates: roasted | 42.2% |
| 740311 | Copper: refined, unwrought, cathodes and sections of cathode | 37.1% |
| 030322 | Fish: Atlantic salmon (salmo salar) and Danube salmon (hucho | 36.5% |
| 283421 | Nitrates: of potassium | 36.2% |
| 850920 | Electro-mechanical domestic appliances: floor polishers with | 32.1% |
| 740200 | Copper: unrefined, copper anodes for electrolytic refining | 31.7% |

## 2. Annual price screen (BACI, USD/kg): copper codes

effect = [dlog origin price 2009->2011] - [dlog world-excl-Chile price]; z = effect / (pre-2010 volatility of that diff x sqrt(2))

| hs6 | p Chile 2009 | p Chile 2011 | p world 2009 | p world 2011 | effect | z |
|---|---|---|---|---|---|---|
| 740311 | 5.34 | 9.04 | 5.35 | 9.09 | -0.0036 | -0.07 |
| 740200 | 4.67 | 9.64 | 7.70 | 11.54 | +0.3201 | +1.21 |
| 740319 | 4.98 | 8.95 | 6.60 | 9.75 | +0.1949 | +1.48 |

## 3. News screen verdicts (contemporaneous, date-verified)

- **740311 — LINKED**: Copper production halted at central-Chile mines/refineries after quake/power outage, resumed as power returned; heavily covered, moved world prices <https://www.britannica.com/event/Chile-earthquake-of-2010>
- **740200 — INDIRECT**: Same copper-industry halt reports; nothing anode/blister-specific <https://www.britannica.com/event/Chile-earthquake-of-2010>
- **740319 — INDIRECT**: Same generic copper-output-halted coverage, not differentiated by subtype <https://www.britannica.com/event/Chile-earthquake-of-2010>

## 4. Monthly EU import unit values, copper cathodes 740311 (Comext, EUR/kg)

Median across EU reporter x partner flows; quake month = 2010-02.
(An earlier draft of this table showed integer prices — that exposed an
integer64 truncation bug in the panel build, now fixed; see DECISIONS.md #14.)

| month | from Chile | from all other origins | Chile flows (n) |
|---|---|---|---|
| 2010-01 | 4.924 | 5.121 | 6 |
| 2010-02 **(quake)** | 5.096 | 5.119 | 6 |
| 2010-03 | 5.130 | 5.517 | 6 |
| 2010-04 | 5.697 | 5.777 | 7 |
| 2010-05 | 5.625 | 5.622 | 7 |
| 2010-06 | 5.646 | 5.480 | 6 |
| 2010-07 | 5.367 | 5.408 | 6 |
| 2010-08 | 5.395 | 5.569 | 6 |
| 2010-09 | 5.795 | 5.868 | 6 |
| 2010-10 | 5.728 | 6.014 | 6 |
| 2010-11 | 6.044 | 6.231 | 7 |
| 2010-12 | 6.418 | 6.545 | 5 |
| 2011-01 | 7.023 | 7.167 | 6 |
| 2011-02 | 7.202 | 7.249 | 6 |

Generated 2026-08-07 10:40 from files in data/processed/.

Verified 2026-08-07: the 14 panel months were rebuilt with the fixed
build script (integer64 fix + zero-value uv→NA, DECISIONS.md #14/#16);
sanity gates A–C PASS (gate D reports the panel as partial — expected,
only the sample window is built); every number in the section-4 table
was independently re-derived from the raw Comext 7z files through a
separate code path (values parsed as character, not integer64) and
matches exactly — see rederive_chile_740311.csv.
