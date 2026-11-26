#!/usr/bin/env bash
# Pod-side: install deps, clone FixMyCrypto, assemble kernel, build, validate vs oracle, benchmark.
set -e
echo "== deps =="
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq && apt-get install -y -qq ocl-icd-opencl-dev clinfo build-essential git curl >/dev/null
nvidia-smi --query-gpu=name --format=csv,noheader; clinfo -l 2>/dev/null | head -3 || true
echo "== fixmycrypto fragments =="
[ -d fmc ] || git clone --depth 1 -q https://github.com/fixmycrypto/FixMyCrypto.git fmc
echo "== wordlist =="
[ -f english.txt ] || curl -sL https://raw.githubusercontent.com/bitcoin/bips/master/bip-0039/english.txt -o english.txt
python3 gen_wordlist.py
echo "== assemble kernel =="
python3 assemble.py fmc/src/opencl/bip39-solver
echo "== build =="
cc -O3 -o val val.c -lOpenCL && cc -O3 -o bench bench.c -lOpenCL && cc -O3 -o gpusearch host.c -lOpenCL
echo "== VALIDATE (GPU vs oracle, 50 phrases) =="
./val 50 0 | awk '{print $1,$2}' > gpu50.txt
if diff -q gpu50.txt expected50.txt >/dev/null; then echo "VALIDATE_OK"; else echo "VALIDATE_FAIL"; diff gpu50.txt expected50.txt | head; fi
echo "== BENCHMARK (search kernel throughput) =="
./bench 200000
./bench 1000000
echo "== DONE =="
