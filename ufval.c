/* ufval.c — derive ETH address at each index via the UF kernel (no checksum skip).
 * Reads ufsearch.cl from cwd, builds with -I. Run from inside the flat build dir.
 * Usage: ./ufval [N=256] [base=0]
 */
#if defined(__APPLE__)
#include <OpenCL/opencl.h>
#else
#include <CL/cl.h>
#endif
#include <stdio.h>
#include <stdlib.h>
#include "ufbuild.h"
int main(int argc,char**argv){
  unsigned N = argc>1?atoi(argv[1]):256;
  cl_platform_id p; cl_device_id d; clGetPlatformIDs(1,&p,0);
  if(clGetDeviceIDs(p,CL_DEVICE_TYPE_GPU,1,&d,0)!=CL_SUCCESS) clGetDeviceIDs(p,CL_DEVICE_TYPE_CPU,1,&d,0);
  char dn[256]; clGetDeviceInfo(d,CL_DEVICE_NAME,sizeof dn,dn,0); fprintf(stderr,"device: %s\n",dn);
  cl_int e; cl_context c=clCreateContext(0,1,&d,0,0,&e);
  cl_command_queue q=clCreateCommandQueue(c,d,0,&e);
  cl_program pr=uf_build_program(c,d);
  cl_kernel k=clCreateKernel(pr,"derive_at",&e); if(e!=CL_SUCCESS){fprintf(stderr,"kernel err %d\n",e);return 1;}
  cl_mem out=clCreateBuffer(c,CL_MEM_WRITE_ONLY,N*20,0,&e);
  cl_ulong base=argc>2?strtoull(argv[2],0,10):0;
  clSetKernelArg(k,0,sizeof base,&base); clSetKernelArg(k,1,sizeof(cl_uint),&N); clSetKernelArg(k,2,sizeof out,&out);
  size_t g=N; if(clEnqueueNDRangeKernel(q,k,1,0,&g,0,0,0,0)!=CL_SUCCESS){fprintf(stderr,"enqueue failed\n");return 1;} clFinish(q);
  unsigned char*buf=malloc(N*20); clEnqueueReadBuffer(q,out,CL_TRUE,0,N*20,buf,0,0,0);
  for(unsigned i=0;i<N;i++){ printf("%u 0x",i); for(int j=0;j<20;j++) printf("%02x",buf[i*20+j]); printf("\n"); }
  return 0;
}
