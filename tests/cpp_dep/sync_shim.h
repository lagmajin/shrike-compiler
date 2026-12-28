// sync_shim.h - Phase 5 isolated thread-safe shared-state monitor.
//
// A lock-protected integer object (CRITICAL_SECTION + value) behind a flat,
// SDK-free C ABI. Platform synchronization headers stay ONLY in sync_shim.c
// behind the boundary; Shrike imports this tiny opaque interface and never
// reparses windows.h / runtime headers. This is the general mechanism for
// sharing mutable multi-field state across the worker threads started by the
// thread shim: all access goes through the C-side lock (the monitor pattern),
// rather than exposing a raw mutable pointer each thread could race on.
#ifndef SYNC_SHIM_H
#define SYNC_SHIM_H

typedef struct ShSync_T *ShSync;

// Create a monitor holding `initial`; write the opaque handle to *out.
// Returns 0 on success, negative HRESULT-style error on failure.
int sh_sync_new(int initial, ShSync *out);

// Lock, add v to the protected value, unlock. Returns the new value.
int sh_sync_add(ShSync s, int v);

// Lock, read the protected value, unlock.
int sh_sync_get(ShSync s);

// Delete the lock and free the monitor.
void sh_sync_destroy(ShSync s);

#endif
