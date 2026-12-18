#ifndef MATHLIB_H
#define MATHLIB_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

uint32_t math_add_u32(uint32_t a, uint32_t b);
double math_weighted(double a, double b);

#ifdef __cplusplus
}
#endif

#endif
