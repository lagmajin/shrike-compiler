#include "geom_types.h"

int geom_point_sum(const struct GeomPoint *p) { return p->x + p->y; }
enum GeomKind geom_kind(void) { return GEOM_RECT; }
