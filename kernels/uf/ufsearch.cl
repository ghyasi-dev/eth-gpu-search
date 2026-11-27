/* ufsearch.cl — fast BIP39->ETH search kernel.
 *
 * Derivation crypto = UltrafastSecp256k1 (MIT, Vano Chkheidze):
 *   HMAC-SHA512 / BIP32 / secp256k1 (PTX-accelerated on NVIDIA) / keccak256.
 * Enumeration + BIP39 checksum + PBKDF2 = ours (matches search.py / enumerate.py).
 *
 * Build FLAT: all of uf/secp256k1_*.cl + pools.cl + wordlist.cl live in ONE dir,
 * compiled with -I<thatdir>. This file is the single program source.
 *
 * Each work-item: index -> unrank -> 12-word mnemonic -> BIP39 checksum
 *   -> PBKDF2(2048) seed -> m/44'/60'/0'/0/0 -> uncompressed pubkey X||Y
 *   -> keccak256 -> last 20 bytes -> compare target.
 */

#include "secp256k1_bip32.cl"     /* pulls zk -> extended -> point -> field, + ct_*; gives
                                     hmac_sha512_impl, bip32_*_impl, scalar_mul_generator_impl,
                                     jacobian_to_affine_impl, scalar_from_bytes_impl, field_to_bytes_impl */
#include "secp256k1_keccak256.cl" /* keccak256_impl, eth_address_impl (standalone) */
#include "pools.cl"               /* NVU,NBU,VU,BU,FORCED,ANCHOR_ID,FREE_POS */
#include "wordlist.cl"            /* WL_BYTES, WL_OFF */

/* ---- compact SHA-256 over exactly 16 bytes (BIP39 checksum) ---- */
__constant uint UF_K256[64]={
0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};
static uint uf_ror(uint x,int n){return (x>>n)|(x<<(32-n));}
static void sha256_16(uchar *in, uchar out[32]){
  uint w[64];
  for(int i=0;i<4;i++) w[i]=((uint)in[4*i]<<24)|((uint)in[4*i+1]<<16)|((uint)in[4*i+2]<<8)|in[4*i+3];
  w[4]=0x80000000u; for(int i=5;i<15;i++) w[i]=0; w[15]=16*8;
  for(int i=16;i<64;i++){ uint s0=uf_ror(w[i-15],7)^uf_ror(w[i-15],18)^(w[i-15]>>3);
    uint s1=uf_ror(w[i-2],17)^uf_ror(w[i-2],19)^(w[i-2]>>10); w[i]=w[i-16]+s0+w[i-7]+s1; }
  uint a=0x6a09e667,b=0xbb67ae85,c=0x3c6ef372,d=0xa54ff53a,e=0x510e527f,f=0x9b05688c,g=0x1f83d9ab,h=0x5be0cd19;
  for(int i=0;i<64;i++){ uint S1=uf_ror(e,6)^uf_ror(e,11)^uf_ror(e,25); uint ch=(e&f)^((~e)&g);
    uint t1=h+S1+ch+UF_K256[i]+w[i]; uint S0=uf_ror(a,2)^uf_ror(a,13)^uf_ror(a,22); uint mj=(a&b)^(a&c)^(b&c);
    uint t2=S0+mj; h=g;g=f;f=e;e=d+t1;d=c;c=b;b=a;a=t1+t2; }
  uint v[8]={a+0x6a09e667,b+0xbb67ae85,c+0x3c6ef372,d+0xa54ff53a,e+0x510e527f,f+0x9b05688c,g+0x1f83d9ab,h+0x5be0cd19};
  for(int i=0;i<8;i++){ out[4*i]=v[i]>>24;out[4*i+1]=v[i]>>16;out[4*i+2]=v[i]>>8;out[4*i+3]=v[i]; }
}
static bool checksum_ok(ushort ids[12]){
  uchar ent[17]; for(int i=0;i<17;i++) ent[i]=0;
  int bit=0;
  for(int w=0;w<12;w++){ ushort id=ids[w];
    for(int b=10;b>=0;b--){ if(id&(1<<b)) ent[bit>>3]|=(uchar)(0x80>>(bit&7)); bit++; } }
  uchar h[32]; sha256_16(ent,h);
  uchar cs=(uchar)(ent[16]&0xF0);
  return (uchar)(h[0]&0xF0)==cs;
}

/* ---- unranking (matches search.py exactly) ---- */
__constant uint UF_FACT9[9]={1,1,2,6,24,120,720,5040,40320};
static uint combu(int n,int k){ ulong r=1; for(int i=0;i<k;i++){ r=r*(n-i)/(i+1);} return (uint)r; }
static void comb_unrank(int n,int k,uint r,uchar *out){
  int x=0; for(int i=0;i<k;i++){ while(1){ uint c=combu(n-x-1,k-i-1); if(r<c){out[i]=(uchar)x;x++;break;} r-=c;x++; } }
}
static void perm_unrank9(ushort *items,uint r,ushort *out){
  ushort pool[9]; for(int i=0;i<9;i++) pool[i]=items[i]; int n=9;
  for(int i=0;i<9;i++){ uint f=UF_FACT9[8-i]; uint j=r/f; r%=f; out[i]=pool[j];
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
/* Bare-array SHA-512 compression (no SHA512Ctx): h[8] += compress(block).
   Mirrors the standalone C model proven bit-exact against reference seeds, and
   keeps the 128-byte ctx buffer out of the PBKDF2 hot path (extra occupancy). */
__constant ulong SHA512_IV8[8]={
  0x6a09e667f3bcc908UL,0xbb67ae8584caa73bUL,0x3c6ef372fe94f82bUL,0xa54ff53a5f1d36f1UL,
  0x510e527fade682d1UL,0x9b05688c2b3e6c1fUL,0x1f83d9abfb41bd6bUL,0x5be0cd19137e2179UL};
static void sha512_block(ulong h[8], const uchar block[128]){
  ulong w[16];
  for(int i=0;i<16;i++){ w[i]=0; for(int j=0;j<8;j++) w[i]=(w[i]<<8)|(ulong)block[i*8+j]; }
  ulong a=h[0],b=h[1],c=h[2],d=h[3],e=h[4],f=h[5],g=h[6],hh=h[7];
  for(int i=0;i<80;i++){
    ulong wi;
    if(i<16){ wi=w[i]; }
    else{ ulong w15=w[(i-15)&15], w2=w[(i-2)&15];
      ulong s0=sha512_rotr(w15,1)^sha512_rotr(w15,8)^(w15>>7);
      ulong s1=sha512_rotr(w2,19)^sha512_rotr(w2,61)^(w2>>6);
      wi=w[i&15]=w[i&15]+s0+w[(i-7)&15]+s1; }
    ulong S1=sha512_rotr(e,14)^sha512_rotr(e,18)^sha512_rotr(e,41);
    ulong ch=(e&f)^(~e&g); ulong t1=hh+S1+ch+SHA512_K[i]+wi;
    ulong S0=sha512_rotr(a,28)^sha512_rotr(a,34)^sha512_rotr(a,39);
    ulong maj=(a&b)^(a&c)^(b&c); ulong t2=S0+maj;
    hh=g; g=f; f=e; e=d+t1; d=c; c=b; b=a; a=t1+t2;
  }
  h[0]+=a;h[1]+=b;h[2]+=c;h[3]+=d;h[4]+=e;h[5]+=f;h[6]+=g;h[7]+=hh;
}
/* One SHA-512 block continuing from a precomputed 128-byte-prefix midstate. */
static void sha512_from_mid(const ulong mid[8], const uchar* msg, int mlen, uchar out[64]){
  uchar blk[128]; for(int i=0;i<128;i++) blk[i]=0;
  for(int i=0;i<mlen;i++) blk[i]=msg[i];
  blk[mlen]=0x80; ulong bits=(ulong)(128+mlen)*8;
  for(int i=0;i<8;i++) blk[120+i]=(uchar)(bits>>(56-8*i));
  ulong h[8]; for(int i=0;i<8;i++) h[i]=mid[i];
  sha512_block(h, blk);
  for(int i=0;i<8;i++) for(int j=0;j<8;j++) out[8*i+j]=(uchar)(h[i]>>(56-8*j));
}
/* PBKDF2-HMAC-SHA512, 2048 iters, salt "mnemonic" (BIP39) -> 64-byte seed.
   SPEED: precompute the HMAC ipad/opad midstates once (key = mnemonic, constant
   across all iterations), so each iteration costs 2 SHA-512 blocks instead of 4
   (~2x on the dominant PBKDF2 cost). Verified bit-exact vs reference seeds. */
__attribute__((noinline)) static void pbkdf2_seed(uchar *pwd,int pwdLen,uchar seed[64]){
  ulong ih[8],oh[8]; uchar pad[128];
  for(int i=0;i<128;i++){ uchar k=(i<pwdLen)?pwd[i]:0; pad[i]=k^0x36; }
  for(int i=0;i<8;i++) ih[i]=SHA512_IV8[i]; sha512_block(ih,pad);
  for(int i=0;i<128;i++){ uchar k=(i<pwdLen)?pwd[i]:0; pad[i]=k^0x5c; }
  for(int i=0;i<8;i++) oh[i]=SHA512_IV8[i]; sha512_block(oh,pad);
  uchar salt[12]={'m','n','e','m','o','n','i','c',0,0,0,1};
  uchar U[64],T[64],inner[64];
  sha512_from_mid(ih,salt,12,inner); sha512_from_mid(oh,inner,64,U);
  for(int i=0;i<64;i++) T[i]=U[i];
  for(int it=1;it<2048;it++){ sha512_from_mid(ih,U,64,inner); sha512_from_mid(oh,inner,64,U); for(int i=0;i<64;i++) T[i]^=U[i]; }
  for(int i=0;i<64;i++) seed[i]=T[i];
}

/* seed -> m/44'/60'/0'/0/0 -> 20-byte ETH address. returns 0 on derivation failure. */
__attribute__((noinline)) static int derive_eth_address(uchar seed[64], uchar addr[20]){
  /* OCCUPANCY FIX: ping-pong 2 structs (k0,k1) instead of 6 live keys.
     parent != child each step, so in-place chaining is safe. leaf ends in k1. */
  ExtendedKeyOCL k0,k1;
  if(!bip32_master_key_impl(seed,64,&k0))        return 0;  /* m          -> k0 */
  if(!bip32_derive_hardened_impl(&k0,44,&k1))    return 0;  /* m/44'      -> k1 */
  if(!bip32_derive_hardened_impl(&k1,60,&k0))    return 0;  /* .../60'    -> k0 */
  if(!bip32_derive_hardened_impl(&k0,0,&k1))     return 0;  /* .../0'     -> k1 */
  if(!bip32_derive_normal_impl(&k1,0,&k0))       return 0;  /* .../0      -> k0 */
  if(!bip32_derive_normal_impl(&k0,0,&k1))       return 0;  /* .../0/0    -> k1 (leaf) */
  Scalar sk; scalar_from_bytes_impl(k1.key,&sk);
  JacobianPoint P; scalar_mul_generator_impl(&P,&sk);
  FieldElement ax,ay; jacobian_to_affine_impl(&P,&ax,&ay);
  uchar xy[64]; field_to_bytes_impl(&ax,xy); field_to_bytes_impl(&ay,xy+32);
  eth_address_impl(xy,64,addr);
  return 1;
}

__kernel void search(ulong base, uint count, __global const uchar *target20, __global long *hit){
  uint gid=get_global_id(0); if(gid>=count) return;
  ulong idx=base+gid;
  ushort ids[12]; index_to_ids(idx,ids);
  if(!checksum_ok(ids)) return;
  uchar mn[128]; int mnlen=build_mnemonic(ids,mn);
  uchar seed[64]; pbkdf2_seed(mn,mnlen,seed);
  uchar addr[20]; if(!derive_eth_address(seed,addr)) return;
  bool mm=true; for(int i=0;i<20;i++) if(addr[i]!=target20[i]){mm=false;break;}
  if(mm) *hit=(long)idx;
}

/* diagnostic: dump the 64-byte PBKDF2 seed per index */
__kernel void dump_seed(ulong base, uint count, __global uchar *out){
  uint gid=get_global_id(0); if(gid>=count) return;
  ulong idx=base+gid;
  ushort ids[12]; index_to_ids(idx,ids);
  uchar mn[128]; int mnlen=build_mnemonic(ids,mn);
  uchar seed[64]; pbkdf2_seed(mn,mnlen,seed);
  for(int i=0;i<64;i++) out[gid*64+i]=seed[i];
}

/* validation kernel: derive address at each index (no checksum skip) */
__kernel void derive_at(ulong base, uint count, __global uchar *out){
  uint gid=get_global_id(0); if(gid>=count) return;
  ulong idx=base+gid;
  ushort ids[12]; index_to_ids(idx,ids);
  uchar mn[128]; int mnlen=build_mnemonic(ids,mn);
  uchar seed[64]; pbkdf2_seed(mn,mnlen,seed);
  uchar addr[20]; derive_eth_address(seed,addr);
  for(int i=0;i<20;i++) out[gid*20+i]=addr[i];
}
