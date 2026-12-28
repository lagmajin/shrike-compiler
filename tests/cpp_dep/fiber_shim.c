// fiber_shim.c - isolated cooperative fiber/coroutine runtime (Win32 kernel32).
// Self-contained like thread_shim.c: the Shrike-facing header (fiber_shim.h) is
// intentionally not included to avoid quoted-include path variables; the flat
// ABI typedefs below must match it. Heavy platform headers (windows.h fiber
// APIs) are included ONLY in this boundary TU and are never parsed by the
// Shrike importer. x86_64 Windows has a single calling convention, so the
// generic int(int,void*) worker is callable from the WINAPI fiber trampoline.
#include <windows.h>

typedef int (*sh_fiber_fn)(int arg, void *ud);
typedef struct ShFiber_T *ShFiber;

static void *g_primary = NULL;

struct ShFiber_T {
  void *fib;               // Win32 fiber object
  sh_fiber_fn fn;
  int arg;
  void *ud;
  int result;
};

// Fiber start routine: run the Shrike/C worker, store result, then cooperatively
// yield back to the primary fiber (the sh_fiber_switch caller). A fiber proc
// must not simply return, so the final SwitchToFiber is the yield point.
static VOID WINAPI sh_fiber_trampoline(LPVOID lp) {
  struct ShFiber_T *t = (struct ShFiber_T *)lp;
  if (t && t->fn) {
    t->result = t->fn(t->arg, t->ud);
  }
  if (g_primary) {
    SwitchToFiber(g_primary);
  }
}

int sh_fiber_init(void) {
  void *p;
  if (g_primary) return 0;
  p = ConvertThreadToFiber(NULL);
  if (!p) {
    // Already converted to a fiber on this thread: use the current fiber.
    p = GetCurrentFiber();
    if (!p) return -1;
  }
  g_primary = p;
  return 0;
}

int sh_fiber_create(sh_fiber_fn fn, int arg, void *ud, struct ShFiber_T **out) {
  struct ShFiber_T *t;
  void *fib;
  if (!out) return -1;
  t = (struct ShFiber_T *)HeapAlloc(GetProcessHeap(), 0, sizeof(struct ShFiber_T));
  if (!t) {
    *out = 0;
    return -3; // E_OUTOFMEMORY-ish
  }
  t->fib = NULL;
  t->fn = fn;
  t->arg = arg;
  t->ud = ud;
  t->result = 0;
  fib = CreateFiber(0, sh_fiber_trampoline, t);
  if (!fib) {
    HeapFree(GetProcessHeap(), 0, t);
    *out = 0;
    return -2; // fiber creation failed
  }
  t->fib = fib;
  *out = t;
  return 0; // S_OK
}

int sh_fiber_switch(struct ShFiber_T *self) {
  if (!self || !self->fib) return -1;
  SwitchToFiber(self->fib);
  return 0;
}

int sh_fiber_result(struct ShFiber_T *self) {
  if (!self) return 0;
  return self->result;
}

int sh_fiber_delete(struct ShFiber_T *self) {
  if (!self) return 0;
  if (self->fib) DeleteFiber(self->fib);
  HeapFree(GetProcessHeap(), 0, self);
  return 0;
}
