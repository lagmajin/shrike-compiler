typedef unsigned int FmFlags;
typedef unsigned long long FmSize;

FmFlags fm_flags_or(FmFlags a, FmFlags b) { return a | b; }
FmSize fm_size_add(FmSize a, FmSize b) { return a + b; }
