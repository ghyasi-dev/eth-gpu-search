from pathlib import Path
w=Path("english.txt").read_text().split(); assert len(w)==2048
blob="".join(w); offs=[0]
for x in w: offs.append(offs[-1]+len(x))
o=["#define WL_N 2048", f"#define WL_BLOB_LEN {len(blob)}",
   f"__constant uchar WL_BYTES[{len(blob)}]={{{','.join(str(ord(c)) for c in blob)}}};",
   f"__constant ushort WL_OFF[{len(offs)}]={{{','.join(map(str,offs))}}};"]
Path("kernels/wordlist.cl").write_text("\n".join(o)+"\n"); print("wordlist.cl ok")
