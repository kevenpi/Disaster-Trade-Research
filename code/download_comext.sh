#!/bin/bash
# Download Eurostat Comext monthly bulk files, 2010-01 .. 2026-05.
# Free, no key. Polite: sequential, 1s pause. Skips files already present.
dest="${DISASTER_TRADE_ROOT:-$HOME/disaster-trade}/data/raw/phase2/comext"
mkdir -p "$dest"
base="https://ec.europa.eu/eurostat/api/dissemination/files/?file=comext%2FCOMEXT_DATA%2FPRODUCTS%2F"
fail=0
for y in $(seq 2010 2026); do
  for m in 01 02 03 04 05 06 07 08 09 10 11 12; do
    [ "$y$m" \> "202605" ] && break 2
    f="full_v2_${y}${m}.7z"
    out="$dest/$f"
    if [ -s "$out" ]; then continue; fi
    curl -sL --max-time 300 -o "$out" "${base}${f}" || { echo "FAIL $f"; fail=$((fail+1)); rm -f "$out"; }
    sz=$(stat -f%z "$out" 2>/dev/null || echo 0)
    if [ "$sz" -lt 1000000 ]; then echo "SUSPECT $f size=$sz"; fi
    echo "got $f ($sz bytes)"
    sleep 1
  done
done
echo "done, failures: $fail"
