// async_shim.c - isolated async/completion runtime (Win32 kernel32).
// Self-contained like thread_shim.c / sys_com.c: the Shrike-facing header
// (async_shim.h) is intentionally not included to avoid quoted-include path
// variables; the flat ABI typedefs below must match it. Heavy platform headers
// (windows.h CreateThread/CreateEvent/Wait/Heap) are included ONLY in this
// boundary translation unit and are never parsed by the Shrike importer.
// kernel32 is linked by default for the zig/MinGW path and listed explicitly on
// the MSVC/lld-link path.
#include <windows.h>

typedef int (*sh_job_fn)(int arg, void *ud);
typedef struct ShJob_T *ShJob;

struct ShJob_T {
  HANDLE thread;
  HANDLE done; // manual-reset completion event
  sh_job_fn fn;
  int arg;
  void *ud;
  int result;
};

static DWORD WINAPI sh_job_trampoline(LPVOID lp) {
  struct ShJob_T *j = (struct ShJob_T *)lp;
  if (j && j->fn) {
    j->result = j->fn(j->arg, j->ud);
  }
  if (j && j->done) {
    SetEvent(j->done); // publish completion after the result store
  }
  return 0;
}

int sh_async_run(sh_job_fn fn, int arg, void *ud, struct ShJob_T **out) {
  struct ShJob_T *j;
  if (!out) return -1;
  j = (struct ShJob_T *)HeapAlloc(GetProcessHeap(), 0, sizeof(struct ShJob_T));
  if (!j) {
    *out = 0;
    return -3; // E_OUTOFMEMORY-ish
  }
  j->fn = fn;
  j->arg = arg;
  j->ud = ud;
  j->result = 0;
  j->thread = NULL;
  // Manual-reset, initially non-signaled completion event.
  j->done = CreateEventA(NULL, TRUE, FALSE, NULL);
  if (!j->done) {
    HeapFree(GetProcessHeap(), 0, j);
    *out = 0;
    return -2; // event creation failed
  }
  j->thread = CreateThread(NULL, 0, sh_job_trampoline, j, 0, NULL);
  if (!j->thread) {
    CloseHandle(j->done);
    HeapFree(GetProcessHeap(), 0, j);
    *out = 0;
    return -2; // thread creation failed
  }
  *out = j;
  return 0; // S_OK
}

int sh_await(struct ShJob_T *j) {
  DWORD code = 0;
  if (!j) return 0;
  WaitForSingleObject(j->done, INFINITE);
  GetExitCodeThread(j->thread, &code);
  (void)code;
  return j->result;
}

int sh_job_release(struct ShJob_T *j) {
  if (!j) return 0;
  if (j->thread) {
    CloseHandle(j->thread);
    j->thread = NULL;
  }
  if (j->done) {
    CloseHandle(j->done);
    j->done = NULL;
  }
  HeapFree(GetProcessHeap(), 0, j);
  return 0;
}
