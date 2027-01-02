// `a * b + c`, rounded once, with whole numbers only. What `runtime/wasi.ll` has of it was made from this by `clang -O1 -ffp-contract=off -emit-llvm -S`.
#include <stdint.h>
typedef uint64_t u; typedef int64_t s;
static inline u bits(double d){ u x; __builtin_memcpy(&x,&d,8); return x; }
static inline double value(u x){ double d; __builtin_memcpy(&d,&x,8); return d; }
// a number as m * 2^e, where m has 53 bits
static inline u take(u x,int*e){ int k=x>>52&2047; u m=x&0xfffffffffffffull; if(k==0){ int z=__builtin_clzll(m)-11; m<<=z; *e=1-z-1075; } else { m|=1ull<<52; *e=k-1075; } return m; }
__attribute__((noinline)) double irwasm_fma_slow(double a,double b,double c){
  u x=bits(a),y=bits(b),z=bits(c),none=1ull<<63; int p,q,r;
  // with something endless, no number, or nothing to multiply, the plain way has no error
  if((x>>52&2047)==2047||(y>>52&2047)==2047||(x&~none)==0||(y&~none)==0) return a*b+c;
  if((z>>52&2047)==2047) return c;
  u sx=(x^y)&none, sz=z&none;
  u m=take(x,&p)<<11, n=take(y,&q)<<11; int e=p+q-22;
  // the product in two halves: exactly, and with its highest bit in the first of the two upper places
  u a0=(uint32_t)m,a1=m>>32,b0=(uint32_t)n,b1=n>>32,t=a0*b0,w1=a1*b0+(t>>32),w2=a0*b1+(uint32_t)w1;
  u lo=(w2<<32)|(uint32_t)t, hi=a1*b1+(w1>>32)+(w2>>32);
  if(!(hi>>63)){ hi=hi<<1|lo>>63; lo<<=1; e--; }
  if((z&~none)!=0){
    u ch=take(z,&r)<<11, cl=0; r-=11+64;  // c = (ch:cl) * 2^r
    // one place of room above for the sum
    u lost=lo&1; lo=lo>>1|hi<<63; hi>>=1; e++; lo|=lost; u lostc=0; cl=ch<<63; ch>>=1; r++;
    // the smaller one goes down to the larger one; what falls off only leaves that it was there
    int big=e>r||(e==r&&(hi>ch||(hi==ch&&lo>=cl))); u *sh=big?&ch:&hi,*sl=big?&cl:&lo; int d=big?e-r:r-e; if(!big) e=r;
    if(d>=128){ u any=*sh|*sl; *sh=0; *sl=any!=0; } else if(d>=64){ u any=*sl|(d>64?*sh<<(128-d):0); *sl=d==64?*sh:*sh>>(d-64); *sl|=any!=0; *sh=0; } else if(d>0){ u any=*sl<<(64-d); *sl=*sl>>d|*sh<<(64-d); *sl|=any!=0; *sh>>=d; }
    if(sx==sz){ u l=lo+cl; hi=hi+ch+(l<lo); lo=l; }
    else { int less=hi<ch||(hi==ch&&lo<cl); u h2=less?ch:hi,l2=less?cl:lo,h3=less?hi:ch,l3=less?lo:cl; lo=l2-l3; hi=h2-h3-(l2<l3); if(less) sx=sz; if((hi|lo)==0) return 0.0; }
    if(hi==0){ hi=lo; lo=0; e-=64; }
    int k=__builtin_clzll(hi); if(k>0){ hi=hi<<k|lo>>(64-k); lo<<=k; e-=k; }
  }
  // hi has its highest bit set and the value is hi:lo * 2^e. 53 bits of it stay, or fewer near 0
  hi|=lo!=0; int ex=e+64+63+1023; 
  if(ex>=2047) return value(sx|0x7ff0000000000000ull);
  int cut=11; if(ex<=0){ cut=12-ex; ex=0; if(cut>64) return value(sx); }
  u top=cut==64?0:hi>>cut, rest=cut==64?hi:hi<<(64-cut); 
  top+=rest>none||(rest==none&&(top&1));
  return value(sx|(ex==0?top:((u)(ex-1)<<52)+top));
}
// Where all three are between 2^-255 and 2^256, nothing that is lost in between can leave the range of a `double`.
// The product and what it lost (T. J. Dekker, 1971), the sum and what that lost: if both ends of what the rest can be round the same way, that is it.
double irwasm_fma(double a,double b,double c){
  u in=(bits(a)+(768ull<<52))&(bits(b)+(768ull<<52))&(bits(c)+(768ull<<52));
  if((in>>61&3)==3){
    double p=a*b,k=134217729*a,l=134217729*b,ah=k-(k-a),bh=l-(l-b),al=a-ah,bl=b-bh,e=((ah*bh-p)+ah*bl+al*bh)+al*bl;
    double t=p+c,v=t-p,f=((p-(t-v))+(c-v))+e,x=t+f*(1+0x1p-51),y=t+f*(1-0x1p-51);
    if(x==y) return x;
    // what is left after the product and `c` cancel is what the product lost, exactly: `sin` and `cos` ask for that each time
    if(t==0) return t+e;
  }
  return irwasm_fma_slow(a,b,c);
}
float irwasm_fmaf(float a,float b,float c){
  // the product is exact in 64 bits. Where the sum is not, its last bit says so: then it is not rounded twice
  double p=(double)a*b,q=c,s=p+q,v=s-p,err=(p-(s-v))+(q-v); u x=bits(s);
  if(err!=0&&!(x&1)&&(x>>52&2047)!=2047) { int up=(err>0)==(s>0); x+=up?1:-1; s=value(x); }
  return (float)s;
}
