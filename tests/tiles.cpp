#include "../model/ieee.hpp"
#include <random>
#include <cstdio>
#include <cstdlib>
#include <vector>
#include <string>
using namespace reference;
template<int F> void emit(int r,int c,int k,int nr,int nc){
    using B=Binary<F>;
    using U=typename B::U;
    constexpr int lanes=512/F;
    std::mt19937_64 rng(2026);
    auto next=[&]() {
        U x=rng(); if constexpr(F==128)x=(x<<64)|rng();
        return (x&(B::sign|((U(1)<<B::frac)-1)))|B::one;
    };
    auto store=[&](FILE* fh,const U* data,int width){
        for(int w=0;w<width;w+=lanes){
            for(int l=lanes-1;l>=0;--l){
                const U x=w+l<width?data[w+l]:0;
                if constexpr(F==128) fprintf(fh,"%016llx",(unsigned long long)(x>>64));
                fprintf(fh,"%016llx",(unsigned long long)x);
            }
            fputc('\n',fh);
        }
    };
    std::vector<U> a(4*r*k*nr),b(4*c*k*nc),out(c);
    for(auto& x:a)x=next();
    for(auto& x:b)x=next();
    // Exercise gradual underflow across idle rounds and exact cancellation.
    a[0]=1;b[0]=B::sign|(B::one-1);
    if(k>=2) {a[1]=B::one;a[4*r+1]=B::one;b[1]=B::one;b[4*c+1]=B::sign|B::one;}
    auto save=[&](const char* name,const std::vector<U>& buf,int width){
        FILE* file=fopen(name,"w");
        for(size_t i=0;i<buf.size();i+=width) store(file,buf.data()+i,width);
        fclose(file);
    };
    save("a.hex",a,4*r);save("b.hex",b,4*c);
    FILE* f=fopen("c.hex","w");
    for(int i=0;i<nr;++i) for(int j=0;j<nc;++j)
      for(int slot=0;slot<16;++slot) for(int x=0;x<r;++x){
        for(int y=0;y<c;++y){
          U acc=0;
          for(int t=0;t<k;++t)
            acc=B::mac(a[((i*k+t)*4+slot/4)*r+x],b[((j*k+t)*4+slot%4)*c+y],acc);
          out[y]=acc;
        }
        store(f,out.data(),c);
      }
    fclose(f);
}
int main(int argc,char** argv){
    if(argc!=7) return 2;
    (atoi(argv[1])==64 ? emit<64>:emit<128>)(atoi(argv[2]),atoi(argv[3]),atoi(argv[4]),atoi(argv[5]),atoi(argv[6]));
}
