/* search.cl — the glue kernel (DRAFT, validated on pod against our oracle).
 * Concatenated AFTER: sha.cl, secp256k1.cl, bip39-solver.cl (derivation block
 * uncommented), keccak256.cl, wordlist.cl, pools.cl.
 * Each work-item: index -> unrank -> mnemonic -> BIP39 checksum -> pbkdf2 seed
 * -> m/44'/60'/0'/0/0 -> uncompressed pubkey -> keccak256 -> compare target.
 */

/* ---- compact SHA-256 (for BIP39 checksum over 16-byte entropy) ---- */
__constant uint K256[64]={
0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};
static uint ror(uint x,int n){return (x>>n)|(x<<(32-n));}
/* sha256 of exactly 16 bytes -> out[32] (single padded block) */
static void sha256_16(uchar *in, uchar out[32]){
  uint w[64];
  for(int i=0;i<4;i++) w[i]=((uint)in[4*i]<<24)|((uint)in[4*i+1]<<16)|((uint)in[4*i+2]<<8)|in[4*i+3];
  w[4]=0x80000000u; for(int i=5;i<15;i++) w[i]=0; w[15]=16*8;
  for(int i=16;i<64;i++){ uint s0=ror(w[i-15],7)^ror(w[i-15],18)^(w[i-15]>>3);
    uint s1=ror(w[i-2],17)^ror(w[i-2],19)^(w[i-2]>>10); w[i]=w[i-16]+s0+w[i-7]+s1; }
  uint a=0x6a09e667,b=0xbb67ae85,c=0x3c6ef372,d=0xa54ff53a,e=0x510e527f,f=0x9b05688c,g=0x1f83d9ab,h=0x5be0cd19;
  for(int i=0;i<64;i++){ uint S1=ror(e,6)^ror(e,11)^ror(e,25); uint ch=(e&f)^((~e)&g);
    uint t1=h+S1+ch+K256[i]+w[i]; uint S0=ror(a,2)^ror(a,13)^ror(a,22); uint mj=(a&b)^(a&c)^(b&c);
    uint t2=S0+mj; h=g;g=f;f=e;e=d+t1;d=c;c=b;b=a;a=t1+t2; }
  uint v[8]={a+0x6a09e667,b+0xbb67ae85,c+0x3c6ef372,d+0xa54ff53a,e+0x510e527f,f+0x9b05688c,g+0x1f83d9ab,h+0x5be0cd19};
  for(int i=0;i<8;i++){ out[4*i]=v[i]>>24;out[4*i+1]=v[i]>>16;out[4*i+2]=v[i]>>8;out[4*i+3]=v[i]; }
}

/* ---- BIP39 checksum over the 12 word indices ---- */
static bool checksum_ok(ushort ids[12]){
  uchar ent[17]; for(int i=0;i<17;i++) ent[i]=0;
  int bit=0;
  for(int w=0;w<12;w++){ ushort id=ids[w];
    for(int b=10;b>=0;b--){ if(id&(1<<b)) ent[bit>>3]|=(uchar)(0x80>>(bit&7)); bit++; } }
  uchar h[32]; sha256_16(ent,h);
  uchar cs=(uchar)(ent[16]&0xF0);     /* top 4 of the 132nd..135th bits live in ent[16] hi nibble */
  return (uchar)(h[0]&0xF0)==cs;
}

/* ---- unranking (matches search.py) ---- */
__constant uint FACT9[9]={1,1,2,6,24,120,720,5040,40320};
static uint combu(int n,int k){ ulong r=1; for(int i=0;i<k;i++){ r=r*(n-i)/(i+1);} return (uint)r; }
static void comb_unrank(int n,int k,uint r,uchar *out){
  int x=0; for(int i=0;i<k;i++){ while(1){ uint c=combu(n-x-1,k-i-1); if(r<c){out[i]=(uchar)x;x++;break;} r-=c;x++; } }
}
static void perm_unrank9(ushort *items,uint r,ushort *out){
  ushort pool[9]; for(int i=0;i<9;i++) pool[i]=items[i]; int n=9;
  for(int i=0;i<9;i++){ uint f=FACT9[8-i]; uint j=r/f; r%=f; out[i]=pool[j];
    for(int t=j;t<n-1;t++) pool[t]=pool[t+1]; n--; }
}
static void index_to_ids(ulong idx, ushort ids[12]){
  ulong sel=idx/362880UL; uint perm=(uint)(idx%362880UL);
  uint v_idx=(uint)(sel/364UL), b_idx=(uint)(sel%364UL);
  uchar vc[4],bc[3]; comb_unrank(NVU,4,v_idx,vc); comb_unrank(NBU,3,b_idx,bc);
  ushort free9[9]; free9[0]=FORCED[0]; free9[1]=FORCED[1];
  for(int i=0;i<4;i++) free9[2+i]=VU[vc[i]];
  for(int i=0;i<3;i++) free9[6+i]=BU[bc[i]];
  ushort arr[9]; perm_unrank9(free9,perm,arr);
  ids[0]=ANCHOR_ID[0]; ids[4]=ANCHOR_ID[1]; ids[11]=ANCHOR_ID[2];
  for(int i=0;i<9;i++) ids[FREE_POS[i]]=arr[i];
}
static int build_mnemonic(ushort ids[12], uchar *out){
  int p=0; for(int w=0;w<12;w++){ if(w) out[p++]=' ';
    ushort id=ids[w]; int off=WL_OFF[id],len=WL_OFF[id+1]-off;
    for(int c=0;c<len;c++) out[p++]=WL_BYTES[off+c]; } return p;
}
static void pbkdf2_seed(uchar *pwd,int pwdLen,uchar seed[64]){
  uchar salt[12]={'m','n','e','m','o','n','i','c',0,0,0,1};
  uchar U[64],T[64]; hmac_sha512(pwd,pwdLen,salt,12,U);
  for(int i=0;i<64;i++) T[i]=U[i];
  for(int it=1;it<2048;it++){ hmac_sha512(pwd,pwdLen,U,64,U); for(int i=0;i<64;i++) T[i]^=U[i]; }
  for(int i=0;i<64;i++) seed[i]=T[i];
}

__kernel void search(ulong base, uint count, __global const uchar *target20, __global long *hit){
  uint gid=get_global_id(0); if(gid>=count) return;
  ulong idx=base+gid;
  ushort ids[12]; index_to_ids(idx,ids);
  if(!checksum_ok(ids)) return;
  uchar mn[128]; int mnlen=build_mnemonic(ids,mn);
  uchar seed[64]; pbkdf2_seed(mn,mnlen,seed);
  extended_private_key_t master; new_master_from_seed(0,seed,&master);
  extended_private_key_t a,b,c,d,e;
  hardened_private_child_from_private(&master,&a,44);
  hardened_private_child_from_private(&a,&b,60);
  hardened_private_child_from_private(&b,&c,0);
  normal_private_child_from_private(&c,&d,0);
  normal_private_child_from_private(&d,&e,0);
  extended_public_key_t pub; public_from_private(&e,&pub);
  uchar ser[65]; uncompressed_public_key(&pub,ser);
  uchar h[32]; keccak256(ser+1,64,h);
  bool m=true; for(int i=0;i<20;i++) if(h[12+i]!=target20[i]){m=false;break;}
  if(m) *hit=(long)idx;
}

/* validation kernel: derive the ETH address at each index (no checksum skip) */
__kernel void derive_at(ulong base, uint count, __global uchar *out){
  uint gid=get_global_id(0); if(gid>=count) return;
  ulong idx=base+gid;
  ushort ids[12]; index_to_ids(idx,ids);
  uchar mn[128]; int mnlen=build_mnemonic(ids,mn);
  uchar seed[64]; pbkdf2_seed(mn,mnlen,seed);
  extended_private_key_t master; new_master_from_seed(0,seed,&master);
  extended_private_key_t a,b,c,d,e;
  hardened_private_child_from_private(&master,&a,44);
  hardened_private_child_from_private(&a,&b,60);
  hardened_private_child_from_private(&b,&c,0);
  normal_private_child_from_private(&c,&d,0);
  normal_private_child_from_private(&d,&e,0);
  extended_public_key_t pub; public_from_private(&e,&pub);
  uchar ser[65]; uncompressed_public_key(&pub,ser);
  uchar h[32]; keccak256(ser+1,64,h);
  for(int i=0;i<20;i++) out[gid*20+i]=h[12+i];
}

/* ===== two-stage pipeline (optimization): isolate pbkdf2 from secp256k1 =====
 * stage1: unrank + BIP39 checksum + pbkdf2 -> compact (atomic) list of
 *         {seed, index} for checksum-valid candidates. Light on registers ->
 *         high occupancy for the bulk sha512 work.
 * stage2: seed -> m/44'/60'/0'/0/0 -> keccak -> compare. Heavy (secp256k1) but
 *         runs only on the ~1/16 valid candidates, with no warp divergence. */
__kernel void stage1(ulong base, uint count, __global uchar *seeds,
                     __global ulong *idxs, __global uint *counter, uint cap){
  uint gid=get_global_id(0); if(gid>=count) return;
  ulong idx=base+gid;
  ushort ids[12]; index_to_ids(idx,ids);
  if(!checksum_ok(ids)) return;
  uint slot=atomic_inc(counter);
  if(slot>=cap) return;
  uchar mn[128]; int mnlen=build_mnemonic(ids,mn);
  uchar seed[64]; pbkdf2_seed(mn,mnlen,seed);
  __global uchar *dst=seeds+(ulong)slot*64;
  for(int i=0;i<64;i++) dst[i]=seed[i];
  idxs[slot]=idx;
}
__kernel void stage2(uint n, __global const uchar *seeds, __global const ulong *idxs,
                     __global const uchar *target20, __global long *hit){
  uint gid=get_global_id(0); if(gid>=n) return;
  uchar seed[64]; __global const uchar *src=seeds+(ulong)gid*64;
  for(int i=0;i<64;i++) seed[i]=src[i];
  extended_private_key_t master; new_master_from_seed(0,seed,&master);
  extended_private_key_t a,b,c,d,e;
  hardened_private_child_from_private(&master,&a,44);
  hardened_private_child_from_private(&a,&b,60);
  hardened_private_child_from_private(&b,&c,0);
  normal_private_child_from_private(&c,&d,0);
  normal_private_child_from_private(&d,&e,0);
  extended_public_key_t pub; public_from_private(&e,&pub);
  uchar ser[65]; uncompressed_public_key(&pub,ser);
  uchar h[32]; keccak256(ser+1,64,h);
  bool m=true; for(int i=0;i<20;i++) if(h[12+i]!=target20[i]){m=false;break;}
  if(m) *hit=(long)idxs[gid];
}
