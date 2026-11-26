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
static const char *BUILDOPTS="-cl-std=CL1.2 -cl-fast-relaxed-math -cl-mad-enable -I .";
int main(int argc,char**argv){
  unsigned N = argc>1?atoi(argv[1]):256;
  cl_platform_id p; cl_device_id d; clGetPlatformIDs(1,&p,0);
  if(clGetDeviceIDs(p,CL_DEVICE_TYPE_GPU,1,&d,0)!=CL_SUCCESS) clGetDeviceIDs(p,CL_DEVICE_TYPE_CPU,1,&d,0);
  char dn[256]; clGetDeviceInfo(d,CL_DEVICE_NAME,sizeof dn,dn,0); fprintf(stderr,"device: %s\n",dn);
  FILE*f=fopen("ufsearch.cl","rb"); if(!f){perror("ufsearch.cl");return 1;}
  fseek(f,0,SEEK_END); long s=ftell(f); fseek(f,0,SEEK_SET);
  char*src=malloc(s+1); fread(src,1,s,f); src[s]=0; fclose(f);
  cl_int e; cl_context c=clCreateContext(0,1,&d,0,0,&e);
  cl_command_queue q=clCreateCommandQueue(c,d,0,&e);
  cl_program pr=clCreateProgramWithSource(c,1,(const char**)&src,0,&e);
  if(clBuildProgram(pr,1,&d,BUILDOPTS,0,0)!=CL_SUCCESS){ size_t ln; clGetProgramBuildInfo(pr,d,CL_PROGRAM_BUILD_LOG,0,0,&ln); char*l=malloc(ln); clGetProgramBuildInfo(pr,d,CL_PROGRAM_BUILD_LOG,ln,l,0); fprintf(stderr,"BUILD LOG:\n%s\n",l); return 1; }
  cl_kernel k=clCreateKernel(pr,"derive_at",&e); if(e!=CL_SUCCESS){fprintf(stderr,"kernel err %d\n",e);return 1;}
  cl_mem out=clCreateBuffer(c,CL_MEM_WRITE_ONLY,N*20,0,&e);
  cl_ulong base=argc>2?strtoull(argv[2],0,10):0;
  clSetKernelArg(k,0,sizeof base,&base); clSetKernelArg(k,1,sizeof(cl_uint),&N); clSetKernelArg(k,2,sizeof out,&out);
  size_t g=N; if(clEnqueueNDRangeKernel(q,k,1,0,&g,0,0,0,0)!=CL_SUCCESS){fprintf(stderr,"enqueue failed\n");return 1;} clFinish(q);
  unsigned char*buf=malloc(N*20); clEnqueueReadBuffer(q,out,CL_TRUE,0,N*20,buf,0,0,0);
  for(unsigned i=0;i<N;i++){ printf("%u 0x",i); for(int j=0;j<20;j++) printf("%02x",buf[i*20+j]); printf("\n"); }
  return 0;
}
