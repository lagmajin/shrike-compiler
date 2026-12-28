// sync_shim.c - isolated lock-protected shared-state monitor (Win32 kernel32).
// Self-contained like thread_shim.c / gpu_shim.c: the Shrike-facing header
// (sync_shim.h) is intentionally not included to avoid quoted-include path
// variables; the flat ABI typedefs below must match it. The platform sync
// header (windows.h CRITICAL_SECTION) is included ONLY in this boundary TU and
// is never parsed by the Shrike importer. kernel32 is linked by default for the
// zig/MinGW path and listed explicitly on the MSVC/lld-link path.
#include <windows.h>

typedef struct ShSync_T *ShSync;

struct ShSync_T {
  CRITICAL_SECTION lock;
  int value;
};

int sh_sync_new(int initial, struct ShSync_T **out) {
  struct ShSync_T *s;
  if (!out) return -1;
  s = (struct ShSync_T *)HeapAlloc(GetProcessHeap(), 0, sizeof(struct ShSync_T));
  if (!s) {
    *out = 0;
    return -3; // E_OUTOFMEMORY-ish
  }
  InitializeCriticalSection(&s->lock);
  s->value = initial;
  *out = s;
  return 0; // S_OK
}

int sh_sync_add(struct ShSync_T *s, int v) {
  int r = 0;
  if (!s) return 0;
  EnterCriticalSection(&s->lock);
  s->value += v;
  r = s->value;
  LeaveCriticalSection(&s->lock);
  return r;
}

int sh_sync_get(struct ShSync_T *s) {
  int r = 0;
  if (!s) return 0;
  EnterCriticalSection(&s->lock);
  r = s->value;
  LeaveCriticalSection(&s->lock);
  return r;
}

void sh_sync_destroy(struct ShSync_T *s) {
  if (!s) return;
  DeleteCriticalSection(&s->lock);
  HeapFree(GetProcessHeap(), 0, s);
}
