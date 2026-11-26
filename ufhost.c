/* ufhost.c — resumable BIP39->ETH search host (UF kernel).
 * Same contract as host.c: feeds index ranges, checkpoints the high-water
 * index, writes status.json for the dashboard, writes HIT.txt + exits on find.
 * Reads ufsearch.cl from cwd, builds with -I. Run from inside the flat build dir.
 * Usage: ./ufsearch <checkpoint> [batch_millions]
 */
#define CL_TARGET_OPENCL_VERSION 200
#ifdef __APPLE__
#include <OpenCL/opencl.h>
#else
#include <CL/cl.h>
#endif
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* Tier-1 space size (must match search.py: 715*364*9!) */
static const uint64_t N_TOTAL = 94443148800ULL;
static const uint8_t TARGET[20] = {
  0x9c,0x2f,0x44,0xef,0xad,0x0c,0x1e,0x85,0x2a,0x09,
  0xdf,0x99,0x39,0xe6,0xda,0xf0,0x61,0x14,0x0c,0xaf};
static const char *BUILDOPTS="-cl-std=CL1.2 -cl-fast-relaxed-math -cl-mad-enable -I .";

static char *slurp(const char *p, size_t *n){
  FILE *f=fopen(p,"rb"); if(!f){perror(p);exit(1);}
  fseek(f,0,SEEK_END); long s=ftell(f); fseek(f,0,SEEK_SET);
  char *b=malloc(s+1); fread(b,1,s,f); b[s]=0; if(n)*n=s; fclose(f); return b;
}
static uint64_t ckpt_load(const char *p){
  FILE *f=fopen(p,"r"); if(!f) return 0; unsigned long long v=0; fscanf(f,"%llu",&v); fclose(f); return v;
}
static void ckpt_save(const char *p, uint64_t idx){
  char tmp[1024]; snprintf(tmp,sizeof tmp,"%s.tmp",p);
  FILE *f=fopen(tmp,"w"); fprintf(f,"%llu\n",(unsigned long long)idx); fclose(f); rename(tmp,p);
}
#define CK(x) do{cl_int _e=(x); if(_e!=CL_SUCCESS){fprintf(stderr,"OpenCL err %d at %s:%d\n",_e,__FILE__,__LINE__);exit(1);} }while(0)

int main(int argc,char**argv){
  const char *ckpt = argc>1?argv[1]:"checkpoint.txt";
  uint64_t batch = (argc>2?strtoull(argv[2],0,10):8) * 1000000ULL;

  cl_platform_id plat; cl_device_id dev;
  CK(clGetPlatformIDs(1,&plat,0));
  if(clGetDeviceIDs(plat,CL_DEVICE_TYPE_GPU,1,&dev,0)!=CL_SUCCESS)
    CK(clGetDeviceIDs(plat,CL_DEVICE_TYPE_ALL,1,&dev,0));
  char dn[256]; clGetDeviceInfo(dev,CL_DEVICE_NAME,sizeof dn,dn,0);
  fprintf(stderr,"device: %s\n",dn);

  cl_int e; cl_context ctx=clCreateContext(0,1,&dev,0,0,&e); CK(e);
  cl_command_queue q=clCreateCommandQueue(ctx,dev,0,&e); CK(e);
  size_t srclen; char *src=slurp("ufsearch.cl",&srclen);
  cl_program prog=clCreateProgramWithSource(ctx,1,(const char**)&src,&srclen,&e); CK(e);
  if(clBuildProgram(prog,1,&dev,BUILDOPTS,0,0)!=CL_SUCCESS){
    size_t ln; clGetProgramBuildInfo(prog,dev,CL_PROGRAM_BUILD_LOG,0,0,&ln);
    char *log=malloc(ln); clGetProgramBuildInfo(prog,dev,CL_PROGRAM_BUILD_LOG,ln,log,0);
    fprintf(stderr,"BUILD LOG:\n%s\n",log); exit(1);
  }
  cl_kernel k=clCreateKernel(prog,"search",&e); CK(e);

  cl_mem d_target=clCreateBuffer(ctx,CL_MEM_READ_ONLY|CL_MEM_COPY_HOST_PTR,20,(void*)TARGET,&e); CK(e);
  int64_t hit_init=-1;
  cl_mem d_hit=clCreateBuffer(ctx,CL_MEM_READ_WRITE|CL_MEM_COPY_HOST_PTR,8,&hit_init,&e); CK(e);

  uint64_t idx = ckpt_load(ckpt);
  fprintf(stderr,"resume at index %llu / %llu\n",(unsigned long long)idx,(unsigned long long)N_TOTAL);
  time_t t0=time(0); uint64_t start=idx;

  while(idx < N_TOTAL){
    uint64_t count = (idx+batch<=N_TOTAL)?batch:(N_TOTAL-idx);
    CK(clSetKernelArg(k,0,sizeof(cl_ulong),&idx));
    cl_uint cnt=(cl_uint)count; CK(clSetKernelArg(k,1,sizeof(cl_uint),&cnt));
    CK(clSetKernelArg(k,2,sizeof(cl_mem),&d_target));
    CK(clSetKernelArg(k,3,sizeof(cl_mem),&d_hit));
    size_t gws=count;
    CK(clEnqueueNDRangeKernel(q,k,1,0,&gws,0,0,0,0));
    CK(clFinish(q));
    int64_t hit; CK(clEnqueueReadBuffer(q,d_hit,CL_TRUE,0,8,&hit,0,0,0));
    if(hit>=0){
      printf("\n*** SOLVED at index %lld ***\n",(long long)hit);
      ckpt_save(ckpt, idx);
      FILE *hf=fopen("HIT.txt","w"); fprintf(hf,"index %lld\n",(long long)hit); fclose(hf);
      FILE *sf=fopen("status.json.tmp","w");
      if(sf){ fprintf(sf,"{\"index\":%llu,\"total\":%llu,\"pct\":%.4f,\"rate\":0,\"elapsed\":%.0f,\"eta\":0,\"found\":%lld}\n",
          (unsigned long long)idx,(unsigned long long)N_TOTAL,100.0*idx/N_TOTAL,difftime(time(0),t0),(long long)hit);
        fclose(sf); rename("status.json.tmp","status.json"); }
      return 0;
    }
    idx += count; ckpt_save(ckpt, idx);
    double el=difftime(time(0),t0); uint64_t done=idx-start;
    double rate=el>0?done/el:0.0;
    fprintf(stderr,"  index %llu  (+%llu this run, %.0f/s)  %.4f%%\n",
            (unsigned long long)idx,(unsigned long long)done, rate, 100.0*idx/N_TOTAL);
    FILE *sf=fopen("status.json.tmp","w");
    if(sf){ double eta=rate>0?(N_TOTAL-idx)/rate:0;
      fprintf(sf,"{\"index\":%llu,\"total\":%llu,\"pct\":%.4f,\"rate\":%.0f,\"elapsed\":%.0f,\"eta\":%.0f,\"found\":null}\n",
        (unsigned long long)idx,(unsigned long long)N_TOTAL,100.0*idx/N_TOTAL,rate,el,eta);
      fclose(sf); rename("status.json.tmp","status.json"); }
  }
  fprintf(stderr,"exhausted tier-1 space with no match.\n");
  return 0;
}
