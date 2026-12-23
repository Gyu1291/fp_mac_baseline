// One resident HBM job per CU. No host data transfer inside the timer.
#include "../model/ieee.hpp"
#include <xrt/xrt_device.h>
#include <xrt/xrt_kernel.h>
#include <xrt/xrt_bo.h>
#include <experimental/xrt_xclbin.h>
#include <algorithm>
#include <chrono>
#include <fstream>
#include <iostream>
#include <iomanip>
#include <stdexcept>
#include <string>
#include <vector>
using namespace std;
using Clock=chrono::steady_clock;
using Word=uint32_t;
static void require(bool ok,const string& why) {
    if(!ok) throw runtime_error(why);
}
template<class U> static void hex_file(const char* name,const vector<U>& data) {
    ofstream out(name);
    out<<hex<<setfill('0');
    for(size_t i=0;i<data.size();i+=64/sizeof(U)){
        for(int j=64/sizeof(U)-1;j>=0;--j){
            auto x=data[i+j];
            if constexpr(sizeof(U)==16) out<<setw(16)<<uint64_t(x>>64);
            out<<setw(16)<<uint64_t(x);
        }
        out<<"\n";
    }
    require(bool(out),"cannot write simulation vectors");
}
template<int F> struct Problem {
    using B=reference::Binary<F>;
    using U=typename B::U;
    static constexpr size_t R=F==64?8:5, C=F==64?17:9;
    static constexpr size_t H=4*R,W=4*C,L=512/F;
    static constexpr size_t SA=(H+L-1)/L*L,SB=(W+L-1)/L*L,SC=(C+L-1)/L*L;
    static constexpr size_t TILE=16*R*SC, BANK=(256ull<<20)/sizeof(U);
    size_t m,n,k,nr,nc;
    vector<U> a,b,pa,pb;
    Problem(ifstream& f, Word* hdr):m(hdr[2]),n(hdr[3]),k(hdr[4]),nr((m+H-1)/H),nc((n+W-1)/W) {
        require(m && n && k && max({m,n,k})<=65535,"invalid size");
        const size_t rows=(nr+2)/3;
        require(rows*k*SA<=BANK && nc*k*SB<=BANK && rows*nc*TILE<=BANK,"HBM bank overflow");
        a.resize(m*k);b.resize(k*n);
        f.read(reinterpret_cast<char*>(a.data()),a.size()*sizeof(U));
        f.read(reinterpret_cast<char*>(b.data()),b.size()*sizeof(U));
        require(bool(f) && f.peek()==EOF,"inconsistent input file length");
        pa.resize(nr*k*SA);pb.resize(nc*k*SB);
        for(size_t i=0;i<m;i++) for(size_t t=0;t<k;t++)
            pa[((i/H)*k+t)*SA+i%H]=a[i*k+t];
        for(size_t t=0;t<k;t++) for(size_t j=0;j<n;j++)
            pb[((j/W)*k+t)*SB+j%W]=b[t*n+j];
        cout<<"FP"<<F<<" M="<<m<<" N="<<n<<" K="<<k<<" tiles="<<nr<<"x"<<nc<<"\n";
    }
    size_t index(size_t i,size_t j) const {
        const size_t tile=(i/H)*nc+j/W;
        const size_t slot=4*(i%H/R)+j%W/C;
        return tile*TILE+(slot*R+i%R)*SC+j%C;
    }
    // Reference uses the original row-major matrices. Check every valid entry.
    void verify(vector<U>& out,bool generate) const {
        size_t errors=0;
        #pragma omp parallel for schedule(static) reduction(+:errors)
        for(long i=0;i<long(m);++i) for(size_t j=0;j<n;++j) {
            U sum=0;
            for(size_t t=0;t<k;++t) sum=B::mac(a[i*k+t],b[t*n+j],sum);
            auto& v=out[index(i,j)];
            if(generate)v=sum;
            else if(v!=sum) ++errors;
        }
        require(!errors,to_string(errors)+" outputs differ from sequential fused MAC");
    }
    void run(const string& file,const string& dev) const {
        vector<U> out(nr*nc*TILE);
        if(file=="--vectors"){
            verify(out,true);
            hex_file("a.hex",pa);hex_file("b.hex",pb);hex_file("c.hex",out);
            return;
        }
        const string top="fp"+to_string(F)+"_mac_kernel";
        xrt::xclbin image(file);
        require(image.get_kernel(top).get_args().size()==6,"wrong kernel ABI");
        xrt::device device=dev.find(':')==string::npos?xrt::device(unsigned(stoul(dev))):xrt::device(dev);
        auto uuid=device.load_xclbin(image);
        struct Job {
            Word rows;
            size_t start;
            xrt::kernel kernel;
            xrt::bo a,b,c;
        };
        vector<Job> jobs;
        const size_t count=min<size_t>(3,nr);
        size_t start=0;
        for(size_t i=0;i<count;++i) {
            Word rows=nr/count+(i<nr%count);
            xrt::kernel kernel(device,uuid,top+":{"+top+"_"+to_string(i+1)+"}",
                               xrt::kernel::cu_access_mode::exclusive);
            require(kernel.read_register(0x4c)==((1u<<24)|(F<<16)|(R<<8)|C),"geometry mismatch");
            xrt::bo aa(device,rows*k*SA*sizeof(U),kernel.group_id(0));
            xrt::bo bb(device,pb.size()*sizeof(U),kernel.group_id(1));
            xrt::bo cc(device,rows*nc*TILE*sizeof(U),kernel.group_id(2));
            require(!(cc.address()&1023),"unaligned output buffer");
            memcpy(aa.map<void*>(),pa.data()+start*k*SA,rows*k*SA*sizeof(U));
            aa.sync(XCL_BO_SYNC_BO_TO_DEVICE);
            if(!i) {
                memcpy(bb.map<void*>(),pb.data(),pb.size()*sizeof(U));
                bb.sync(XCL_BO_SYNC_BO_TO_DEVICE);
            } else bb.copy(jobs.front().b);
            jobs.push_back({rows,start,kernel,aa,bb,cc});
            start+=rows;
        }
        vector<double> times;
        for(unsigned iter=0;iter<6;++iter) {
            vector<xrt::run> runs;
            runs.reserve(count);
            auto begin=Clock::now();
            for(auto& j:jobs) runs.emplace_back(j.kernel(j.a,j.b,j.c,j.rows,Word(nc),Word(k)));
            for(size_t i=0;i<count;++i) {
                auto state=runs[i].wait(chrono::milliseconds(120000));
                if(state==ERT_CMD_STATE_TIMEOUT) runs[i].abort();
                require(state==ERT_CMD_STATE_COMPLETED,"kernel wait failed");
                require(jobs[i].kernel.read_register(0x48)==0,"kernel error");
            }
            double sec=chrono::duration<double>(Clock::now()-begin).count();
            if(iter)times.push_back(sec);
            cout<<(iter?"sample":"warmup")<<" "<<sec*1000<<" ms\n";
        }
        for(auto& j:jobs){
            j.c.sync(XCL_BO_SYNC_BO_FROM_DEVICE);
            memcpy(out.data()+j.start*nc*TILE,j.c.template map<void*>(),j.rows*nc*TILE*sizeof(U));
        }
        verify(out,false);
        sort(times.begin(),times.end());
        const double med=times[times.size()/2];
        cout<<"PASS "<<m*n<<" outputs, median "<<med*1000<<" ms, "<<2.0*m*n*k/(med*1e9)<<" GFLOPS\n";
    }
};
int main(int argc,char** argv) {
    try {
        require(argc==3 || argc==4,"usage: run XCLBIN|--vectors INPUT.bin [DEVICE]");
        ifstream f(argv[2],ios::binary);
        Word hdr[5];
        f.read(reinterpret_cast<char*>(hdr),sizeof hdr);
        require(bool(f) && !memcmp(hdr,"FMA1",4) && (hdr[1]==64 || hdr[1]==128),"bad input file");
        string dev=argc==4?argv[3]:"0";
        if(hdr[1]==64)Problem<64>(f,hdr).run(argv[1],dev);
        else Problem<128>(f,hdr).run(argv[1],dev);
    } catch(const exception& e) {cerr<<e.what()<<"\n"; return 1;}
}
