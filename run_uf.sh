#!/usr/bin/env bash
# Pod-side: build the UltrafastSecp256k1-based engine, validate vs oracle, benchmark.
# No FixMyCrypto clone — the 10 UF kernel files are vendored in kernels/uf/.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
echo "== deps =="
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq && apt-get install -y -qq ocl-icd-opencl-dev clinfo build-essential curl python3 >/dev/null
nvidia-smi --query-gpu=name,driver_version --format=csv,noheader || true
clinfo -l 2>/dev/null | head -5 || true

echo "== flat build dir =="
B="$HERE/build"; rm -rf "$B"; mkdir -p "$B"
cp "$HERE"/kernels/uf/*.cl "$B"/           # 10 UF kernels + pools.cl + ufsearch.cl
[ -f "$HERE/english.txt" ] || curl -sL https://raw.githubusercontent.com/bitcoin/bips/master/bip-0039/english.txt -o "$HERE/english.txt"
cp "$HERE/english.txt" "$B"/
python3 - "$B" <<'PY'
import sys
from pathlib import Path
b=Path(sys.argv[1]); w=b.joinpath("english.txt").read_text().split(); assert len(w)==2048
blob="".join(w); offs=[0]
for x in w: offs.append(offs[-1]+len(x))
o=["#ifndef WORDLIST_CL","#define WORDLIST_CL",
   "#define WL_N 2048", f"#define WL_BLOB_LEN {len(blob)}",
   f"__constant uchar WL_BYTES[{len(blob)}]={{{','.join(str(ord(c)) for c in blob)}}};",
   f"__constant ushort WL_OFF[{len(offs)}]={{{','.join(map(str,offs))}}};","#endif"]
b.joinpath("wordlist.cl").write_text("\n".join(o)+"\n"); print("wordlist.cl ok")
PY

echo "== build (reads ufsearch.cl, -I .) =="
cc -O3 -o "$B/ufval"  "$HERE/ufval.c"  -lOpenCL
cc -O3 -o "$B/ufbench" "$HERE/ufbench.c" -lOpenCL
cc -O3 -o "$B/ufseed" "$HERE/ufseed.c" -lOpenCL
cc -O3 -o "$B/ufsearch" "$HERE/ufhost.c" -lOpenCL

cd "$B"
echo "== VALIDATE (GPU vs oracle, 50 phrases) =="
./ufval 50 0 | awk '{print $1,$2}' > gpu50.txt
if diff -q gpu50.txt "$HERE/expected50.txt" >/dev/null; then echo "VALIDATE_OK";
else echo "VALIDATE_FAIL"; diff gpu50.txt "$HERE/expected50.txt" | head -20;
  echo "== SEED DIAG (index 0 should start dfc14c7d3c84103e) =="; ./ufseed 2 0; fi

echo "== BENCHMARK (search-kernel throughput; kernel.bin cached by VALIDATE step) =="
./ufbench 2000000 || true
./ufbench 8000000 || true
./ufbench 32000000 || true
./ufbench 32000000 256 || true
echo "== DONE =="
