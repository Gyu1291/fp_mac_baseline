#include "../model/ieee.hpp"
#include <random>
#include <cstdio>
#include <cstdlib>
#include <vector>
using namespace reference;
template<int F> void emit(int count){
    using B=Binary<F>;
    using U=typename B::U;
    std::mt19937_64 rng(773);
    auto next=[&](){return U((u128(rng())<<64)|rng());};
    auto hex=[](U x){
        if constexpr(F==128) printf("%016llx",(unsigned long long)(x>>64));
        printf("%016llx",(unsigned long long)x);
    };
    const U step=U(1)<<B::frac, one=B::one, inf=B::inf, sign=B::sign;
    std::vector<U> edges{0,sign,1,sign+1,step,step-1,step+1,inf-1,inf,inf+1,B::qnan,one-1,one,one+1,one|sign,sign|inf,one-step};
    auto write=[&](U a,U b,U c){hex(a);hex(b);hex(c);hex(B::mac(a,b,c));puts("");};
    for(U x:edges) for(U y:edges) for(U z:edges) write(x,y,z);
    for(int i=0;i<count;++i){
        U a=next(),b=next(),c=next();
        switch(i%6){
          case 1: // finite operands with frequent cancellation
            a=(a&(step-1))|one;b=(b&(step-1))|one;
            c=B::mac(a,b,0)^sign;break;
          case 2: // subnormal times a large normal
            a&=step-1;b=(b&(step-1))|(inf-step);c=(c&(step-1))|one|sign;break;
          case 3: // many leading zeros in A, near cancellation
            a=((a&(step-1))>>(rng()%B::frac))|1;
            b=(b&(step-1))|(inf-step);c=(B::mac(a,b,0)^sign)+(rng()%5)-2;break;
          case 4: // underflow and rounding to normal
            a&=2*step-1;b=(b&(step-1))|(one-step);c&=(sign|((step<<1)-1));break;
          case 5: // moderate exponents and signed operands
            a=(a&(sign| (step-1)))|(one+step*(int(rng()%11)-5));
            b=(b&(sign| (step-1)))|(one+step*(int(rng()%11)-5));
            c=(c&(sign| (step-1)))|(one+step*(int(rng()%11)-5));break;
        }
        write(a,b,c);
    }
}
int main(int argc,char**argv){
    if(argc!=3)return 2;
    if(atoi(argv[1])==64) emit<64>(atoi(argv[2]));else emit<128>(atoi(argv[2]));
}
