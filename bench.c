#if defined(__APPLE__)
#include <OpenCL/opencl.h>
#else
#include <CL/cl.h>
#endif
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
static double now(){ struct timespec t; clock_gettime(CLOCK_MONOTONIC,&t); return t.tv_sec+t.tv_nsec/1e9; }
int main(int argc,char**argv){
  unsigned long N = argc>1?strtoull(argv[1],0,10):1000000UL;
  int maxreg = argc>2?atoi(argv[2]):0;     /* -cl-nv-maxrregcount; 0=off */
  size_t lws = argc>3?(size_t)atoll(argv[3]):0; /* local work size; 0=NULL(auto) */
  cl_platform_id p; cl_device_id d; clGetPlatformIDs(1,&p,0);
  if(clGetDeviceIDs(p,CL_DEVICE_TYPE_GPU,1,&d,0)!=CL_SUCCESS) clGetDeviceIDs(p,CL_DEVICE_TYPE_CPU,1,&d,0);
  char nm[128]; clGetDeviceInfo(d,CL_DEVICE_NAME,sizeof nm,nm,0);
  FILE*f=fopen("search_full.cl","rb"); fseek(f,0,SEEK_END); long s=ftell(f); fseek(f,0,SEEK_SET);
  char*src=malloc(s+1); if(fread(src,1,s,f)!=(size_t)s){} src[s]=0;
  cl_int e; cl_context c=clCreateContext(0,1,&d,0,0,&e); cl_command_queue q=clCreateCommandQueue(c,d,0,&e);
  cl_program pr=clCreateProgramWithSource(c,1,(const char**)&src,0,&e);
  char opts[256]="-cl-fast-relaxed-math -cl-mad-enable";
  if(maxreg>0){ char b[64]; snprintf(b,sizeof b," -cl-nv-maxrregcount=%d",maxreg); strcat(opts,b); }
  if(clBuildProgram(pr,1,&d,opts,0,0)!=CL_SUCCESS){
    size_t ln; clGetProgramBuildInfo(pr,d,CL_PROGRAM_BUILD_LOG,0,0,&ln); char*l=malloc(ln);
    clGetProgramBuildInfo(pr,d,CL_PROGRAM_BUILD_LOG,ln,l,0); fprintf(stderr,"BUILD FAIL (opts:%s):\n%s\n",opts,l); return 1; }
  cl_kernel k1=clCreateKernel(pr,"stage1",&e), k2=clCreateKernel(pr,"stage2",&e);
  if(e){ fprintf(stderr,"kernel create err %d\n",e); return 1; }
  /* report registers per kernel */
  cl_ulong r1=0,r2=0; size_t rs;
  clGetKernelWorkGroupInfo(k1,d,0x11B3,sizeof r1,&r1,&rs); /* CL_KERNEL_PRIVATE_MEM_SIZE */
  unsigned cap = N/8 + 64;
  cl_mem seeds=clCreateBuffer(c,CL_MEM_READ_WRITE,(size_t)cap*64,0,&e);
  cl_mem idxs =clCreateBuffer(c,CL_MEM_READ_WRITE,(size_t)cap*8,0,&e);
  cl_mem ctr  =clCreateBuffer(c,CL_MEM_READ_WRITE,4,0,&e);
  unsigned char tgt[20]={0x9c,0x2f,0x44,0xef,0xad,0x0c,0x1e,0x85,0x2a,0x09,0xdf,0x99,0x39,0xe6,0xda,0xf0,0x61,0x14,0x0c,0xaf};
  cl_mem dt=clCreateBuffer(c,CL_MEM_READ_ONLY|CL_MEM_COPY_HOST_PTR,20,tgt,&e);
  long hinit=-1; cl_mem dh=clCreateBuffer(c,CL_MEM_READ_WRITE|CL_MEM_COPY_HOST_PTR,8,&hinit,&e);
  cl_ulong base=0; cl_uint cnt=N;
  size_t *lp = lws>0 ? &lws : 0;
  double t0=now();
  unsigned zero=0; clEnqueueWriteBuffer(q,ctr,CL_TRUE,0,4,&zero,0,0,0);
  clSetKernelArg(k1,0,sizeof base,&base); clSetKernelArg(k1,1,sizeof cnt,&cnt);
  clSetKernelArg(k1,2,sizeof seeds,&seeds); clSetKernelArg(k1,3,sizeof idxs,&idxs);
  clSetKernelArg(k1,4,sizeof ctr,&ctr); clSetKernelArg(k1,5,sizeof(cl_uint),&cap);
  size_t g1=((N+ (lws?lws:1)-1)/(lws?lws:1))*(lws?lws:1);
  clEnqueueNDRangeKernel(q,k1,1,0,&g1,lp,0,0,0); clFinish(q);
  unsigned nvalid; clEnqueueReadBuffer(q,ctr,CL_TRUE,0,4,&nvalid,0,0,0); if(nvalid>cap) nvalid=cap;
  clSetKernelArg(k2,0,sizeof(cl_uint),&nvalid); clSetKernelArg(k2,1,sizeof seeds,&seeds);
  clSetKernelArg(k2,2,sizeof idxs,&idxs); clSetKernelArg(k2,3,sizeof dt,&dt); clSetKernelArg(k2,4,sizeof dh,&dh);
  if(nvalid){ size_t g2=((nvalid+(lws?lws:1)-1)/(lws?lws:1))*(lws?lws:1);
    clEnqueueNDRangeKernel(q,k2,1,0,&g2,lp,0,0,0); clFinish(q); }
  double el=now()-t0;
  printf("N=%lu reg=%d lws=%zu | %.0f indices/s, %.0f derivations/s (privmem/thread k1=%lu B)\n",
         N,maxreg,lws,N/el,nvalid/el,(unsigned long)r1);
  return 0;
}
