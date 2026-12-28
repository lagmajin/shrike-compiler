// thread_shim.h - Phase 5 isolated concurrency ABI: OS thread + atomic shared state.
//
// Platform thread/runtime headers (windows.h / pthreads / fibers / C++
// coroutines) stay ONLY in thread_shim.c behind this boundary. Shrike imports
// this tiny, SDK-free, opaque-handle C ABI and never reparses the OS/runtime
// headers (the same isolation rule as gpu_shim / sys_com / handles).
//
// The worker signature matches the proven C-callback ABI (int(int, void*)), so a
// Shrike function can be passed by address exactly like cb_run(&my_cb, ...).
#ifndef THREAD_SHIM_H
#define THREAD_SHIM_H

typedef struct ShThread_T *ShThread;
typedef int (*sh_thread_fn)(int arg, void *ud);

// Spawn an OS thread running fn(arg, ud). Writes an opaque handle to *out.
// Returns 0 on success, negative on failure.
int sh_thread_spawn(sh_thread_fn fn, int arg, void *ud, ShThread *out);

// Wait for the thread to finish, close its handle, free the wrapper, and return
// the worker's int result.
int sh_thread_join(ShThread self);

// Atomically add v to *p and return the NEW value. This is the race-free way for
// worker threads to touch shared int state; the platform atomic is hidden in
// the boundary .c (Interlocked / __atomic), no OS types leak into this header.
int sh_atomic_add(int *p, int v);

// Fan-out convenience: create `count` OS threads each running fn(arg, ud),
// wait for and join all of them, then close handles. The handle array and
// platform wait logic stay in the boundary .c. Returns 0 on success.
int sh_thread_fanout(sh_thread_fn fn, int count, int arg, void *ud);

#endif
