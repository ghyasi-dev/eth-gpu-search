/* keccak256.cl — Ethereum keccak-256 (0x01 padding), OpenCL port of the
 * validated C reference in c/derive.c. Operates on a private byte buffer.
 * keccak256(in[0..len), out[32]).
 */
__constant ulong KECCAK_RC[24] = {
 0x0000000000000001UL,0x0000000000008082UL,0x800000000000808aUL,0x8000000080008000UL,
 0x000000000000808bUL,0x0000000080000001UL,0x8000000080008081UL,0x8000000000008009UL,
 0x000000000000008aUL,0x0000000000000088UL,0x0000000080008009UL,0x000000008000000aUL,
 0x000000008000808bUL,0x800000000000008bUL,0x8000000000008089UL,0x8000000000008003UL,
 0x8000000000008002UL,0x8000000000000080UL,0x000000000000800aUL,0x800000008000000aUL,
 0x8000000080008081UL,0x8000000000008080UL,0x0000000080000001UL,0x8000000080008008UL};
__constant int KECCAK_ROT[24]={1,3,6,10,15,21,28,36,45,55,2,14,27,41,56,8,25,43,62,18,39,61,20,44};
__constant int KECCAK_PIL[24]={10,7,11,17,18,3,5,16,8,21,24,4,15,23,19,13,12,2,20,14,22,9,6,1};

static ulong keccak_rol(ulong x,int n){ return (x<<n)|(x>>(64-n)); }

static void keccakf(ulong s[25]){
  for(int r=0;r<24;r++){
    ulong bc[5],t;
    for(int i=0;i<5;i++) bc[i]=s[i]^s[i+5]^s[i+10]^s[i+15]^s[i+20];
    for(int i=0;i<5;i++){ t=bc[(i+4)%5]^keccak_rol(bc[(i+1)%5],1); for(int j=0;j<25;j+=5) s[j+i]^=t; }
    t=s[1];
    for(int i=0;i<24;i++){ int j=KECCAK_PIL[i]; bc[0]=s[j]; s[j]=keccak_rol(t,KECCAK_ROT[i]); t=bc[0]; }
    for(int j=0;j<25;j+=5){ for(int i=0;i<5;i++) bc[i]=s[j+i];
      for(int i=0;i<5;i++) s[j+i]^=(~bc[(i+1)%5])&bc[(i+2)%5]; }
    s[0]^=KECCAK_RC[r];
  }
}

/* keccak-256 over a private buffer; len is small (we hash 64-byte pubkeys). */
static void keccak256(uchar *in, uint len, uchar out[32]){
  ulong s[25]; for(int i=0;i<25;i++) s[i]=0;
  const uint rate=136; uchar t[136];
  uint off=0;
  while(len-off >= rate){
    for(uint i=0;i<rate/8;i++){ ulong v=0; for(int b=0;b<8;b++) v |= ((ulong)in[off+8*i+b])<<(8*b); s[i]^=v; }
    keccakf(s); off+=rate;
  }
  uint rem=len-off;
  for(uint i=0;i<rate;i++) t[i]=0;
  for(uint i=0;i<rem;i++) t[i]=in[off+i];
  t[rem]=0x01; t[rate-1]|=0x80;
  for(uint i=0;i<rate/8;i++){ ulong v=0; for(int b=0;b<8;b++) v |= ((ulong)t[8*i+b])<<(8*b); s[i]^=v; }
  keccakf(s);
  for(int i=0;i<4;i++){ for(int b=0;b<8;b++) out[8*i+b]=(uchar)(s[i]>>(8*b)); }
}
