#pragma once
#include <cmath>
#include <cstdint>
#include <cstring>
#include <quadmath.h>
namespace reference {
using u128 = unsigned __int128;
template<int F> struct Format;
template<> struct Format<64> {
    using U=uint64_t;
    using T=double;
    static constexpr int E=11;
    static T fma(T a,T b,T c){ return std::fma(a,b,c); }
};
template<> struct Format<128> {
    using U=u128;
    using T=__float128;
    static constexpr int E=15;
    static T fma(T a,T b,T c){ return fmaq(a,b,c); }
};
template<int F> struct Binary : Format<F> {
    using U=typename Format<F>::U;
    using T=typename Format<F>::T;
    static constexpr int E=Format<F>::E, frac=F-1-E;
    static constexpr U sign=U(1)<<(F-1), one=((U(1)<<(E-1))-1)<<frac,
                       inf=((U(1)<<E)-1)<<frac, qnan=inf|(U(1)<<(frac-1));
    static T fp(U v){T r; std::memcpy(&r,&v,sizeof(T));return r;}
    static U bits(T x){U r;std::memcpy(&r,&x,sizeof(U));return r;}
    static U mac(U x,U y,U z){
        U v=bits(Format<F>::fma(fp(x),fp(y),fp(z)));
        return (v&~sign)>inf ? qnan:v;
    }
};
}
