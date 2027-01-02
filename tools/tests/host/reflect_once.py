# Takes nvmtl_reflect_air_cached and nvmtl_function_reflection out of the plugin and writes a program that runs them with a pretend
# translator, which counts its calls. Usage: reflect_once.py NVMTLLibraryLoad.m out.m
import sys,re,subprocess,os
src=open(sys.argv[1]).read(); out=sys.argv[2]
def body(sig):
    i=src.index(sig); d=0; j=src.index('{',i)
    k=j
    while True:
        c=src[k]
        if c=='{': d+=1
        if c=='}':
            d-=1
            if d==0: return src[i:k+1]
        k+=1
cached=body('static NSData *nvmtl_reflect_air_cached(NVMTLFunction *function'); func=body('NSDictionary *nvmtl_function_reflection(NVMTLFunction *function)\n{')
flight=src[src.index('static os_unfair_lock gFlightLock'):src.index('NSData *nvmtl_translate_with_fc_cached(')]
fail=src[src.index('static NSMutableDictionary<NSString *, NSString *> *gTranslateFailures;'):src.index('NSData *nvmtl_compile_library_entry(')]
pre='''#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <os/lock.h>
#include <stdatomic.h>
#include <unistd.h>
@interface NVMTLFunction : NSObject { @public NSString *_air,*_stage,*_fname; NSDictionary *_fc,*_refl; } @end
@implementation NVMTLFunction @end
@interface NVMTLAirDigest : NSObject { @public NSString *s; } @end
@implementation NVMTLAirDigest @end
static void nvlog(const char *f, ...) {}
static BOOL nvmtl_xlate_ready(void){return YES;}
static NVMTLAirDigest *nvmtl_air_state(NSString *ll){ NVMTLAirDigest *d=[NVMTLAirDigest new]; d->s=ll; return d; }
static NSString *chave(NVMTLAirDigest *a, NSData *j, NSString *s){ return [NSString stringWithFormat:@"%@|%@|%@",a->s,[[NSString alloc] initWithData:j encoding:4],s]; }
static BOOL gDisk=YES; static NSMutableDictionary *gFiles;
static NSString *nvmtl_spvcache_path_air(NVMTLAirDigest *a, NSData *j, NSString *s){ return gDisk?chave(a,j,s):nil; }
static NSString *nvmtl_spvcache_memo_key_air(NVMTLAirDigest *a, NSData *j, NSString *s){ return [@"memo:" stringByAppendingString:chave(a,j,s)]; }
static NSCache *gMemo; static NSCache *nvmtl_memo(void){ if(!gMemo)gMemo=[NSCache new]; return gMemo; }
static void nvmtl_cache_touch(NSString *p){} static NSData *nvmtl_cache_read(NSString *p){ @synchronized([NSCache class]){ return p?gFiles[p]:nil; } }
static int nvmtl_cache_write(NSString *p, NSData *d){ @synchronized([NSCache class]){ if(!gFiles)gFiles=[NSMutableDictionary new]; gFiles[p]=d; } return 0; }
static void nvmtl_cache_io(void (^b)(void)){ b(); }
static _Atomic int gCalls; static BOOL gRefuse; static void *xlate_refl_fc=(void*)1; static void *xlate_refl=(void*)1; static void (*xlate_free)(uint8_t*,size_t);
enum { NVMTL_REFLECT_NOMEM = -1000 };
static BOOL gMem;
static int nvmtl_reflect_air(NVMTLFunction *f, NSString *ll, NSString *st, uint8_t **j, size_t *jn, char *e, size_t n){ gCalls++; usleep(20000); if(gMem){snprintf(e,n,"no memory");return NVMTL_REFLECT_NOMEM;} if(gRefuse){snprintf(e,n,"refused");return -1;} static const char k[]="{\\"bindings\\":[]}"; *j=(uint8_t*)k; *jn=sizeof k-1; return 0; }
static _Atomic unsigned long gRfHit, gRfMiss, gRfStored;
'''
main='''
static NVMTLFunction *fresh(NSString *t,int v){ NVMTLFunction *f=[NVMTLFunction new]; f->_air=t; f->_stage=@"kernel"; f->_fname=@"VTMTSComputeFunction"; f->_fc=@{@"0":@[@(v),@0,@0,@0]}; return f; }
static int bad; static void expect(const char *n,int want){ int c=atomic_exchange(&gCalls,0); printf("%s %s: %d translator calls (want %d)\\n",c==want?"ok  ":"BAD ",n,c,want); bad|=c!=want; }
int main(void){ @autoreleasepool {
  for(int i=0;i<20;i++) nvmtl_function_reflection(fresh(@"a",1)); expect("a new function on every copy",1);
  gDisk=NO; for(int i=0;i<20;i++) nvmtl_function_reflection(fresh(@"b",1)); expect("the same without a cache folder",1); gDisk=YES;
  dispatch_apply(8,dispatch_get_global_queue(0,0),^(size_t i){ nvmtl_function_reflection(fresh(@"c",1)); }); expect("8 threads the first time",1);
  gRefuse=YES; for(int i=0;i<20;i++) nvmtl_function_reflection(fresh(@"d",1)); expect("a new function on every copy, refused",1);
  NVMTLFunction *f=fresh(@"d",2); nvmtl_function_reflection(f); char e[64]; nvmtl_reflect_air_cached(f,f->_air,f->_stage,e,64); nvmtl_reflect_air_cached(f,f->_air,f->_stage,e,64); expect("one refused function, three readers",1);
  NSString *m=nil; { char q[64]={0}; nvmtl_reflect_air_cached(f,f->_air,f->_stage,q,64); m=@(q); } printf("%s the refusal keeps its message: %s\\n",[m isEqual:@"refused"]?"ok  ":"BAD ",m.UTF8String); bad|=![m isEqual:@"refused"]; gCalls=0;
  gRefuse=NO; for(int v=10;v<15;v++) nvmtl_function_reflection(fresh(@"d",v)); expect("5 different constants",5);
  gMem=YES; for(int i=0;i<3;i++) nvmtl_function_reflection(fresh(@"m",1)); expect("out of memory is asked again",3); gMem=NO;
  dispatch_apply(8,dispatch_get_global_queue(0,0),^(size_t i){ gRefuse=YES; nvmtl_function_reflection(fresh(@"r",1)); }); expect("8 threads, refused",1);
} return bad; }
'''
open(out,'w').write(pre+flight+fail+cached+'\n'+func+main)
