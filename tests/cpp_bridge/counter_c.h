#ifndef COUNTER_C_H
#define COUNTER_C_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CounterHandle_T *CounterHandle;

CounterHandle counter_create(int start);
int counter_add(CounterHandle h, int v);
int counter_value(CounterHandle h);
void counter_destroy(CounterHandle h);

#ifdef __cplusplus
}
#endif

#endif
