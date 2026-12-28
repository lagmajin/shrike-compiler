// async_shim.h - Phase 5 isolated async/completion ABI (future-lite).
//
// A worker runs on an OS thread and signals a completion event when done; the
// caller awaits the event and reads the result. This is the minimal
// promise/future-style completion primitive (decoupled signal vs thread
// handle), the foundation for later event/future or coroutine runtimes.
// Platform headers (windows.h threads/events) stay ONLY in async_shim.c behind
// this boundary; Shrike imports this tiny SDK-free opaque C ABI and never
// reparses the OS/runtime headers. The worker signature matches the proven
// C-callback ABI int(int, void*), passed by address from Shrike.
#ifndef ASYNC_SHIM_H
#define ASYNC_SHIM_H

typedef struct ShJob_T *ShJob;
typedef int (*sh_job_fn)(int arg, void *ud);

// Start fn(arg, ud) on a worker thread with a completion event. Writes the
// opaque job handle to *out. Returns 0 on success, negative on failure.
int sh_async_run(sh_job_fn fn, int arg, void *ud, ShJob *out);

// Wait for the job's completion signal, then return the worker result.
int sh_await(ShJob j);

// Close thread/event handles and free the job. Returns 0.
int sh_job_release(ShJob j);

#endif
