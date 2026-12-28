// fiber_shim.h - Phase 5 isolated cooperative fiber/coroutine boundary.
//
// Win32 fibers provide user-space cooperative context switching (a minimal
// coroutine runtime). The platform fiber APIs (ConvertThreadToFiber /
// CreateFiber / SwitchToFiber / DeleteFiber, kernel32) and windows.h stay ONLY
// in fiber_shim.c behind this boundary; Shrike imports this tiny SDK-free flat
// C ABI and never reparses OS/runtime headers. The worker matches the proven
// C-callback ABI int(int, void*), passed by address from Shrike.
#ifndef FIBER_SHIM_H
#define FIBER_SHIM_H

typedef struct ShFiber_T *ShFiber;
typedef int (*sh_fiber_fn)(int arg, void *ud);

// Convert the calling OS thread into the primary fiber. Call once per thread
// before create/switch. Returns 0 on success.
int sh_fiber_init(void);

// Create a secondary cooperative fiber that runs fn(arg, ud), suspended until
// the first switch. Writes the opaque handle to *out. 0 on success, negative err.
int sh_fiber_create(sh_fiber_fn fn, int arg, void *ud, ShFiber *out);

// Cooperatively switch to the target fiber. Returns 0.
int sh_fiber_switch(ShFiber target);

// Read the worker result stored after the fiber yielded back.
int sh_fiber_result(ShFiber f);

// Delete the fiber and free its wrapper/context. Returns 0.
int sh_fiber_delete(ShFiber f);

#endif
