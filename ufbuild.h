/* ufbuild.h — load-or-compile the OpenCL program, caching the device binary.
 *
 * The NVIDIA OpenCL JIT is slow on this kernel (heavy inline-PTX field math),
 * so compile ONCE from ufsearch.cl, dump the device binary to kernel.bin, and
 * on every later run load that binary (instant) instead of recompiling. The
 * cache is device/driver specific; if load or rebuild fails we fall back to a
 * fresh source compile. Call uf_build_program(ctx, dev) -> cl_program.
 */
#ifndef UFBUILD_H
#define UFBUILD_H
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *UF_BUILDOPTS =
  "-cl-std=CL1.2 -cl-fast-relaxed-math -cl-mad-enable -I .";
static const char *UF_CACHE = "kernel.bin";

static cl_program uf_compile_from_source(cl_context ctx, cl_device_id dev){
  FILE *f = fopen("ufsearch.cl","rb"); if(!f){perror("ufsearch.cl");exit(1);}
  fseek(f,0,SEEK_END); long n=ftell(f); fseek(f,0,SEEK_SET);
  char *src=malloc(n+1); if(fread(src,1,n,f)!=(size_t)n){perror("read");exit(1);} src[n]=0; fclose(f);
  cl_int e; cl_program p=clCreateProgramWithSource(ctx,1,(const char**)&src,0,&e);
  if(e!=CL_SUCCESS){fprintf(stderr,"createProgram err %d\n",e);exit(1);}
  fprintf(stderr,"compiling kernel from source (one-time; caching to %s)...\n",UF_CACHE);
  if(clBuildProgram(p,1,&dev,UF_BUILDOPTS,0,0)!=CL_SUCCESS){
    size_t ln; clGetProgramBuildInfo(p,dev,CL_PROGRAM_BUILD_LOG,0,0,&ln);
    char *log=malloc(ln); clGetProgramBuildInfo(p,dev,CL_PROGRAM_BUILD_LOG,ln,log,0);
    fprintf(stderr,"BUILD LOG:\n%s\n",log); exit(1);
  }
  free(src);
  /* dump device binary to cache */
  size_t bsz=0; clGetProgramInfo(p,CL_PROGRAM_BINARY_SIZES,sizeof bsz,&bsz,0);
  if(bsz){
    unsigned char *bin=malloc(bsz); unsigned char *arr[1]={bin};
    if(clGetProgramInfo(p,CL_PROGRAM_BINARIES,sizeof arr,arr,0)==CL_SUCCESS){
      FILE *o=fopen(UF_CACHE,"wb"); if(o){fwrite(bin,1,bsz,o); fclose(o);
        fprintf(stderr,"cached %zu-byte binary to %s\n",bsz,UF_CACHE);} }
    free(bin);
  }
  return p;
}

static cl_program uf_build_program(cl_context ctx, cl_device_id dev){
  FILE *bf=fopen(UF_CACHE,"rb");
  if(bf){
    fseek(bf,0,SEEK_END); long n=ftell(bf); fseek(bf,0,SEEK_SET);
    if(n>0){
      unsigned char *bin=malloc(n);
      if(fread(bin,1,n,bf)==(size_t)n){
        fclose(bf);
        size_t sz=n; cl_int bstatus=0, e=0;
        const unsigned char *arr[1]={bin};
        cl_program p=clCreateProgramWithBinary(ctx,1,&dev,&sz,arr,&bstatus,&e);
        free(bin);
        if(e==CL_SUCCESS && bstatus==CL_SUCCESS &&
           clBuildProgram(p,1,&dev,"",0,0)==CL_SUCCESS){
          fprintf(stderr,"loaded cached kernel binary (%s)\n",UF_CACHE);
          return p;
        }
        fprintf(stderr,"cache load/build failed (e=%d st=%d); recompiling\n",e,bstatus);
      } else { fclose(bf); }
    } else { fclose(bf); }
  }
  return uf_compile_from_source(ctx,dev);
}
#endif
