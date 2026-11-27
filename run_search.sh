#!/usr/bin/env bash
# Pod-side: build the engine, validate 50/50, then launch the resumable Tier-1
# search in the background (checkpointed, status.json for the dashboard,
# auto-stops + writes HIT.txt on a match). Safe to re-run: resumes from
# build/checkpoint.txt. Usage: bash run_search.sh [batch_millions=16]
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
BATCH="${1:-16}"
RESUME="${2:-}"   # optional starting index, to resume on a fresh pod (no volume)
echo "== deps =="
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq && apt-get install -y -qq ocl-icd-opencl-dev clinfo build-essential curl python3 >/dev/null
nvidia-smi --query-gpu=name,driver_version --format=csv,noheader || true

B="$HERE/build"
# Preserve checkpoint AND the cached device binary across rebuilds (instant resume)
CK=""; [ -f "$B/checkpoint.txt" ] && CK="$(cat "$B/checkpoint.txt")"
KBIN=""; [ -f "$B/kernel.bin" ] && { cp "$B/kernel.bin" /tmp/kernel.bin.keep && KBIN=1; }
echo "== flat build dir (resume index: ${CK:-0}, cached kernel: ${KBIN:-no}) =="
rm -rf "$B"; mkdir -p "$B"
[ -n "$KBIN" ] && cp /tmp/kernel.bin.keep "$B/kernel.bin"
cp "$HERE"/kernels/uf/*.cl "$B"/
[ -f "$HERE/english.txt" ] || curl -sL https://raw.githubusercontent.com/bitcoin/bips/master/bip-0039/english.txt -o "$HERE/english.txt"
cp "$HERE/english.txt" "$B"/
python3 - "$B" <<'PY'
import sys
from pathlib import Path
b=Path(sys.argv[1]); w=b.joinpath("english.txt").read_text().split(); assert len(w)==2048
blob="".join(w); offs=[0]
for x in w: offs.append(offs[-1]+len(x))
o=["#ifndef WORDLIST_CL","#define WORDLIST_CL","#define WL_N 2048",f"#define WL_BLOB_LEN {len(blob)}",
   f"__constant uchar WL_BYTES[{len(blob)}]={{{','.join(str(ord(c)) for c in blob)}}};",
   f"__constant ushort WL_OFF[{len(offs)}]={{{','.join(map(str,offs))}}};","#endif"]
b.joinpath("wordlist.cl").write_text("\n".join(o)+"\n"); print("wordlist.cl ok")
PY
[ -n "$CK" ] && echo "$CK" > "$B/checkpoint.txt"
# explicit resume index (fresh pod with no prior build dir) wins if higher
if [ -n "$RESUME" ]; then
  cur="$(cat "$B/checkpoint.txt" 2>/dev/null || echo 0)"
  if [ "$RESUME" -gt "${cur:-0}" ] 2>/dev/null; then echo "$RESUME" > "$B/checkpoint.txt"; fi
  echo "resume index set to $(cat "$B/checkpoint.txt")"
fi

echo "== build =="
cc -O3 -o "$B/ufval"    "$HERE/ufval.c"  -lOpenCL
cc -O3 -o "$B/ufsearch" "$HERE/ufhost.c" -lOpenCL

cd "$B"
echo "== VALIDATE (50/50 vs oracle; also compiles + caches kernel.bin) =="
./ufval 50 0 | awk '{print $1,$2}' > gpu50.txt
if diff -q gpu50.txt "$HERE/expected50.txt" >/dev/null; then echo "VALIDATE_OK";
else echo "VALIDATE_FAIL — not launching search"; diff gpu50.txt "$HERE/expected50.txt" | head; exit 1; fi

echo "== LAUNCH resumable search (batch ${BATCH}M, checkpoint.txt, status.json) =="
nohup ./ufsearch checkpoint.txt "$BATCH" > search.log 2>&1 &
echo "search pid $!  (tail $B/search.log ; cat $B/status.json)"

echo "== LAUNCH dashboard HTTP server on :8888 =="
cp "$HERE/dashboard.html" "$B"/ 2>/dev/null || true
# seed a status.json so the page has data instantly
[ -f status.json ] || echo '{"index":0,"total":94443148800,"pct":0,"rate":0,"elapsed":0,"eta":0,"found":null}' > status.json
pkill -f 'http.server 8888' 2>/dev/null || true
nohup python3 -m http.server 8888 --bind 0.0.0.0 > httpd.log 2>&1 &
echo "dashboard pid $!  ->  /dashboard.html on port 8888"
sleep 2; head -3 search.log 2>/dev/null || true
