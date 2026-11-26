/* ufbench.c — throughput of the UF search kernel over N indices.
 * Reads ufsearch.cl from cwd. Run from inside the flat build dir.
 * Usage: ./ufbench [N=1000000] [maxreg=0] [lws=0]
 *   maxreg>0 adds -cl-nv-maxrregcount=<maxreg>; lws>0 sets local_work_size.
 * Reports full-derivations/s (every work-item runs the whole pipeline; the
 * checksum gate only skips the EC step for ~15/16 of items, so this is a
 * conservative lower bound on effective search rate).
 */
#if defined(__APPLE__)
#include <OpenCL/opencl.h>
#else
#include <CL/cl.h>
#endif
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
int main(int argc,char**argv){
  unsigned long N = argc>1?strtoul(argv[1],0,10):1000000UL;
  int maxreg = argc>2?atoi(argv[2]):0;
  size_t lws = argc>3?(size_t)atoi(argv[3]):0;
  cl_platform_id p; cl_device_id d; clGetPlatformIDs(1,&p,0);
  if(clGetDeviceIDs(p,CL_DEVICE_TYPE_GPU,1,&d,0)!=CL_SUCCESS) clGetDeviceIDs(p,CL_DEVICE_TYPE_CPU,1,&d,0);
  char dn[256]; clGetDeviceInfo(d,CL_DEVICE_NAME,sizeof dn,dn,0); fprintf(stderr,"device: %s  N=%lu maxreg=%d lws=%zu\n",dn,N,maxreg,lws);
  FILE*f=fopen("ufsearch.cl","rb"); if(!f){perror("ufsearch.cl");return 1;}
  fseek(f,0,SEEK_END); long s=ftell(f); fseek(f,0,SEEK_SET);
  char*src=malloc(s+1); fread(src,1,s,f); src[s]=0; fclose(f);
  char opts[256]; strcpy(opts,"-cl-std=CL1.2 -cl-fast-relaxed-math -cl-mad-enable -I .");
  if(maxreg>0){ char ex[64]; snprintf(ex,sizeof ex," -cl-nv-maxrregcount=%d",maxreg); strcat(opts,ex); }
  cl_int e; cl_context c=clCreateContext(0,1,&d,0,0,&e);
  cl_command_queue q=clCreateCommandQueue(c,d,0,&e);
  cl_program pr=clCreateProgramWithSource(c,1,(const char**)&src,0,&e);
  if(clBuildProgram(pr,1,&d,opts,0,0)!=CL_SUCCESS){ size_t ln; clGetProgramBuildInfo(pr,d,CL_PROGRAM_BUILD_LOG,0,0,&ln); char*l=malloc(ln); clGetProgramBuildInfo(pr,d,CL_PROGRAM_BUILD_LOG,ln,l,0); fprintf(stderr,"BUILD LOG:\n%s\n",l); return 1; }
  cl_kernel k=clCreateKernel(pr,"search",&e); if(e!=CL_SUCCESS){fprintf(stderr,"kernel err %d\n",e);return 1;}
  unsigned char tgt[20]={0x9c,0x2f,0x44,0xef,0xad,0x0c,0x1e,0x85,0x2a,0x09,0xdf,0x99,0x39,0xe6,0xda,0xf0,0x61,0x14,0x0c,0xaf};
  cl_mem d_t=clCreateBuffer(c,CL_MEM_READ_ONLY|CL_MEM_COPY_HOST_PTR,20,tgt,&e);
  long hit=-1; cl_mem d_h=clCreateBuffer(c,CL_MEM_READ_WRITE|CL_MEM_COPY_HOST_PTR,8,&hit,&e);
  /* warm-up small launch (triggers JIT) */
  cl_ulong base=0; cl_uint cnt=(cl_uint)(N<100000?N:100000);
  clSetKernelArg(k,0,sizeof base,&base); clSetKernelArg(k,1,sizeof cnt,&cnt);
  clSetKernelArg(k,2,sizeof d_t,&d_t); clSetKernelArg(k,3,sizeof d_h,&d_h);
  size_t g=cnt; clEnqueueNDRangeKernel(q,k,1,0,&g, lws?&lws:0, 0,0,0); clFinish(q);
  /* timed run */
  cnt=(cl_uint)N; clSetKernelArg(k,1,sizeof cnt,&cnt);
  g=N; size_t gg=g; if(lws){ gg=((g+lws-1)/lws)*lws; }
  struct timespec t0,t1; clock_gettime(CLOCK_MONOTONIC,&t0);
  clEnqueueNDRangeKernel(q,k,1,0,&gg, lws?&lws:0, 0,0,0); clFinish(q);
  clock_gettime(CLOCK_MONOTONIC,&t1);
  double el=(t1.tv_sec-t0.tv_sec)+(t1.tv_nsec-t0.tv_nsec)/1e9;
  fprintf(stderr,"  %lu indices in %.4fs = %.0f derivations/s  (%.3f ms)\n", N, el, N/el, el*1000.0);
  printf("%.0f\n", N/el);
  return 0;
}
