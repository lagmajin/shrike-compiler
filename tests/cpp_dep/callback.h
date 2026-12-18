#ifndef CALLBACK_H
#define CALLBACK_H

typedef int (*cb_apply_t)(int value, void *ud);

int cb_run(cb_apply_t fn, int start, int count, void *ud);

#endif
