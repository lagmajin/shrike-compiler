#include "callback.h"

int cb_run(cb_apply_t fn, int start, int count, void *ud) {
  int acc = start;
  for (int i = 0; i < count; i++) {
    acc += fn(i, ud);
  }
  return acc;
}
