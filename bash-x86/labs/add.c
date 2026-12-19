long add(long a, long b)          { return a + b; }
long max(long a, long b)          { return a > b ? a : b; }
long sum(const long *v, long n)   { long s = 0; for (long i = 0; i < n; i++) s += v[i]; return s; }
long times48(long i)              { return i * 48; }
int  is_even(int x)               { return (x & 1) == 0; }
long call_it(long x)              { extern long other(long); return other(x) + x; }
