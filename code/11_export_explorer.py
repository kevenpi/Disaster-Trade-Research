#!/usr/bin/env python3
"""Join the news screen to the annual price screen and write explorer inputs.

Reads only files in this repository (no BACI / EM-DAT / Comext). Every number
in output/explorer_data.js is computed here so the appendix cannot go stale.

Usage (from repo root):
    python3 code/11_export_explorer.py
"""

from __future__ import annotations

import json
import math
import re
from datetime import datetime, timezone
from pathlib import Path

import numpy as np
import pandas as pd
import pyarrow.dataset as ds
import pyarrow.parquet as pq

ROOT = Path(__file__).resolve().parents[1]


def zfill_hs6(s: pd.Series) -> pd.Series:
    return s.astype(str).str.replace(r"\.0$", "", regex=True).str.zfill(6)


def welch_t(x: pd.Series, y: pd.Series) -> dict:
    x = x.dropna()
    y = y.dropna()
    nx, ny = int(len(x)), int(len(y))
    mx, my = float(x.mean()), float(y.mean())
    vx, vy = float(x.var(ddof=1)), float(y.var(ddof=1))
    se = math.sqrt(vx / nx + vy / ny)
    t = (mx - my) / se
    # Welch–Satterthwaite df, two-sided p via normal tail (df is large).
    p = 2.0 * (1.0 - 0.5 * (1.0 + math.erf(abs(t) / math.sqrt(2.0))))
    return {
        "n_x": nx,
        "n_y": ny,
        "mean_x": mx,
        "mean_y": my,
        "median_x": float(x.median()),
        "median_y": float(y.median()),
        "t": t,
        "p": p,
    }


def finite(x):
    if x is None or (isinstance(x, float) and (math.isnan(x) or math.isinf(x))):
        return None
    if pd.isna(x):
        return None
    if isinstance(x, (np.floating, np.integer)):
        x = x.item()
    if isinstance(x, float) and (math.isnan(x) or math.isinf(x)):
        return None
    return x


def main() -> None:
    cand = pq.read_table(ROOT / "data/disaster_product_candidates.parquet").to_pandas()
    price = ds.dataset(ROOT / "data/price_screen_annual", format="parquet").to_table().to_pandas()
    news = pd.read_csv(ROOT / "data/news_screen_verdicts.psv", sep="|")
    monthly = pd.read_csv(ROOT / "output/rederive_chile_740311.csv")
    summary_txt = (ROOT / "output/summary_stats.txt").read_text()
    dim = re.search(
        r"rows:\s*([0-9,]+)\s*\|\s*years:\s*(\d+)\s*\|\s*origins:\s*(\d+)\s*\|\s*destinations:\s*(\d+)\s*\|\s*HS6 products:\s*(\d+)",
        summary_txt,
    )
    uv_line = re.search(
        r"unit value non-missing:\s*([0-9.]+)% of rows \| total value:\s*([0-9.]+) trillion USD",
        summary_txt,
    )
    panel_info = {
        "rows": int(dim.group(1).replace(",", "")),
        "n_years": int(dim.group(2)),
        "years": [1995, 1994 + int(dim.group(2))],
        "origins": int(dim.group(3)),
        "destinations": int(dim.group(4)),
        "hs6": int(dim.group(5)),
        "uv_nonmissing": float(uv_line.group(1)) / 100.0,
        "total_value_trillion_usd": float(uv_line.group(2)),
        "source": "output/summary_stats.txt (phase2_panel_clean)",
    }

    cand["hs6"] = zfill_hs6(cand["hs6"])
    price["hs6"] = zfill_hs6(price["hs6"])
    news["hs6"] = zfill_hs6(news["hs6"])
    news["url"] = news["url"].fillna("").astype(str).str.strip()
    news.loc[news["url"].isin(["", "nan", '""']), "url"] = ""

    desc = cand.drop_duplicates(["dis_no", "hs6"])[
        ["dis_no", "hs6", "description", "country", "subtype",
         "deaths", "affected", "own_v_kusd", "world_v_kusd"]
    ]
    joined = news.merge(price, on=["dis_no", "hs6"], how="left")
    joined = joined.merge(desc, on=["dis_no", "hs6"], how="left")

    out_csv = ROOT / "output/news_price_joined.csv"
    csv_cols = [
        "dis_no", "iso3", "country", "type", "subtype", "start_year", "start_month",
        "hs6", "description", "share", "own_v_kusd", "world_v_kusd",
        "p_o_pre", "p_o_post", "p_w_pre", "p_w_post",
        "effect_annual", "z_annual", "sd_hist",
        "verdict", "evidence", "url", "deaths", "affected",
    ]
    joined[csv_cols].to_csv(out_csv, index=False)

    # --- candidate / price aggregates ---------------------------------------
    ev = price.drop_duplicates("dis_no")
    npe = price.groupby("dis_no").size()

    def type_row(g: pd.DataFrame) -> dict:
        z = g["z_annual"]
        return {
            "type": g.name,
            "n_events": int(g["dis_no"].nunique()),
            "n_pairs": int(len(g)),
            "n_countries": int(g["iso3"].nunique()),
            "med_share": float(g["share"].median()),
            "med_effect": finite(g["effect_annual"].median()),
            "share_z164": float((z.dropna() > 1.64).mean()) if z.notna().any() else None,
        }

    by_type = (
        price.groupby("type", sort=False)
        .apply(type_row, include_groups=False)
        .tolist()
    )
    by_type.sort(key=lambda r: -r["n_pairs"])

    top_cty = (
        price.groupby("iso3")
        .agg(n_pairs=("hs6", "size"), n_events=("dis_no", "nunique"))
        .sort_values("n_pairs", ascending=False)
        .head(12)
        .reset_index()
    )
    iso_country = cand.drop_duplicates("iso3").set_index("iso3")["country"].to_dict()
    top_countries = [
        {
            "iso3": r.iso3,
            "country": iso_country.get(r.iso3, r.iso3),
            "n_pairs": int(r.n_pairs),
            "n_events": int(r.n_events),
            "share_of_pairs": float(r.n_pairs / len(price)),
        }
        for r in top_cty.itertuples()
    ]

    bins = [0.05, 0.10, 0.20, 0.40, 1.01]
    labels = ["5–10%", "10–20%", "20–40%", "40–100%"]
    price = price.copy()
    price["share_bin"] = pd.cut(price["share"], bins, right=False, labels=labels)
    by_share = []
    for lab in labels:
        g = price[price["share_bin"] == lab]
        z = g["z_annual"]
        by_share.append({
            "bin": lab,
            "n": int(len(g)),
            "med_z": finite(z.median()),
            "share_z164": float((z.dropna() > 1.64).mean()) if z.notna().any() else None,
            "med_effect": finite(g["effect_annual"].median()),
        })

    z_all = price["z_annual"]
    eff_all = price["effect_annual"]

    # --- news validation ----------------------------------------------------
    by_verdict = []
    for v, g in joined.groupby("verdict"):
        z = g["z_annual"]
        by_verdict.append({
            "verdict": v,
            "n": int(len(g)),
            "n_z": int(z.notna().sum()),
            "med_z": finite(z.median()),
            "mean_z": finite(z.mean()),
            "p90_z": finite(z.quantile(0.9)),
            "share_z164": float((z.dropna() > 1.64).mean()) if z.notna().any() else None,
            "med_effect": finite(g["effect_annual"].median()),
            "mean_effect": finite(g["effect_annual"].mean()),
            "med_share": finite(g["share"].median()),
        })
    order = {"LINKED": 0, "INDIRECT": 1, "NOT_FOUND": 2}
    by_verdict.sort(key=lambda r: order.get(r["verdict"], 9))

    linked_z = joined.loc[joined.verdict == "LINKED", "z_annual"]
    notfound_z = joined.loc[joined.verdict == "NOT_FOUND", "z_annual"]
    other_z = joined.loc[joined.verdict != "LINKED", "z_annual"]
    val_nf = welch_t(linked_z, notfound_z)
    val_ot = welch_t(linked_z, other_z)

    ev_news = joined.groupby(
        ["dis_no", "iso3", "country", "type", "start_year"], dropna=False
    ).agg(
        n=("hs6", "size"),
        n_linked=("verdict", lambda s: int((s == "LINKED").sum())),
        n_indirect=("verdict", lambda s: int((s == "INDIRECT").sum())),
        n_not_found=("verdict", lambda s: int((s == "NOT_FOUND").sum())),
        max_z=("z_annual", "max"),
        med_z=("z_annual", "median"),
        deaths=("deaths", "first"),
        affected=("affected", "first"),
    ).reset_index()

    def pair_rec(r) -> dict:
        desc_txt = r.description if isinstance(r.description, str) else ""
        return {
            "dis_no": r.dis_no,
            "iso3": None if pd.isna(r.iso3) else r.iso3,
            "country": None if pd.isna(r.country) else r.country,
            "type": None if pd.isna(r.type) else r.type,
            "start_year": finite(r.start_year),
            "hs6": r.hs6,
            "product": desc_txt,
            "share": finite(r.share),
            "effect": finite(r.effect_annual),
            "z": finite(r.z_annual),
            "p_o_pre": finite(r.p_o_pre),
            "p_o_post": finite(r.p_o_post),
            "verdict": r.verdict,
            "evidence": r.evidence if isinstance(r.evidence, str) else "",
            "url": r.url if isinstance(r.url, str) else "",
        }

    pairs = [pair_rec(r) for r in joined.itertuples(index=False)]

    events = []
    for r in ev_news.sort_values(["start_year", "dis_no"]).itertuples(index=False):
        events.append({
            "dis_no": r.dis_no,
            "iso3": None if pd.isna(r.iso3) else r.iso3,
            "country": None if pd.isna(r.country) else r.country,
            "type": None if pd.isna(r.type) else r.type,
            "start_year": finite(r.start_year),
            "n": int(r.n),
            "n_linked": int(r.n_linked),
            "n_indirect": int(r.n_indirect),
            "n_not_found": int(r.n_not_found),
            "max_z": finite(r.max_z),
            "med_z": finite(r.med_z),
            "deaths": finite(r.deaths),
            "affected": finite(r.affected),
        })

    # --- case studies: top candidates + news rows ---------------------------
    def case_block(dis_no: str, n_top: int = 12) -> dict:
        sub = price[price.dis_no == dis_no].sort_values("share", ascending=False)
        meta = cand[cand.dis_no == dis_no].iloc[0]
        top = sub.head(n_top).merge(
            cand.loc[cand.dis_no == dis_no, ["hs6", "description"]].drop_duplicates("hs6"),
            on="hs6", how="left",
        )
        news_rows = [p for p in pairs if p["dis_no"] == dis_no]
        return {
            "dis_no": dis_no,
            "country": meta.country,
            "iso3": meta.iso3,
            "type": meta.type,
            "start_year": finite(meta.start_year),
            "start_month": finite(meta.start_month),
            "deaths": finite(meta.deaths),
            "affected": finite(meta.affected),
            "n_candidates": int(len(sub)),
            "n_z164": int((sub.z_annual > 1.64).sum()),
            "top": [
                {
                    "hs6": r.hs6,
                    "product": r.description if isinstance(r.description, str) else "",
                    "share": finite(r.share),
                    "effect": finite(r.effect_annual),
                    "z": finite(r.z_annual),
                }
                for r in top.itertuples(index=False)
            ],
            "news": news_rows,
        }

    chile_m = [
        {
            "ym": int(r.month),
            "chile": float(r.chile),
            "n_chile": int(r.n_chile),
            "other": float(r.other),
        }
        for r in monthly.itertuples(index=False)
    ]

    data = {
        "generated": datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC"),
        "panel": panel_info,
        "candidates": {
            "threshold": 0.05,
            "n_pairs": int(len(price)),
            "n_events": int(price.dis_no.nunique()),
            "n_iso3": int(price.iso3.nunique()),
            "n_hs6": int(price.hs6.nunique()),
            "year_min": int(price.start_year.min()),
            "year_max": int(price.start_year.max()),
            "per_event": {
                "mean": float(npe.mean()),
                "median": float(npe.median()),
                "p25": float(npe.quantile(0.25)),
                "p75": float(npe.quantile(0.75)),
                "max": int(npe.max()),
            },
            "by_type": by_type,
            "top_countries": top_countries,
        },
        "price": {
            "n": int(len(price)),
            "n_effect": int(eff_all.notna().sum()),
            "n_z": int(z_all.notna().sum()),
            "med_effect": finite(eff_all.median()),
            "mean_effect": finite(eff_all.mean()),
            "share_effect_pos": float((eff_all.dropna() > 0).mean()),
            "share_z164": float((z_all.dropna() > 1.64).mean()),
            "share_z_neg164": float((z_all.dropna() < -1.64).mean()),
            "share_abs_z164": float((z_all.dropna().abs() > 1.64).mean()),
            "med_z": finite(z_all.median()),
            "by_share": by_share,
        },
        "news": {
            "n_pairs": int(len(joined)),
            "n_events": int(joined.dis_no.nunique()),
            "n_hs6": int(joined.hs6.nunique()),
            "n_linked": int((joined.verdict == "LINKED").sum()),
            "n_indirect": int((joined.verdict == "INDIRECT").sum()),
            "n_not_found": int((joined.verdict == "NOT_FOUND").sum()),
            "n_events_linked": int((ev_news.n_linked > 0).sum()),
            "n_events_indirect": int((ev_news.n_indirect > 0).sum()),
            "n_with_z": int(joined.z_annual.notna().sum()),
            "by_verdict": by_verdict,
            "linked_vs_notfound": val_nf,
            "linked_vs_other": val_ot,
            "n_linked_z164": int(((joined.verdict == "LINKED") & (joined.z_annual > 1.64)).sum()),
        },
        "pairs": pairs,
        "events": events,
        "cases": {
            "chile2010": {**case_block("2010-0091-CHL"), "monthly_cu": chile_m},
            "thailand2011": case_block("2011-0326-THA"),
            "japan2011": case_block("2011-0082-JPN", n_top=10),
            "spain2022": case_block("2022-0465-ESP"),
            "pakistan2022": case_block("2022-0405-PAK"),
        },
    }

    js_path = ROOT / "output/explorer_data.js"
    payload = json.dumps(data, ensure_ascii=False, allow_nan=False)
    js_path.write_text("window.DATA = " + payload + ";\n", encoding="utf-8")

    log = [
        f"wrote {out_csv.relative_to(ROOT)} ({len(joined)} news-screened pairs)",
        f"wrote {js_path.relative_to(ROOT)} ({js_path.stat().st_size:,} bytes)",
        f"candidates: {data['candidates']['n_events']} events, "
        f"{data['candidates']['n_pairs']:,} pairs",
        f"price screen: median effect {data['price']['med_effect']:.4f}; "
        f"share z>1.64 {data['price']['share_z164']:.3f}",
        f"news: LINKED {data['news']['n_linked']} / {data['news']['n_pairs']}; "
        f"LINKED vs NOT_FOUND t={val_nf['t']:.2f} p={val_nf['p']:.3f}",
        f"LINKED with z>1.64: {data['news']['n_linked_z164']}",
    ]
    (ROOT / "output/explorer_build_log.txt").write_text("\n".join(log) + "\n")
    print("\n".join(log))


if __name__ == "__main__":
    main()
