#include "counter.hpp"
#include "counter_c.h"

#include <cstdlib>
#include <new>

struct CounterHandle_T {
  alignas(Counter) unsigned char mem[sizeof(Counter)];
};

static Counter *impl(CounterHandle h) {
  return reinterpret_cast<Counter *>(h->mem);
}

extern "C" {

CounterHandle counter_create(int start) {
  CounterHandle h = static_cast<CounterHandle>(std::malloc(sizeof(CounterHandle_T)));
  if (!h) return nullptr;
  new (h->mem) Counter(start);
  return h;
}

int counter_add(CounterHandle h, int v) {
  if (!h) return -1;
  return impl(h)->add(v);
}

int counter_value(CounterHandle h) {
  if (!h) return -1;
  return impl(h)->value();
}

void counter_destroy(CounterHandle h) {
  if (!h) return;
  impl(h)->~Counter();
  std::free(h);
}

}
