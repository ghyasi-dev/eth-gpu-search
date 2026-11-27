/* ufseed.c — dump the 64-byte PBKDF2 seed for indices [base..base+N) via the
 * dump_seed kernel. Diagnostic for the midstate PBKDF2. Run from the build dir. */
#if defined(__APPLE__)
#include <OpenCL/opencl.h>
#else
#include <CL/cl.h>
#endif
#include <stdio.h>
#include <stdlib.h>
#include "ufbuild.h"
int main(int argc,char**argv){
  unsigned N = argc>1?atoi(argv[1]):4;
  cl_platform_id p; cl_device_id d; clGetPlatformIDs(1,&p,0);
  if(clGetDeviceIDs(p,CL_DEVICE_TYPE_GPU,1,&d,0)!=CL_SUCCESS) clGetDeviceIDs(p,CL_DEVICE_TYPE_CPU,1,&d,0);
  cl_int e; cl_context c=clCreateContext(0,1,&d,0,0,&e);
  cl_command_queue q=clCreateCommandQueue(c,d,0,&e);
  cl_program pr=uf_build_program(c,d);
  cl_kernel k=clCreateKernel(pr,"dump_seed",&e); if(e){fprintf(stderr,"kernel err %d\n",e);return 1;}
  cl_mem out=clCreateBuffer(c,CL_MEM_WRITE_ONLY,N*64,0,&e);
  cl_ulong base=argc>2?strtoull(argv[2],0,10):0;
  clSetKernelArg(k,0,sizeof base,&base); clSetKernelArg(k,1,sizeof(cl_uint),&N); clSetKernelArg(k,2,sizeof out,&out);
  size_t g=N; clEnqueueNDRangeKernel(q,k,1,0,&g,0,0,0,0); clFinish(q);
  unsigned char*buf=malloc(N*64); clEnqueueReadBuffer(q,out,CL_TRUE,0,N*64,buf,0,0,0);
  for(unsigned i=0;i<N;i++){ printf("SEED %u ",i); for(int j=0;j<64;j++) printf("%02x",buf[i*64+j]); printf("\n"); }
  return 0;
}
