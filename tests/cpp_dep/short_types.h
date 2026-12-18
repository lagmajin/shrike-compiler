#ifndef SHORT_TYPES_H
#define SHORT_TYPES_H

struct ShortPt {
  short x;
  unsigned short y;
};

short st_add(short a, short b);
unsigned short st_wrap(unsigned short v);
int st_sum(const struct ShortPt *p);

#endif
