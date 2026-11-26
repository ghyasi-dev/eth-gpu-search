#if defined(__APPLE__)
#include <OpenCL/opencl.h>
#else
#include <CL/cl.h>
#endif
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
int main(int argc,char**argv){
  unsigned long N = argc>1?strtoull(argv[1],0,10):50000000UL;
  cl_platform_id p; cl_device_id d; clGetPlatformIDs(1,&p,0);
  if(clGetDeviceIDs(p,CL_DEVICE_TYPE_GPU,1,&d,0)!=CL_SUCCESS) clGetDeviceIDs(p,CL_DEVICE_TYPE_CPU,1,&d,0);
  char nm[128]; clGetDeviceInfo(d,CL_DEVICE_NAME,sizeof nm,nm,0); fprintf(stderr,"device: %s\n",nm);
  FILE*f=fopen("search_full.cl","rb"); fseek(f,0,SEEK_END); long s=ftell(f); fseek(f,0,SEEK_SET);
  char*src=malloc(s+1); fread(src,1,s,f); src[s]=0;
  cl_int e; cl_context c=clCreateContext(0,1,&d,0,0,&e); cl_command_queue q=clCreateCommandQueue(c,d,0,&e);
  cl_program pr=clCreateProgramWithSource(c,1,(const char**)&src,0,&e); clBuildProgram(pr,1,&d,"",0,0);
  cl_kernel k=clCreateKernel(pr,"search",&e);
  unsigned char tgt[20]={0x9c,0x2f,0x44,0xef,0xad,0x0c,0x1e,0x85,0x2a,0x09,0xdf,0x99,0x39,0xe6,0xda,0xf0,0x61,0x14,0x0c,0xaf};
  cl_mem dt=clCreateBuffer(c,CL_MEM_READ_ONLY|CL_MEM_COPY_HOST_PTR,20,tgt,&e);
  long hit=-1; cl_mem dh=clCreateBuffer(c,CL_MEM_READ_WRITE|CL_MEM_COPY_HOST_PTR,8,&hit,&e);
  cl_ulong base=0; clSetKernelArg(k,0,sizeof base,&base); cl_uint cnt=N; clSetKernelArg(k,1,sizeof cnt,&cnt);
  clSetKernelArg(k,2,sizeof dt,&dt); clSetKernelArg(k,3,sizeof dh,&dh);
  struct timespec t0,t1; clock_gettime(CLOCK_MONOTONIC,&t0);
  size_t g=N; clEnqueueNDRangeKernel(q,k,1,0,&g,0,0,0,0); clFinish(q);
  clock_gettime(CLOCK_MONOTONIC,&t1);
  double dt2=(t1.tv_sec-t0.tv_sec)+(t1.tv_nsec-t0.tv_nsec)/1e9;
  printf("%lu indices in %.2fs = %.0f indices/s (%.0f derivations/s incl checksum 1/16)\n",N,dt2,N/dt2,N/dt2/16);
  return 0;
}
