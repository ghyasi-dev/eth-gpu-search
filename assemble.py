"""Assemble search_full.cl from the extracted FixMyCrypto fragments + our glue.

Order follows FixMyCrypto OpenCL.cs:196. We strip FixMyCrypto's own __kernel
entry points (pbkdf2_*, bip32_derive_*) because our single `search` kernel uses
its FUNCTIONS (hmac_sha512, derivation helpers), not those kernels — and those
kernels carry __global/__private address-space mismatches Apple's compiler
rejects. Program-scope `static const` -> `__constant`.
"""
import re, sys
from pathlib import Path

FMC = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(
    "/private/tmp/claude-501/-Users-tamim-Downloads-ethpuz/111febd7-415d-4c6c-b640-110501951a56/scratchpad/fmc/src/opencl/bip39-solver")
HERE = Path(__file__).resolve().parent
K = HERE / "kernels"

def load_fragments():
    frag = {}
    for cs in ["sha.cs", "secp256k1.cs", "bip39-solver.cs"]:
        txt = (FMC / cs).read_text()
        for m in re.finditer(r'public static string (\w+)\s*=\s*@"(.*?)"\s*;', txt, re.S):
            frag[m.group(1)] = m.group(2).replace('""', '"')
    return frag

def strip_kernels(code):
    """Remove every __kernel void ...(...){...} block (brace-matched)."""
    out = []; i = 0
    while True:
        k = code.find("__kernel", i)
        if k < 0:
            out.append(code[i:]); break
        out.append(code[i:k])
        b = code.find("{", k); depth = 0; j = b
        while j < len(code):
            if code[j] == '{': depth += 1
            elif code[j] == '}':
                depth -= 1
                if depth == 0: break
            j += 1
        i = j + 1
    return "".join(out)

def main():
    frag = load_fragments()
    order = ["common_cl","secp256k1_common_cl","secp256k1_scalar_cl","secp256k1_field_cl",
             "secp256k1_group_cl","secp256k1_preq_cl","secp256k1_cl","sha2_cl","pbkdf2_cl","derive_cl"]
    assert all(n in frag for n in order), [n for n in order if n not in frag]

    # The structs (private_key_t, extended_private_key_t, ...) and the derivation
    # helpers we need are inside /* */ comment blocks in derive_cl. Remove all
    # block comments so they become active; unused kernels inside get stripped next.
    frag["derive_cl"] = frag["derive_cl"].replace("/*", "").replace("*/", "")

    def remove_func(code, sig):
        """Remove a brace-matched function whose definition starts with `sig`."""
        s = code.find(sig)
        if s < 0: return code
        b = code.find("{", s); depth = 0; j = b
        while j < len(code):
            if code[j] == '{': depth += 1
            elif code[j] == '}':
                depth -= 1
                if depth == 0: break
            j += 1
        return code[:s] + code[j+1:]
    # hmac_sha512 is also defined in pbkdf2_cl (active) -> drop the derive_cl copy
    frag["derive_cl"] = remove_func(frag["derive_cl"], "void hmac_sha512(")

    fmc_code = "\n".join(frag[n] for n in order)
    fmc_code = strip_kernels(fmc_code)                       # drop unused FMC kernels
    # program-scope static const -> __constant (Apple requires constant addr space)
    fmc_code = re.sub(r'(?m)^(\s*)static const (uchar|uint|ulong|int)\b', r'\1__constant \2', fmc_code)

    glue = "\n".join((K/f).read_text() for f in ["keccak256.cl","wordlist.cl","pools.cl","search.cl"])
    full = fmc_code + "\n" + glue
    fills = {"<inBufferSize_bytes>":"128","<outBufferSize_bytes>":"64","<saltBufferSize_bytes>":"16",
             "<pwdBufferSize_bytes>":"128","<word_type>":"uint"}
    for a, c in fills.items(): full = full.replace(a, c)
    (HERE/"search_full.cl").write_text(full)
    left = sorted(set(re.findall(r'<[a-zA-Z_][a-zA-Z0-9_ ]*>', full)))
    nk = full.count("__kernel")
    print(f"search_full.cl: {full.count(chr(10))+1} lines, {nk} __kernel (expect 1), placeholders: {left or 'none'}")

if __name__ == "__main__":
    main()
