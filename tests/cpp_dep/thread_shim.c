// thread_shim.c - isolated OS-thread / atomic implementation (Win32 kernel32).
// Self-contained like gpu_shim.c / handles.c: the Shrike-facing header
// (thread_shim.h) is intentionally not included to avoid quoted-include path
// variables; the flat ABI typedefs below must match it. The heavy platform
// header <windows.h> is included ONLY in this boundary translation unit and is
// never parsed by the Shrike importer. x86_64 Windows has a single calling
// convention, so the generic int(int,void*) worker is callable from the Win32
// thread trampoline directly. Links against kernel32 (default for zig cc and
// the MSVC/lld-link path, which also lists kernel32.lib explicitly).
#include <windows.h>

typedef int (*sh_thread_fn)(int arg, void *ud);
typedef struct ShThread_T *ShThread;

struct ShThread_T {
  HANDLE h;
  sh_thread_fn fn;
  int arg;
  void *ud;
  int result;
};

static DWORD WINAPI sh_thread_trampoline(LPVOID lp) {
  struct ShThread_T *t = (struct ShThread_T *)lp;
  if (t && t->fn) {
    t->result = t->fn(t->arg, t->ud);
  }
  return 0;
}

int sh_thread_spawn(sh_thread_fn fn, int arg, void *ud, struct ShThread_T **out) {
  if (!out) return -1;
  struct ShThread_T *t =
      (struct ShThread_T *)HeapAlloc(GetProcessHeap(), 0, sizeof(struct ShThread_T));
  if (!t) {
    *out = 0;
    return -3; // E_OUTOFMEMORY-ish
  }
  t->fn = fn;
  t->arg = arg;
  t->ud = ud;
  t->result = 0;
  t->h = CreateThread(NULL, 0, sh_thread_trampoline, t, 0, NULL);
  if (!t->h) {
    HeapFree(GetProcessHeap(), 0, t);
    *out = 0;
    return -2; // thread creation failed
  }
  *out = t;
  return 0; // S_OK
}

int sh_thread_join(struct ShThread_T *self) {
  DWORD code = 0;
  int result = 0;
  if (!self) return 0;
  WaitForSingleObject(self->h, INFINITE);
  GetExitCodeThread(self->h, &code);
  CloseHandle(self->h);
  result = self->result;
  HeapFree(GetProcessHeap(), 0, self);
  return result;
}

int sh_atomic_add(int *p, int v) {
  LONG old;
  if (!p) return 0;
  // InterlockedExchangeAdd returns the OLD value; new value = old + v.
  old = InterlockedExchangeAdd((volatile LONG *)p, (LONG)v);
  return (int)(old + (LONG)v);
}

int sh_thread_fanout(sh_thread_fn fn, int count, int arg, void *ud) {
  struct ShThread_T *hs[64];
  int i;
  int r;
  if (count <= 0) return -1;
  if (count > 64) count = 64;
  for (i = 0; i < count; i++) {
    hs[i] = 0;
    r = sh_thread_spawn(fn, arg, ud, &hs[i]);
    if (r != 0) return r;
  }
  for (i = 0; i < count; i++) {
    sh_thread_join(hs[i]);
  }
  return 0;
}
