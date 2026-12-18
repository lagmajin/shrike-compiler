#include "short_types.h"

short st_add(short a, short b) { return (short)(a + b); }

unsigned short st_wrap(unsigned short v) { return v; }

int st_sum(const struct ShortPt *p) { return (int)p->x + (int)p->y; }
